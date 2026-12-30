//! NetFusion Remote: Prüfung der Gegenstelle des Annahmefensters. Ein eigener Prozess stellt die Pipe
//! bereit, entweder mit diesem Programm oder mit einer Kopie an einem anderen Ort.
//! `.github/scripts/annahmefenster-dienst.ps1` nutzt dieselben Bausteine mit anderen Benutzerrechten.
use super::*;
use hbb_common::tokio::{
    net::windows::named_pipe::{ClientOptions, ServerOptions},
    time::{sleep, Duration, Instant},
};
use std::{
    io::Read,
    path::PathBuf,
    process::{Child, Command, Stdio},
};

const PIPE: &str = "NF_TEST_CM_PIPE";
const MODUS: &str = "NF_TEST_CM_MODUS";
const CLIENT: &str = "NF_TEST_CM_CLIENT";
const FRAGE: &str = "NF_TEST_CM_FRAGE";
const FREMD: &str = "NF_TEST_CM_FREMD";
/// Statt eines Namens: die Pipe, die das Annahmefenster dieser Windows-Sitzung im Betrieb hat
const BETRIEB: &str = "betrieb";
const WARTEN: Duration = Duration::from_secs(120);

pub(crate) struct Gegenstelle {
    prozess: Option<Child>,
    /// Ausgabe bis „bereit“
    gemeldet: String,
    kopie: Option<PathBuf>,
}

impl Gegenstelle {
    pub(crate) fn starten(pipe: &str, eigene: bool) -> Self {
        Self::mit(pipe, eigene, "")
    }

    /// `modus`: siehe `stellt_die_pipe`
    pub(crate) fn mit(pipe: &str, eigene: bool, modus: &str) -> Self {
        Self::prozess("stellt_die_pipe", eigene, &[(PIPE, pipe), (MODUS, modus)])
    }

    fn prozess(test: &str, eigene: bool, umgebung: &[(&str, &str)]) -> Self {
        let mut exe = std::env::current_exe().unwrap();
        let mut kopie = None;
        if !eigene {
            let ziel = std::env::temp_dir().join(format!("nf-cm-{}.exe", uuid::Uuid::new_v4()));
            std::fs::copy(&exe, &ziel).unwrap();
            exe = ziel.clone();
            kopie = Some(ziel);
        }
        let mut prozess = Command::new(exe)
            .args(["--exact", &format!("ipc::cm_tests::{test}"), "--nocapture"])
            .envs(umgebung.iter().copied())
            .stdout(Stdio::piped())
            .spawn()
            .unwrap();
        // Erst weiter, wenn die Gegenstelle so weit ist
        let mut zeile = Vec::new();
        let ausgabe = prozess.stdout.as_mut().unwrap();
        while !zeile.ends_with(b"bereit") {
            let mut zeichen = [0];
            ausgabe.read_exact(&mut zeichen).expect("Gegenstelle ist nicht gestartet");
            zeile.push(zeichen[0]);
        }
        Self {
            prozess: Some(prozess),
            gemeldet: String::from_utf8_lossy(&zeile).into_owned(),
            kopie,
        }
    }

    /// Beendet die Gegenstelle und liefert, was sie gemeldet hat
    pub(crate) fn beenden(&mut self) -> String {
        let Some(mut prozess) = self.prozess.take() else {
            return String::new();
        };
        // Letzte Meldungen abwarten
        std::thread::sleep(Duration::from_millis(500));
        prozess.kill().ok();
        let ausgabe = prozess.wait_with_output().unwrap();
        String::from_utf8_lossy(&ausgabe.stdout).into_owned()
    }
}

impl Drop for Gegenstelle {
    fn drop(&mut self) {
        self.beenden();
        if let Some(kopie) = self.kopie.take() {
            std::fs::remove_file(kopie).ok();
        }
    }
}

fn pfad(name: String) -> String {
    if name == BETRIEB {
        Config::ipc_path(&cm_postfix())
    } else {
        name
    }
}

/// Läuft nur als eigener Prozess. Antwortet wie das Annahmefenster, schickt eine Zustimmung und meldet, ob
/// vom Server Daten kamen. Abweichungen je nach Modus:
/// - `zusatz`: Die Pipe gibt es schon, es kommt eine weitere Instanz dazu. Sie schickt `Close`.
/// - `spaet`: antwortet erst nach einer halben Sekunde
/// - `stumm`: antwortet nie
/// - `anlauf`: trennt die erste Anfrage, beantwortet die zweite nicht, danach wie gewohnt
#[tokio::test]
async fn stellt_die_pipe() {
    let Ok(pipe) = std::env::var(PIPE).map(pfad) else {
        return;
    };
    let modus = std::env::var(MODUS).unwrap_or_default();
    let antwort = if modus == "zusatz" { Data::Close } else { Data::Authorize };
    let mut erste = modus != "zusatz";
    // Wie new_listener beim Annahmefenster: mit den Standardrechten der Pipe
    let mut anlegen = || {
        let instanz = ServerOptions::new().first_pipe_instance(erste).create(&pipe);
        erste = false;
        instanz.unwrap()
    };
    let mut wartend = anlegen();
    println!("{} bereit", ich());
    let ende = Instant::now() + WARTEN;
    let mut anfragen = 0;
    while let Ok(verbunden) = tokio::time::timeout_at(ende, wartend.connect()).await {
        let pipe = std::mem::replace(&mut wartend, anlegen());
        if verbunden.is_err() {
            // Schon wieder weg, bevor die Pipe ihn angenommen hat
            continue;
        }
        println!("angefragt");
        anfragen += 1;
        if modus == "anlauf" && anfragen == 1 {
            continue;
        }
        let stumm = modus == "stumm" || modus == "anlauf" && anfragen == 2;
        let spaet = modus == "spaet";
        let antwort = antwort.clone();
        tokio::spawn(async move {
            if stumm {
                sleep(WARTEN).await;
            }
            if spaet {
                sleep(Duration::from_millis(500)).await;
            }
            let Ok(mut verbindung) = ipc_windows::answer_cm(Connection::new(pipe)).await else {
                println!("getrennt");
                return;
            };
            verbindung.send(&antwort).await.ok();
            while verbindung.next().await.is_ok() {
                println!("empfangen");
            }
            println!("getrennt");
        });
    }
}

/// Läuft nur als eigener Prozess, aufgerufen von annahmefenster-dienst.ps1
#[tokio::test]
async fn verbindet_sich_mit_der_pipe() {
    let Ok(pipe) = std::env::var(CLIENT).map(pfad) else {
        return;
    };
    let ergebnis = match verbinden(&pipe).await {
        Ok(_) => "angenommen",
        Err(_) => "abgelehnt",
    };
    println!("{} Ergebnis: {ergebnis}", ich());
}

/// Läuft nur als eigener Prozess. Fragt beim Annahmefenster an wie der Server, aber ohne es zu prüfen, und
/// meldet, ob es antwortet.
#[tokio::test]
async fn fragt_das_fenster() {
    let Ok(pipe) = std::env::var(FRAGE) else {
        return;
    };
    let id = uuid::Uuid::new_v4();
    let sid = crate::platform::windows::current_process_user_sid_string().unwrap();
    let rueckruf = ipc_windows::cm_callback_listener(&ipc_windows::cm_callback_path(&id), &sid, true);
    let rueckruf = rueckruf.unwrap();
    let mut anfrage = ConnectionTmpl::new(ClientOptions::new().open(&pipe).unwrap());
    anfrage.send(&Data::CmCallback(id.to_string())).await.unwrap();
    let antwort = async {
        rueckruf.connect().await.ok()?;
        Connection::new(rueckruf).next().await.ok()?
    };
    let antwort = tokio::time::timeout(Duration::from_secs(3), antwort).await;
    let ja = matches!(antwort, Ok(Some(Data::Authorize)));
    println!("Antwort: {} bereit", if ja { "ja" } else { "nein" });
    sleep(WARTEN).await;
}

/// Läuft nur als eigener Prozess. Verbindet sich mit jeder Rückruf-Pipe einmal, sobald es sie gibt.
#[tokio::test]
async fn kommt_zuvor() {
    if std::env::var_os(FREMD).is_none() {
        return;
    }
    println!("bereit");
    let mut bekannt = std::collections::HashSet::new();
    let ende = Instant::now() + WARTEN;
    while Instant::now() < ende {
        for pipe in std::fs::read_dir(r"\\.\pipe\").unwrap().flatten() {
            let name = pipe.file_name().to_string_lossy().into_owned();
            if !name.starts_with("nf-cm-") || bekannt.contains(&name) {
                continue;
            }
            let Ok(client) = ClientOptions::new().open(format!(r"\\.\pipe\{name}")) else {
                continue;
            };
            bekannt.insert(name);
            println!("verbunden");
            tokio::spawn(async move {
                if let Ok(Some(_)) = ConnectionTmpl::new(client).next().await {
                    println!("empfangen");
                }
            });
        }
        sleep(Duration::from_millis(5)).await;
    }
}

/// Sitzung und Rechte dieses Prozesses
fn ich() -> String {
    format!(
        "Sitzung {:?}, SYSTEM {}, erhoeht {:?}",
        crate::platform::windows::get_current_process_session_id(),
        crate::platform::is_root(),
        crate::platform::windows::is_elevated(None).ok(),
    )
}

/// Wartet, bis es die Pipe gibt. Ein Fehler heißt immer: Gegenstelle abgelehnt.
async fn verbinden(pipe: &str) -> ResultType<Connection> {
    let ende = Instant::now() + WARTEN;
    loop {
        match ipc_windows::connect_cm(pipe, 1000).await {
            Err(err) if !err.is::<UntrustedCm>() => {
                assert!(Instant::now() < ende, "Pipe nicht erreichbar: {err}");
                sleep(Duration::from_millis(50)).await;
            }
            ergebnis => return ergebnis,
        }
    }
}

async fn stimmt_zu(verbindung: &mut Connection) -> bool {
    let antwort = verbindung.next_timeout(3000).await;
    matches!(antwort, Ok(Some(Data::Authorize)))
}

#[tokio::test]
async fn annahmefenster_gegenstelle_wird_geprueft() {
    for eigene in [true, false] {
        let pipe = parity_tokio_ipc::dummy_endpoint();
        let mut cm = Gegenstelle::starten(&pipe, eigene);
        let verbindung = verbinden(&pipe).await;
        assert_eq!(verbindung.is_ok(), eigene);
        if let Ok(mut verbindung) = verbindung {
            assert!(stimmt_zu(&mut verbindung).await);
            verbindung.send(&Data::ClickTime(0)).await.unwrap();
        }
        assert_eq!(cm.beenden().contains("empfangen"), eigene);
    }
}

// Mehrere Instanzen derselben Pipe: Benutzt wird nur die Verbindung aus dem Prozess, der sie angelegt hat.
#[tokio::test]
async fn annahmefenster_jede_instanz_wird_geprueft() {
    for eigenes_programm in [false, true] {
        let pipe = parity_tokio_ipc::dummy_endpoint();
        let _fenster = Gegenstelle::starten(&pipe, true);
        let mut andere = Gegenstelle::mit(&pipe, eigenes_programm, "zusatz");
        let mut angenommen = 0;
        for _ in 0..12 {
            if let Ok(mut verbindung) = verbinden(&pipe).await {
                assert!(stimmt_zu(&mut verbindung).await, "eigenes Programm: {eigenes_programm}");
                angenommen += 1;
            }
        }
        assert!(angenommen > 0);
        let gemeldet = andere.beenden();
        assert!(gemeldet.contains("angefragt") && !gemeldet.contains("empfangen"), "{gemeldet}");
    }
}

// Kommt auf der Rückruf-Pipe ein anderer zuvor, wartet der Server weiter auf das Annahmefenster.
#[tokio::test]
async fn annahmefenster_andere_verbindung_wird_verworfen() {
    let pipe = parity_tokio_ipc::dummy_endpoint();
    let _fenster = Gegenstelle::mit(&pipe, true, "spaet");
    let mut anderer = Gegenstelle::prozess("kommt_zuvor", false, &[(FREMD, "1")]);
    for _ in 0..3 {
        assert!(stimmt_zu(&mut verbinden(&pipe).await.unwrap()).await);
    }
    let gemeldet = anderer.beenden();
    assert!(gemeldet.contains("verbunden") && !gemeldet.contains("empfangen"), "{gemeldet}");
}

#[tokio::test]
async fn annahmefenster_bekommt_mehrere_versuche() {
    let pipe = parity_tokio_ipc::dummy_endpoint();
    let _fenster = Gegenstelle::mit(&pipe, true, "anlauf");
    assert!(stimmt_zu(&mut verbinden(&pipe).await.unwrap()).await);

    let pipe = parity_tokio_ipc::dummy_endpoint();
    let mut stumm = Gegenstelle::mit(&pipe, true, "stumm");
    assert!(verbinden(&pipe).await.is_err());
    assert_eq!(stumm.beenden().matches("angefragt").count(), 3);
}

// Ein falsches Programm wird sofort abgelehnt, ohne weitere Versuche.
#[tokio::test]
async fn annahmefenster_falsches_programm_ohne_neuen_versuch() {
    let pipe = parity_tokio_ipc::dummy_endpoint();
    let mut andere = Gegenstelle::mit(&pipe, false, "stumm");
    let start = Instant::now();
    assert!(verbinden(&pipe).await.is_err());
    assert!(start.elapsed() < Duration::from_secs(1));
    assert!(andere.beenden().matches("angefragt").count() <= 1);
}

#[tokio::test]
async fn annahmefenster_antwortet_nur_dem_eigenen_programm() {
    for eigene in [true, false] {
        let pipe = parity_tokio_ipc::dummy_endpoint();
        let _fenster = Gegenstelle::starten(&pipe, true);
        let mut server = Gegenstelle::prozess("fragt_das_fenster", eigene, &[(FRAGE, pipe.as_str())]);
        // Die Antwort steht vor „bereit“ und ist schon gelesen
        let gemeldet = server.gemeldet.clone();
        assert!(gemeldet.contains(if eigene { "Antwort: ja" } else { "Antwort: nein" }), "{gemeldet}");
        server.beenden();
    }
}

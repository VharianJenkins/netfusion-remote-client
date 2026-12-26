//! NetFusion Remote: Prüfung der Gegenstelle des Annahmefensters. Ein eigener Prozess stellt die Pipe
//! bereit, entweder mit diesem Programm oder mit einer Kopie an einem anderen Ort.
//! `.github/scripts/annahmefenster-dienst.ps1` nutzt dieselben Bausteine mit anderen Benutzerrechten.
use super::*;
use hbb_common::tokio::{
    net::windows::named_pipe::ServerOptions,
    time::{sleep, Duration, Instant},
};
use std::{
    io::Read,
    path::PathBuf,
    process::{Child, Command, Stdio},
};

const PIPE: &str = "NF_TEST_CM_PIPE";
const ZUSATZ: &str = "NF_TEST_CM_ZUSATZ";
const CLIENT: &str = "NF_TEST_CM_CLIENT";
const WARTEN: Duration = Duration::from_secs(60);

pub(crate) struct Gegenstelle {
    prozess: Option<Child>,
    kopie: Option<PathBuf>,
}

impl Gegenstelle {
    pub(crate) fn starten(pipe: &str, eigene: bool) -> Self {
        Self::mit(pipe, eigene, false)
    }

    /// `zusatz`: Die Pipe gibt es schon, es kommt eine weitere Instanz dazu
    fn mit(pipe: &str, eigene: bool, zusatz: bool) -> Self {
        let mut exe = std::env::current_exe().unwrap();
        let mut kopie = None;
        if !eigene {
            let ziel = std::env::temp_dir().join(format!("nf-cm-{}.exe", uuid::Uuid::new_v4()));
            std::fs::copy(&exe, &ziel).unwrap();
            exe = ziel.clone();
            kopie = Some(ziel);
        }
        let mut befehl = Command::new(exe);
        befehl
            .args(["--exact", "ipc::cm_tests::stellt_die_pipe", "--nocapture"])
            .env(PIPE, pipe)
            .stdout(Stdio::piped());
        if zusatz {
            befehl.env(ZUSATZ, "1");
        }
        let mut prozess = befehl.spawn().unwrap();
        // Erst weiter, wenn die Pipe da ist
        let mut zeile = Vec::new();
        let ausgabe = prozess.stdout.as_mut().unwrap();
        while !zeile.ends_with(b"bereit") {
            let mut zeichen = [0];
            ausgabe.read_exact(&mut zeichen).expect("Gegenstelle ist nicht gestartet");
            zeile.push(zeichen[0]);
        }
        Self {
            prozess: Some(prozess),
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

/// Läuft nur als eigener Prozess. Antwortet wie das Annahmefenster, schickt eine Zustimmung und meldet, ob
/// vom Server Daten kamen.
#[tokio::test]
async fn stellt_die_pipe() {
    let Ok(pipe) = std::env::var(PIPE) else {
        return;
    };
    let antwort = if std::env::var_os(ZUSATZ).is_some() { Data::Close } else { Data::Authorize };
    let mut erste = std::env::var_os(ZUSATZ).is_none();
    // Wie new_listener beim Annahmefenster: mit den Standardrechten der Pipe
    let mut anlegen = || {
        let instanz = ServerOptions::new().first_pipe_instance(erste).create(&pipe);
        erste = false;
        instanz.unwrap()
    };
    let mut wartend = anlegen();
    println!("{} bereit", ich());
    let ende = Instant::now() + WARTEN;
    while let Ok(verbunden) = tokio::time::timeout_at(ende, wartend.connect()).await {
        if verbunden.is_err() {
            // Schon wieder weg, bevor die Pipe ihn angenommen hat
            wartend.disconnect().ok();
            continue;
        }
        let anfrage = Connection::new(std::mem::replace(&mut wartend, anlegen()));
        let antwort = antwort.clone();
        tokio::spawn(async move {
            let Ok(mut verbindung) = ipc_windows::answer_cm(anfrage).await else {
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
    let Ok(pipe) = std::env::var(CLIENT) else {
        return;
    };
    let ergebnis = match verbinden(&pipe).await {
        Ok(_) => "angenommen",
        Err(_) => "abgelehnt",
    };
    println!("{} Ergebnis: {ergebnis}", ich());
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

#[tokio::test]
async fn annahmefenster_gegenstelle_wird_geprueft() {
    for eigene in [true, false] {
        let pipe = parity_tokio_ipc::dummy_endpoint();
        let mut cm = Gegenstelle::starten(&pipe, eigene);
        let verbindung = verbinden(&pipe).await;
        assert_eq!(verbindung.is_ok(), eigene);
        if let Ok(mut verbindung) = verbindung {
            let antwort = verbindung.next_timeout(3000).await.unwrap();
            assert!(matches!(antwort, Some(Data::Authorize)));
            verbindung.send(&Data::ClickTime(0)).await.unwrap();
        }
        assert_eq!(cm.beenden().contains("empfangen"), eigene);
    }
}

// Mehrere Instanzen derselben Pipe: Benutzt wird nur die Verbindung, die das eigene Programm geöffnet hat.
#[tokio::test]
async fn annahmefenster_jede_instanz_wird_geprueft() {
    let pipe = parity_tokio_ipc::dummy_endpoint();
    let _eigene = Gegenstelle::starten(&pipe, true);
    let _andere = Gegenstelle::mit(&pipe, false, true);
    let (mut angenommen, mut abgelehnt) = (0, 0);
    for _ in 0..40 {
        match verbinden(&pipe).await {
            Ok(mut verbindung) => {
                angenommen += 1;
                let antwort = verbindung.next_timeout(3000).await.unwrap();
                assert!(matches!(antwort, Some(Data::Authorize)));
            }
            Err(_) => abgelehnt += 1,
        }
    }
    assert!(angenommen > 0 && abgelehnt > 0, "{angenommen} angenommen, {abgelehnt} abgelehnt");
}

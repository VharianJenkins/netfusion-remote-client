# NetFusion Remote – Client

Dieser Fork von [RustDesk](https://github.com/rustdesk/rustdesk) ist der Fernwartungs-Client
von **NetFusion Systems** (Arnsberg, https://net-fusion.eu). Er steht wie das Original unter
der **AGPL-3.0**; der vollständige Quellcode aller Änderungen liegt in diesem Repository.

## Änderungen gegenüber RustDesk

- Programmname „NetFusion Remote“ (technisch `NetFusion-Remote`, da RustDesk keine Leerzeichen
  im Namen erlaubt), eigene Symbole und Dateiinformationen
- Fest eingebauter eigener ID-/Relay-Server und öffentlicher Server-Schlüssel
  (`src/common.rs`, Funktion `apply_netfusion_branding`), Servereinstellungen für Kunden ausgeblendet
- Keine Anfragen an fremde STUN-Server: IPv6- und WebRTC-Direktverbindungen sind fest abgeschaltet
  (`disable_foreign_stun_servers` in `src/common.rs`)
- Zugang unter Windows fest vorgegeben (`apply_netfusion_windows_role` in `src/common.rs`). Ein
  Einmalkennwort gibt es in beiden Versionen nicht.
  - Portable Version: nimmt Verbindungen nur per Klick am Gerät an.
  - Installierte Version: Mit festem Kennwort (Schlüssel des Geräts) verbindet sich der Techniker ohne
    Klick. Ohne Schlüssel geht es nur per Klick. Der Kunde kann auch mit Schlüssel „nur per Klick“ wählen.
    Den Freigabemodus „Kennwort“ gibt es nicht mehr. Ist er noch gespeichert oder kommt er vom Server, wirkt
    er wie „Beides“.
  - Den Schlüssel setzt nur der Assistent (`--password` mit Administratorrechten). In der Oberfläche lässt
    er sich nicht setzen oder ändern, damit kein Anrufer den Kunden dazu überreden kann. Der Kunde kann den
    dauerhaften Zugriff unter *Einstellungen → Sicherheit* beenden. Dazu muss er die Einstellungen mit
    Administratorrechten oder der Entsperr-PIN freischalten.
  - Das Verbindungsfenster lässt sich nicht verstecken.
  - Läuft auf dem PC der installierte Dienst, nimmt er die Verbindungen an, auch während die portable
    Version offen ist. Er gibt ihr keine Auskunft über seine Einstellungen. Sie weist deshalb nur darauf
    hin, dass ein dauerhafter Zugriff bestehen kann (`flutter/lib/netfusion/nf_zugang.dart`).
  - Als installiert gilt nur das Programm im Ordner, den die Installation in der Registry (HKLM) einträgt.
  - Ein festes Kennwort aus dem Benutzerprofil wird bei der Installation nicht in den Dienst übernommen.
  - Feste Kennwörter, die schon im Dienst stehen, bleiben bei einem Update gültig. Deshalb nach dem
    Update den Schlüssel jedes Geräts neu setzen.
- Der direkte IP-Zugriff ist unter Windows und in beiden Android-Apps fest abgeschaltet
  (`disable_direct_access` in `src/common.rs`). Eingehende Verbindungen kommen nur über den eigenen Server.
- Zwischenablage: Von der Gegenseite werden nur bekannte Sonderformate angenommen (`accepts` in
  `src/clipboard.rs`).
- Sitzungen beginnen nur mit ausgehandeltem Schlüssel (`identity_handshake` in `src/server.rs`), auch über das
  Relay. Passt der beim Server hinterlegte Schlüssel nicht mehr, wird die Verbindung beendet und das Gerät
  meldet seinen Schlüssel von selbst neu an. Der nächste Versuch nach etwa 15 Sekunden gelingt dann.
  - Der Techniker bekommt dazu eine Meldung und keine Nachfrage „Trotzdem fortfahren?“
    (`refuse_unencrypted` in `src/client.rs`). Das gilt auch gegenüber älteren Geräten und für die
    Portweiterleitung. Von selbst verbindet sich das Programm danach nicht neu.
  - Kommt die Meldung immer wieder, passt meist die Version oder der Serverschlüssel nicht: NetFusion Remote
    auf beiden Seiten aktualisieren.
  - Der Techniker verbindet sich nur mit der Nummer des Geräts und über unseren Server. Eine IP-Adresse und
    `nummer@server` sind gesperrt, `nummer/r` (immer über das Relay) geht weiter. Die Meldung kommt
    vor dem Verbindungsaufbau (`refuse_foreign_address` in `src/client.rs`).
  - Die frühere Nachfrage ist aus Oberfläche und Programm entfernt.
- Der Server spricht nur mit dem eigenen Annahmefenster (`connect_cm` in `src/ipc/windows.rs`, nur Windows).
  Das Fenster ruft dafür über eine eigene Pipe zurück (`answer_cm`). Vor dem ersten Datensatz prüft der Server
  auf dieser Verbindung Prozess, Windows-Sitzung und Programmpfad. Passt etwas nicht oder lässt es sich nicht
  prüfen, endet die Verbindung.
  - Laufen die installierte und die portable Version gleichzeitig, passt der Programmpfad nicht zusammen. Bis
    das andere Annahmefenster geschlossen ist, werden neue Verbindungen dann beendet.
- Portweiterleitung, auch für RDP, nur mit Mux (`src/port_forward.rs`, `src/port_forward_mux.rs`): Alle Zugriffe
  einer Weiterleitung laufen über einen gemeinsamen, verschlüsselten Tunnel. Der Schalter dafür entfällt
  (`require_port_forward_mux` in `src/common.rs`). Nutzt eine Seite kein Mux, sagt eine Meldung, wo NetFusion
  Remote zu aktualisieren ist. Version 1.5.5 kann Mux und hat es ab Werk eingeschaltet.
- Die Kunden-App überträgt keinen Ton und nimmt keine Sprachanrufe an (`audio_refused` in
  `src/server/connection.rs`). Techniker und Kunde telefonieren. Ihr Manifest
  (`flutter/android/app/src/kunde/AndroidManifest.xml`) nimmt die Rechte für das Mikrofon heraus.
- Keine Aufzeichnung: Die Aufnahme ist unter Windows und in beiden Android-Apps fest abgeschaltet
  (`disable_recording` in `src/common.rs`), auch die automatische. Weder der Server noch der Schalter im
  Verbindungsfenster schalten sie ein (`permission` in `src/server/connection.rs`). Auch der Techniker kann
  nicht aufnehmen, selbst wenn ein Gerät mit einer älteren Version es noch erlaubt (`recording_disabled`).
  Knopf und Tastenkürzel sind ausgeblendet.
  - Grenze: Die Sperre wirkt über unseren Client. Wer das Bild empfängt, könnte es mit einem veränderten
    Client oder einem anderen Programm trotzdem aufzeichnen. Technisch verhindern lässt sich das nicht.
  - Ältere Versionen von NetFusion Remote haben die Sperre noch nicht. Sie greift, sobald Gerät oder
    Techniker die neue Version nutzt.
- Bildschirmfotos sind bewusst erlaubt: Der Techniker kann in der Sitzung einzelne Bilder speichern, das Gerät
  fragt dafür nicht eigens nach. Die Kundentexte müssen das nennen („nicht als Video aufgezeichnet“ statt
  „nicht aufgezeichnet“): `flutter/lib/netfusion/nf_kunde_page.dart`, `nf_screen_tip` in `src/lang` und
  `res/msi/Package/Language/Package.en-us.wxl`.
- Geräte von Kunden antworten nicht auf die Gerätesuche im lokalen Netz (`disable_lan_discovery` in
  `src/common.rs`). RustDesk nennt dort Nummer, Rechnername, Benutzername und MAC-Adresse.
- „Seiten wechseln“ ist abgeschaltet: Jede Verbindung braucht einen Klick oder den Schlüssel des Geräts.
  Der Menüpunkt ist ausgeblendet, eine solche Anmeldung wird mit einer Meldung abgelehnt.
- Vorgaben kommen nur aus dem Programm. `custom.txt` und Servereinstellungen im Dateinamen werden nicht
  gelesen, auf keinem System. Beim Abgleich mit RustDesk darf `read_custom_client` nicht zurückkommen.
- Eigener Build-Workflow `.github/workflows/netfusion-build.yml` (nur Windows)

- Zwei Android-Apps aus demselben Code (`flutter/lib/netfusion`, `NfTresor.kt`). Die Umgebungsvariable
  `NF_ROLLE` beim Gradle-Build wählt die App:
  - `kunde` (`eu.netfusion.remote.kunde`): Zustimmung einholen, Bildschirm freigeben. Kann keine
    anderen Geräte steuern, jede Verbindung wird am Gerät angenommen, es gibt kein Kennwort.
    Portweiterleitung lehnt sie schon bei der Anmeldung ab, auch wenn der Server sie erlaubt.
    Solange diese App auf dem Bildschirm oder eine Anfrage offen ist, wirken Tippen, Wischen, Tastatur und
    Zurück des Technikers nicht (`nfGesperrt` in `InputService.kt`). So kann er nichts selbst annehmen.
    Nach dem Annehmen deshalb zuerst „Startseite“ drücken, danach lässt sich das Gerät normal bedienen.
    Solange ein Techniker verbunden ist, lehnt sie Anfragen anderer Nummern sofort ab
    (`netfusion_refuses_request` in `src/common.rs`).
  - `techniker` (`eu.netfusion.remote.techniker`): Geräteliste, Verbinden, Sitzungsprotokoll. Gibt
    selbst nichts frei. Token und Geräte-Schlüssel liegen verschlüsselt im Android Keystore und
    werden erst nach der Bildschirmsperre lesbar.

## Android-Build

An Kunden geht nur ein Lauf mit gesetztem Haken „auslieferung“: Er baut ohne Cache. Alle anderen Läufe tragen
`-TESTBAU` im Namen. Die Apps `NUR-TEST` sind für den Emulator und mit einem Wegwerfschlüssel signiert.

Vor Android 12 verwirft die Kunden-App Tipper, solange eine andere App darüber liegt (Blaulichtfilter, schwebende
Fenster), und sagt das dem Kunden.

*Actions → NetFusion Remote – Android → Run workflow*. Er startet nur von Hand, weil jeder Lauf mit dem echten
Schlüssel signiert. Vom Branch `android` nicht bauen, er enthält den alten Code und Workflow.

Bei der Kunden-App endet die ganze Sitzung (Verbindungen, Bedienungshilfe), sobald die Bildschirmaufnahme endet, das
Gerät gesperrt oder die App geschlossen wird (`nfSitzungBeenden` in `MainService.kt`).

Nötig sind die beiden Variablen unten und die Secrets `ANDROID_SIGNING_KEY` (PKCS12, Base64, Alias `netfusion`)
und `ANDROID_KEY_STORE_PASSWORD`. Updates müssen immer mit demselben Schlüssel signiert werden.
Fehlt eine der beiden Variablen, bricht der Workflow ab. Nur der Job `signieren` bekommt die Secrets. Er
vergleicht das Zertifikat mit dem der veröffentlichten Kunden-App 0.2.0 und bricht bei einer Abweichung ab.

Der Workflow veröffentlicht nichts, die APKs liegen einen Tag als Artefakte am Lauf. Nach der Freigabe wird die
geprüfte APK gesondert von Hand veröffentlicht. Ins öffentliche Release `netfusion-latest` gehört nur die
Kunden-App.

Windows und Android zählen getrennt: Die Windows-Version folgt `Cargo.toml` (1.5.x), die der Apps steht als
`APP_VERSION` in `netfusion-android.yml` (0.x) und gilt für beide Apps. Die 0.2.0 ist schon veröffentlicht,
deshalb geht es mit 0.3.0 weiter. Den `versionCode` liefert die Laufnummer des Workflows, er steigt mit jedem
neuen Lauf. Bei „Re-run“ bleibt er gleich, für eine neue Fassung also einen neuen Lauf starten.

## Build

1. Unter *Settings → Secrets and variables → Actions → Variables* setzen:
   - `NF_RENDEZVOUS_SERVER` – z. B. `remote.net-fusion.eu`
   - `NF_RS_PUB_KEY` – Inhalt von `id_ed25519.pub` des Servers
2. *Actions → NetFusion Remote – Windows-Build → Run workflow*
3. EXE und MSI erscheinen unter *Releases → netfusion-latest*.

Veröffentlicht wird nur, wenn der Aufrufer von `flutter-build.yml` ausdrücklich `release: true` angibt.

**Achtung bei alten Zweigen:** Ein von Hand gestarteter Workflow läuft in der Fassung des gewählten Zweigs.
Früher abgezweigte Zweige haben `netfusion-build.yml` noch ohne die Sperre auf `master` und würden
direkt nach `netfusion-latest` veröffentlichen. Das gilt für `android`, `pflege/testbau-klick`,
`pruefen/datenschutz`, `pruefen/nur-mit-klick` und jeden anderen Zweig ohne den Job `nur-master`. Den Workflow
dort nie starten und vor dem Start immer prüfen, dass `master` gewählt ist.

Der Workflow läuft nur auf `master` und bekommt keine Secrets. Vor dem Veröffentlichen laufen die
Rust-Tests. Kommt eine Signatur dazu, nur die dafür nötigen Secrets einzeln übergeben.

Testbau ohne Veröffentlichung: *Actions → NetFusion Remote – Windows-Testbau* (`netfusion-testbau.yml`).
Er startet auch bei jedem Push auf `pflege/**`, außer wenn sich nur `docs/` oder `*.md` im Hauptordner geändert
haben, führt die Rust-Tests unter Windows aus und legt EXE und MSI für einen Tag als Artefakt ab. Sein Token
darf nur lesen, ein Release kann er nicht anlegen.

## Workflows

Aktiv sind `ci.yml`, `netfusion-build.yml`, `netfusion-testbau.yml`, `netfusion-android.yml` und
`update-webpki-roots.yml`, dazu `flutter-build.yml`, `bridge.yml` und
`third-party-RustDeskTempTopMostWindow.yml`, die nur aufgerufen werden.

Unter `.github/workflows-abgeschaltet/` liegen die übrigen Workflows von RustDesk. GitHub führt sie dort
nicht aus. Sie bauen für andere Systeme, veröffentlichen unter fremdem Namen oder setzen Regeln des
RustDesk-Projekts durch.

## Abgleich mit RustDesk

Einmal im Monat und nach jeder Version von RustDesk. Zuletzt geprüft am 21.12.2026 bis Commit
`bfd51e9259dd838eb6e5e90d7b31de825c477581`, abgezweigt von `689a3d0e9d2298ba9640ad24c74bcb642ee941fe`.
`hbb_common` steht auf `4aa4ed26519b15ede45ca3fa5b955c687b4cd3ae`, demselben Stand wie im Original.

1. Eigenen Branch `pflege/<thema>` von `master` anlegen und das Original nur lesend holen:
   `git fetch https://github.com/rustdesk/rustdesk master`
2. Alle Commits seit der letzten Prüfung durchsehen: `git log <zuletzt geprüft>..FETCH_HEAD`. Dazu
   `Cargo.lock`, `flutter/pubspec.lock`, den Stand von `libs/hbb_common` und die
   [Sicherheitsmeldungen](https://github.com/rustdesk/rustdesk/security/advisories). Viele Korrekturen
   sind im Titel nicht als Sicherheitskorrektur erkennbar, deshalb die Beschreibung lesen.
3. Je Korrektur festhalten, ob sie Windows oder die Android-Apps betrifft. Übernommen wird nach der Regel
   unter „Sicherheitskorrekturen seit der Abzweigung“, eine je Commit, mit `git cherry-pick -n <commit>` und dem
   Original-Commit in der Nachricht.
4. Nach dem Zusammenführen prüfen, dass diese Punkte erhalten sind:
   - eigener Server und Schlüssel (`apply_netfusion_branding` in `src/common.rs`)
   - keine fremden STUN-Server (`disable_foreign_stun_servers`, die Abfragen in `test_ipv6` und in
     `src/rendezvous_mediator.rs`)
   - beide Android-Rollen (`apply_netfusion_android_role`, `initPages` in `home_page.dart`)
   - keine Portweiterleitung in der Kunden-App (`permission` in `src/server/connection.rs`)
   - Zugang unter Windows (`apply_netfusion_windows_role`): portabel nur mit Klick, installiert ohne
     Einmalkennwort, Verbindungsfenster immer sichtbar (`allow-hide-cm`)
   - festes Kennwort in der Oberfläche nur entfernen (`isChangePermanentPasswordDisabled` in
     `flutter/lib/common.dart`, `set_permanent_password_with_result` in `src/ui_interface.rs`)
   - kein `custom.txt`: `read_custom_client` darf nicht zurückkommen
   - „Seiten wechseln“ aus: `SwitchSidesResponse` in `src/server/connection.rs` wird abgelehnt
   - keine Antwort auf die Gerätesuche (`disable_lan_discovery`)
   - kein direkter IP-Zugriff (`disable_direct_access`)
   - Freigabemodus „Kennwort“ wirkt wie „Beides“ (Anmeldung in `src/server/connection.rs`,
     `nfFreigabemodus` in `flutter/lib/netfusion/nf_zugang.dart`)
   - Zwischenablage nur mit bekannten Sonderformaten (`accepts` in `src/clipboard.rs`)
   - `EnableOthers` bleibt aus: `create_cliprdr_context(true, false, …)` in
     `libs/clipboard/src/context_send.rs`, das zweite Argument ist `false`
   - keine Sitzung ohne ausgehandelten Schlüssel (`identity_handshake` in `src/server.rs`,
     `handle_request_relay` in `src/rendezvous_mediator.rs`, `refuse_unencrypted` in `src/client.rs`)
   - keine Verbindung zu einer IP-Adresse oder über einen anderen Server: `refuse_foreign_address` steht in
     `src/client/io_loop.rs` und am Anfang von `listen` in `src/port_forward.rs`
   - Gegenstelle des Annahmefensters prüfen: nur `connect_cm` in `src/ipc.rs` führt zu `_cm`,
     `start_ipc` in `src/server/connection.rs` beendet sonst die Verbindung (`UntrustedCm`)
   - Portweiterleitung nur mit Mux (`connect_port_forward_if_needed` in `src/server/connection.rs`,
     `login_mux` in `src/port_forward.rs`)
   - kein Ton in der Kunden-App (`audio_refused` in `src/server/connection.rs`, `createAudioRecorder` in
     `AudioRecordHandle.kt`)
   - Lizenzfenster des MSI: `preprocess.py` ändert `License.rtf` nicht, `test_license.py` läuft im Bau
   - keine Aufzeichnung (`disable_recording` und `recording_disabled` in `src/common.rs`, `permission` und
     `recording_after_switch` in `src/server/connection.rs`, `update_record_state` in `src/client/io_loop.rs`)
   - Löschen entzogener Schlüssel (`nfOhneEntzogene` in `flutter/lib/netfusion/nf_api.dart`)
5. Neue Workflows aus dem Original nach `.github/workflows-abgeschaltet/` verschieben.
6. Die Tabelle der Sicherheitskorrekturen ergänzen, die nicht übernommenen erneut prüfen und den zuletzt geprüften Commit oben eintragen.

Vor dem Merge müssen auf dem Branch grün sein:

- `ci.yml`: Rust-Tests, darunter `keine_fremden_stun_server`, `vorgaben_kommen_nicht_von_aussen`,
  `seitenwechsel_wird_immer_abgelehnt`, `kunden_app_lehnt_portweiterleitung_ab`,
  `kunden_app_nimmt_nur_einen_techniker_an`, `kunden_app_ohne_freigabe_beendet_verbindungen`,
  `kunden_app_ohne_api_kamera_und_terminal`,
  `keine_antwort_auf_geraetesuche`, `oberflaeche_kann_festes_kennwort_nur_entfernen`,
  `verbindungsfenster_laesst_sich_nicht_verstecken`, `direkter_ip_zugriff_bleibt_aus`,
  `freigabemodus_kennwort_wirkt_wie_beides`, `nur_bekannte_sonderformate_werden_angenommen`,
  `nur_passend_bemasste_bilder_werden_angenommen`, `sitzung_nur_mit_ausgehandeltem_schluessel`,
  `relay_verlangt_immer_verschluesselung`, `aufzeichnung_bleibt_aus`, `ohne_schluessel_nur_eine_meldung` und
  `portweiterleitung_nur_mit_ausgehandeltem_schluessel`
- Portweiterleitung und fremde Adressen: `nur_die_nummer_wird_angenommen`, `portweiterleitung_nur_mit_mux`,
  `techniker_leitet_nur_mit_mux_weiter` und
  `portweiterleitung_verbindet_sich_nicht_mit_fremder_adresse` in `ci.yml`,
  `techniker_verbindet_sich_nicht_mit_fremder_adresse` in `netfusion-testbau.yml`
- Kunden-App ohne Ton und abgeschaltete Tastenkürzel: `kunden_app_uebertraegt_keinen_ton` und
  `abgeschaltetes_hat_kein_tastenkuerzel` in `ci.yml`, `shortcut_model_test.dart` in `netfusion-testbau.yml`
- Bildschirmfotos: `bildschirmfotos_werden_beantwortet` in `ci.yml` und `techniker_bittet_um_bildschirmfoto`
  in `netfusion-testbau.yml`
- Annahmefenster: `annahmefenster_gegenstelle_wird_geprueft`, `annahmefenster_jede_instanz_wird_geprueft`,
  `nur_das_eigene_annahmefenster_nimmt_an` und `.github/scripts/annahmefenster-dienst.ps1` in
  `netfusion-testbau.yml`
- `netfusion-testbau.yml`: Tests und Bau unter Windows, darunter `bilder_der_zwischenablage_werden_geprueft`
  und `netfusion_startseite_test.dart` (Hinweistexte in der schmalen Spalte). Nur dort laufen auch
  `techniker_nimmt_nicht_auf` und `techniker_beginnt_keine_sitzung_ohne_schluessel`
- `netfusion-android.yml`: alle Flutter-Tests, darunter `netfusion_test.dart`, und beide Apps

Danach mit dem neuen Bau die Verbindungstests von Assistent, Konsole und Apps wiederholen. Erst
`netfusion-build.yml` auf `master` veröffentlicht die Windows-Programme.

### Sicherheitskorrekturen seit der Abzweigung

Übernommen werden nur Korrekturen für Windows oder Android, die den Zugang, die Rechte, das Ende einer
Sitzung, die Verschlüsselung oder bekannte Lücken in Abhängigkeiten betreffen. Alles andere (andere Systeme,
Bedienung, Übersetzungen, neue Funktionen) bleibt bis zum nächsten Wechsel auf eine neue RustDesk-Version
liegen. Durchgesehen sind alle 72 Commits von `689a3d0e` bis `bfd51e92`. Die Tabelle nennt jeden mit
Sicherheitsbezug, auch Grenzfälle. Die übrigen sind Bedienung, Darstellung, Übersetzung, Doku oder Bauabläufe.

| Commit im Original | Inhalt | Betrifft | Übernommen | Grund |
|---|---|---|---|---|
| `573e6a60`, `863c672f`, `58279186` | OpenSSL 3.5.5 (`openssl` 0.10.78) und zstd aktualisiert | Windows, Android | ja, `f42a1b4a` | bekannte Lücken in Abhängigkeiten |
| `b93b3360` | Rechner nach der Sitzung auch dann sperren, wenn das Senden scheitert | Windows | ja, `be92f1c2` | Ende der Sitzung |
| `df2602df` | API-Anfragen über den Server nur nach dem Schlüsselaustausch | Windows, Android | ja, `44db92ae` | Verschlüsselung |
| `0d0ed8b3` | Härtung aus den Meldungen #17396 bis #17402 | Windows, Android | ja, `02be8c3f` | Rechte und Eingaben der Gegenseite |
| `51e32937` | virtuelle Bildschirme nur mit Tastaturrecht ändern | Windows | ja, `e27d5073` | Rechte |
| `dff642df` | Tasten loslassen, wenn das Tastaturrecht entzogen wird | Windows | ja, `bf519cff` | Rechte |
| `15624fb6` | Tasten loslassen, wenn der Steuernde getrennt wird | Windows | ja, `f4125f37` | Ende der Sitzung |
| `79c881d0` | Tasten auch im portablen Dienst loslassen | Windows | ja, `fc083e66` | Ende der Sitzung |
| `bfd51e92` | `arboard`: strengere Prüfung und Korrekturen bei Bildern in der Zwischenablage | Windows | ja, `e1eee753` | Prüfung von Bilddaten. Derselbe Commit `08845a50` wie im Original, fest in `Cargo.lock`. Fork von 1Password/arboard, Lizenz MIT oder Apache-2.0 |
| `2b9ff2a8` | `CustomActions.dll` im MSI signieren | Windows | nein | Die Programme sind noch nicht signiert. Pflicht, sobald signiert wird |
| `2d5254a6` | Grenzen für die Gerätesuche im LAN | Windows, Android | nein | wirkt nur beim Suchenden, NetFusion Remote nutzt die Suche nicht |
| `16475187` | veraltete API-Adresse beim Seitenwechsel | Windows | nein | „Seiten wechseln“ ist abgeschaltet |
| `9795cc06` | Dateiübertragung schneller; verspätete Bestätigungen werden dabei ignoriert | Windows | nein | Tempo. Die Prüfung der Bestätigungen gehört zur neuen Leseschleife |
| `536249f4` | WebRTC nach einem Netzwerkfehler weiter lesen | Windows | nein | Verfügbarkeit, WebRTC ist abgeschaltet |
| `c3fe5efc` | Privatmodus: virtuellen Bildschirm beim Start der Aufnahme melden | Windows | nein | Anzeige beim Steuernden, der Schutz des Bildschirms ändert sich nicht |
| `f8c0e742` | Privatmodus: Auflösung des virtuellen Bildschirms anpassen | Windows | nein | Darstellung |
| `d5cec7d4` | Kameraansicht greift nicht mehr in die Tastatur des Steuernden ein | Windows (Steuernder) | nein | Bedienung, betrifft Akzenttasten in anderen Programmen |
| `895e5bfb` | rechte Alt-Taste beim Verlassen der Sitzung loslassen | Windows (Steuernder) | nein | Bedienung, nur mit Eingabequelle 2 und im Web |
| `65131e61` | AltGr im Web-Client loslassen | keins von beiden | nein | nur Web |
| `431aea0c` | Anmeldekennwort nur am Anmelde- oder Sperrbildschirm eintippen | Linux-Ziele | nein | Ziele von NetFusion Remote sind Windows und Android |
| `a0a92e9a` | Sperrtaste nicht am Sperrbildschirm senden | Linux, macOS | nein | anderes System |
| `4bc7c921`, `90c8cff4`, `302a3c36` | hängende Tasten loslassen | Linux | nein | anderes System |
| `ab110839` | Privatmodus | Linux | nein | anderes System, neue Funktion |
| `b8a26b91` | Einstellungen beim Benutzerwechsel abgleichen | macOS | nein | anderes System |
| `0ecb288f` | TLS-Prüfung beim Laden von CMake | Linux (Docker) | nein | Docker-Bau wird nicht genutzt |
| `70e85d26` | Datenschutzlink mit HTTPS | alte Oberfläche | nein | wird nicht ausgeliefert |

Ohne Vorlage im Original sind `serde_json` 1.0.157 und `crossbeam-channel` 0.5.15 aktualisiert (`9a5855c8`).

`quinn-proto` 0.11.15 hat bekannte Lücken, die auch im Original offen sind. Das Paket steht nur in
`Cargo.lock`: HTTP/3 ist nicht eingeschaltet, es wird nicht mitgebaut. Bei jedem Abgleich prüfen, ob das
noch stimmt.

## Später

- Einstellungen im Dienst nur mit Administratorrechten annehmen
- Bei der Installation über die EXE nicht mehr die ganze Profildatei übernehmen
- `api-server` fest vorgeben
- Beim Update keine Kopie von `custom.txt` mehr zwischenlagern

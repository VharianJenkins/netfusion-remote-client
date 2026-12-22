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
    Klick. Ohne Schlüssel geht es nur per Klick.
  - Läuft auf dem PC der installierte Dienst, nimmt er die Verbindungen an, auch während die portable
    Version offen ist. Er gibt ihr keine Auskunft über seine Einstellungen. Sie weist deshalb nur darauf
    hin, dass ein dauerhafter Zugriff bestehen kann (`flutter/lib/netfusion/nf_zugang.dart`).
  - Als installiert gilt nur das Programm im Ordner, den die Installation in der Registry (HKLM) einträgt.
  - Ein festes Kennwort aus dem Benutzerprofil wird bei der Installation nicht in den Dienst übernommen.
  - Feste Kennwörter, die schon im Dienst stehen, bleiben bei einem Update gültig. Deshalb nach dem
    Update den Schlüssel jedes Geräts neu setzen.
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
  - `techniker` (`eu.netfusion.remote.techniker`): Geräteliste, Verbinden, Sitzungsprotokoll. Gibt
    selbst nichts frei. Token und Geräte-Schlüssel liegen verschlüsselt im Android Keystore und
    werden erst nach der Bildschirmsperre lesbar.

## Android-Build

*Actions → NetFusion Remote – Android → Run workflow*. Der Workflow startet auch bei jedem Push auf den Branch
`android`, der `flutter/`, `src/` oder den Workflow selbst ändert. Den Branch nach dem Merge auf den Stand von
`master` bringen; bis dahin nicht von dort bauen, er enthält den alten Code.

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
   unter „Bewusst nicht übernommen“, eine je Commit, mit `git cherry-pick -n <commit>` und dem
   Original-Commit in der Nachricht.
4. Nach dem Zusammenführen prüfen, dass diese Punkte erhalten sind:
   - eigener Server und Schlüssel (`apply_netfusion_branding` in `src/common.rs`)
   - keine fremden STUN-Server (`disable_foreign_stun_servers`, die Abfragen in `test_ipv6` und in
     `src/rendezvous_mediator.rs`)
   - beide Android-Rollen (`apply_netfusion_android_role`, `initPages` in `home_page.dart`)
   - keine Portweiterleitung in der Kunden-App (`permission` in `src/server/connection.rs`)
   - Zugang unter Windows (`apply_netfusion_windows_role`): portabel nur mit Klick, installiert ohne
     Einmalkennwort
   - kein `custom.txt`: `read_custom_client` darf nicht zurückkommen
   - „Seiten wechseln“ aus: `SwitchSidesResponse` in `src/server/connection.rs` wird abgelehnt
   - keine Antwort auf die Gerätesuche (`disable_lan_discovery`)
   - Löschen entzogener Schlüssel (`nfOhneEntzogene` in `flutter/lib/netfusion/nf_api.dart`)
5. Neue Workflows aus dem Original nach `.github/workflows-abgeschaltet/` verschieben.
6. Die Liste „Bewusst nicht übernommen“ durchgehen und den zuletzt geprüften Commit oben eintragen.

Vor dem Merge müssen auf dem Branch grün sein:

- `ci.yml`: Rust-Tests, darunter `keine_fremden_stun_server`, `vorgaben_kommen_nicht_von_aussen`,
  `seitenwechsel_wird_immer_abgelehnt`, `kunden_app_lehnt_portweiterleitung_ab` und
  `keine_antwort_auf_geraetesuche`
- `netfusion-testbau.yml`: Tests und Bau unter Windows
- `netfusion-android.yml`: alle Flutter-Tests, darunter `netfusion_test.dart`, und beide Apps

Danach mit dem neuen Bau die Verbindungstests von Assistent, Konsole und Apps wiederholen. Erst
`netfusion-build.yml` auf `master` veröffentlicht die Windows-Programme.

### Bewusst nicht übernommen

Übernommen werden nur Korrekturen für Windows oder Android, die den Zugang, die Rechte, das Ende einer
Sitzung, die Verschlüsselung oder bekannte Lücken in Abhängigkeiten betreffen. Alles andere (andere Systeme,
Bedienung, Übersetzungen, neue Funktionen) bleibt bis zum nächsten Wechsel auf eine neue RustDesk-Version
liegen; die Tabelle nennt nur die Grenzfälle.

| Commit im Original | Inhalt | Grund | Wiedervorlage |
|---|---|---|---|
| `2d5254a6` | Grenzen für die Gerätesuche im LAN | wirkt nur beim Suchenden, NetFusion Remote nutzt die Suche nicht | nächster Abgleich |
| `2b9ff2a8` | `CustomActions.dll` im MSI signieren | die Programme sind noch nicht signiert | Pflicht, sobald signiert wird |
| `bfd51e92` | Bilder in der Zwischenablage (`arboard`) | Fehlerkorrektur ohne bekannten Sicherheitsbezug, wechselt eine Abhängigkeit | nächster Abgleich |

`quinn-proto` 0.11.15 hat bekannte Lücken, die auch im Original offen sind. Das Paket steht nur in
`Cargo.lock`: HTTP/3 ist nicht eingeschaltet, es wird nicht mitgebaut. Bei jedem Abgleich prüfen, ob das
noch stimmt.

## Später

- Einstellungen im Dienst nur mit Administratorrechten annehmen
- Bei der Installation über die EXE nicht mehr die ganze Profildatei übernehmen
- `api-server` fest vorgeben
- Beim Update keine Kopie von `custom.txt` mehr zwischenlagern

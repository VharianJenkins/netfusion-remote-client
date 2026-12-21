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
- Zugang unter Windows fest vorgegeben (`apply_netfusion_windows_role` in `src/common.rs`): Die portable
  Version nimmt Verbindungen nur per Klick am Gerät an. Die installierte Version lässt ohne Klick nur das
  feste Kennwort zu, kein Einmalkennwort.
  - Als installiert gilt nur das Programm im Ordner, den die Installation in der Registry (HKLM) einträgt.
  - Ein festes Kennwort aus dem Benutzerprofil wird bei der Installation nicht in den Dienst übernommen.
  - „Seiten wechseln“: Der Rückwechsel ist gesperrt, wo Verbindungen per Klick angenommen werden.
- Vorgaben kommen nur aus dem Programm. `custom.txt` und Servereinstellungen im Dateinamen werden nicht
  gelesen, auf keinem System. Beim Abgleich mit RustDesk darf `read_custom_client` nicht zurückkommen.
- Eigener Build-Workflow `.github/workflows/netfusion-build.yml` (nur Windows)

- Zwei Android-Apps aus demselben Code (`flutter/lib/netfusion`, `NfTresor.kt`). Die Umgebungsvariable
  `NF_ROLLE` beim Gradle-Build wählt die App:
  - `kunde` (`eu.netfusion.remote.kunde`): Zustimmung einholen, Bildschirm freigeben. Kann keine
    anderen Geräte steuern, jede Verbindung wird am Gerät angenommen, es gibt kein Kennwort.
  - `techniker` (`eu.netfusion.remote.techniker`): Geräteliste, Verbinden, Sitzungsprotokoll. Gibt
    selbst nichts frei. Token und Geräte-Schlüssel liegen verschlüsselt im Android Keystore und
    werden erst nach der Bildschirmsperre lesbar.

## Android-Build

*Actions → NetFusion Remote – Android → Run workflow*. Nötig sind die beiden Variablen unten und die
Secrets `ANDROID_SIGNING_KEY` (PKCS12, Base64, Alias `netfusion`) und `ANDROID_KEY_STORE_PASSWORD`.
Updates müssen immer mit demselben Schlüssel signiert werden.

## Build

1. Unter *Settings → Secrets and variables → Actions → Variables* setzen:
   - `NF_RENDEZVOUS_SERVER` – z. B. `remote.net-fusion.eu`
   - `NF_RS_PUB_KEY` – Inhalt von `id_ed25519.pub` des Servers
2. *Actions → NetFusion Remote – Windows-Build → Run workflow*
3. EXE und MSI erscheinen unter *Releases → netfusion-latest*.

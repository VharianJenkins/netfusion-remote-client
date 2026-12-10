# NetFusion Remote – Client

Dieser Fork von [RustDesk](https://github.com/rustdesk/rustdesk) ist der Fernwartungs-Client
von **NetFusion Systems** (Arnsberg, https://net-fusion.eu). Er steht wie das Original unter
der **AGPL-3.0**; der vollständige Quellcode aller Änderungen liegt in diesem Repository.

## Änderungen gegenüber RustDesk

- Programmname „NetFusion Remote“ (technisch `NetFusion-Remote`, da RustDesk keine Leerzeichen
  im Namen erlaubt), eigene Symbole und Dateiinformationen
- Fest eingebauter eigener ID-/Relay-Server und öffentlicher Server-Schlüssel
  (`src/common.rs`, Funktion `apply_netfusion_branding`), Servereinstellungen für Kunden ausgeblendet
- Eigener Build-Workflow `.github/workflows/netfusion-build.yml` (nur Windows)

## Build

1. Unter *Settings → Secrets and variables → Actions → Variables* setzen:
   - `NF_RENDEZVOUS_SERVER` – z. B. `remote.net-fusion.eu`
   - `NF_RS_PUB_KEY` – Inhalt von `id_ed25519.pub` des Servers
2. *Actions → NetFusion Remote – Windows-Build → Run workflow*
3. EXE und MSI erscheinen unter *Releases → netfusion-latest*.

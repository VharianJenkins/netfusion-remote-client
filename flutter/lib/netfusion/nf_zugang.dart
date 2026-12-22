// NetFusion Remote: Was die Startseite über den Zugang zu diesem PC sagt.
// Ohne Abhängigkeiten, damit alle Zustände testbar sind.

const _festesKennwort = 'use-permanent-password';

/// Der Freigabemodus „Kennwort“ wirkt wie „Beides“, siehe src/server/connection.rs. Er kann noch
/// gespeichert sein oder vom Server kommen.
String nfFreigabemodus(String gespeichert) =>
    gespeichert == 'password' ? '' : gespeichert;

/// Schlüssel des Hinweistexts, oder null, solange noch nichts feststeht.
///
/// [portabel]: Dieses Programm gibt die Annahme per Klick fest vor.
/// [installiertAufPc]: Auf diesem PC ist NetFusion Remote installiert.
/// [geladen]: [approveMode] und [verificationMethod] stammen vom laufenden Server.
/// [kennwort]: 'Y' oder 'N', leer, wenn der Server nicht antwortet.
String? nfZugangHinweis({
  required bool portabel,
  required bool installiertAufPc,
  required bool geladen,
  required String approveMode,
  required String verificationMethod,
  required String kennwort,
}) {
  // Neben der portablen Version kann der installierte Dienst Verbindungen annehmen. Er gibt ihr
  // keine Auskunft, sie sieht nur ihre eigenen Vorgaben.
  if (portabel) {
    return installiertAufPc ? 'nf_installed_beside_tip' : 'nf_click_only_tip';
  }
  if (!geladen) return null;
  if (approveMode == 'click') return 'nf_click_only_tip';
  if (verificationMethod != _festesKennwort) return 'desk_tip';
  switch (kennwort) {
    case 'Y':
      return 'nf_unattended_tip';
    case 'N':
      return 'nf_click_only_tip';
    default:
      return 'nf_unattended_unknown_tip';
  }
}

/// Das Feld für das Einmalkennwort erscheint nur, wenn dieses Kennwort auch gilt.
bool nfZeigtEinmalkennwort({
  required bool portabel,
  required bool geladen,
  required String approveMode,
  required String verificationMethod,
}) =>
    !portabel &&
    geladen &&
    approveMode != 'click' &&
    verificationMethod != _festesKennwort;

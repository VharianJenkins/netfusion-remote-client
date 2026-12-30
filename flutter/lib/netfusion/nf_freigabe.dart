// NetFusion Remote: Was die Kunden-App über die laufende Freigabe sagt.
// Ohne Abhängigkeiten, damit alle Zustände testbar sind.

/// Android hat die Bildschirmaufnahme beendet, zum Beispiel beim Sperren des Geräts.
/// [warBereit]: Die Aufnahme lief in dieser Freigabe schon einmal.
bool nfAufnahmeUnterbrochen({required bool aufnahme, required bool warBereit}) =>
    !aufnahme && warBereit;

String nfFreigabeStatus({
  required bool aufnahme,
  required bool warBereit,
  required bool verbunden,
  required bool server,
}) {
  if (nfAufnahmeUnterbrochen(aufnahme: aufnahme, warBereit: warBereit)) {
    return 'Android hat die Bildschirmfreigabe beendet, zum Beispiel weil das '
        'Gerät gesperrt wurde. Ihr Techniker sieht nichts mehr.';
  }
  if (!aufnahme) return 'Bitte bestätigen Sie die Bildschirmaufnahme.';
  if (verbunden) return 'Verbunden. Ihr Techniker sieht jetzt Ihren Bildschirm.';
  if (server) return 'Bereit. Warten Sie auf die Anfrage Ihres Technikers.';
  return 'Verbindung zum NetFusion-Server wird aufgebaut …';
}

/// Hinweis auf der ersten Seite, nachdem eine Freigabe geendet hat.
String nfEndeHinweis({required bool warBereit}) => warBereit
    ? 'Die Sitzung ist beendet. Niemand hat mehr Zugriff auf dieses Gerät.'
    : 'Ihr Bildschirm wurde nicht freigegeben, weil die Abfrage von Android '
        'abgebrochen wurde. Sie können es hier noch einmal versuchen.';

/// Die Bedienungshilfe darf nur an sein, solange der Kunde freigibt.
/// [geprueft]: Der Stand von Android ist bekannt. Vorher sähe eine noch laufende
/// Freigabe nach dem Öffnen der App wie beendet aus.
bool nfFernsteuerungAusschalten({
  required bool geprueft,
  required bool freigabe,
  required bool fernsteuerung,
}) =>
    geprueft && !freigabe && fernsteuerung;

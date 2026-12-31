// NetFusion Remote: Was die Kunden-App über die Freigabe sagt.
// Ohne Abhängigkeiten, damit alle Zustände testbar sind.

String nfFreigabeStatus({
  required bool aufnahme,
  required bool verbunden,
  required bool server,
  bool nurDateien = false,
}) {
  if (!aufnahme) return 'Bitte bestätigen Sie die Bildschirmaufnahme.';
  if (nurDateien) return 'Verbunden. Ihr Techniker kann Dateien übertragen.';
  if (verbunden) {
    return 'Verbunden. Ihr Techniker sieht jetzt Ihren Bildschirm. Öffnen Sie '
        'die App, bei der Sie Hilfe brauchen.';
  }
  if (server) return 'Bereit. Warten Sie auf die Anfrage Ihres Technikers.';
  return 'Verbindung zum NetFusion-Server wird aufgebaut …';
}

/// Überschrift der Freigabeseite, passend zu [nfFreigabeStatus].
String nfFreigabeTitel(
    {required bool aufnahme, required bool verbunden, required bool server}) {
  if (aufnahme && verbunden) return 'Ihr Techniker ist verbunden';
  if (aufnahme && server) return 'Bereit für Ihren Techniker';
  return 'Freigabe wird vorbereitet';
}

/// So heißt der Knopf überall in der Kunden-App, auch in den Hinweistexten.
const kNfAnnehmen = 'Annehmen';
const kNfAblehnen = 'Ablehnen';

/// Hinweis auf der ersten Seite, nachdem eine Freigabe geendet hat.
/// [warBereit]: Die Bildschirmaufnahme lief in dieser Freigabe.
String nfEndeHinweis({required bool warBereit}) => warBereit
    ? 'Die Freigabe ist beendet, Ihr Techniker ist getrennt. Sie endet '
        'auch, wenn das Gerät gesperrt oder ein Telefonat beendet wird. '
        'Für eine neue Sitzung stimmen Sie hier noch einmal zu.'
    : 'Ihr Bildschirm wurde nicht freigegeben, weil die Abfrage von Android '
        'abgebrochen wurde. Sie können es hier noch einmal versuchen.';

/// Steht unter jeder Anfrage: Name und Nummer meldet die Gegenseite selbst.
const kNfNameUngeprueft =
    'Dieser Name ist nicht geprüft. Nehmen Sie nur an, wenn Sie selbst bei '
    'NetFusion Systems angerufen haben oder den Anrufer kennen und er die '
    'Verbindung gerade ankündigt.';

/// Steht zusätzlich da, wenn schon jemand verbunden ist.
const kNfSchonVerbunden =
    'Achtung: Es ist schon ein Techniker verbunden. Nehmen Sie nur an, wenn er '
    'Ihnen am Telefon sagt, dass er sich gerade neu verbindet oder Dateien '
    'überträgt.';

/// Bilder der Gegenseite nur anzeigen, wenn sie mitgeschickt wurden. Eine Adresse würde
/// vor der Annahme geladen und fremden Servern die IP-Adresse des Kunden verraten.
String nfBildOhneAdresse(String bild) =>
    bild.trim().startsWith('data:image/') ? bild : '';

/// Die Bedienungshilfe darf nur an sein, solange der Kunde freigibt.
/// [geprueft]: Der Stand von Android ist bekannt. Vorher sähe eine noch laufende
/// Freigabe nach dem Öffnen der App wie beendet aus.
bool nfFernsteuerungAusschalten({
  required bool geprueft,
  required bool freigabe,
  required bool fernsteuerung,
}) =>
    geprueft && !freigabe && fernsteuerung;

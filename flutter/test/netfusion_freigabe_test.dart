// NetFusion Remote: Zustände der Kunden-App während und nach der Freigabe.
import 'package:flutter_hbb/netfusion/nf_freigabe.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Status während der Freigabe', () {
    String status(bool aufnahme, bool verbunden, bool server) =>
        nfFreigabeStatus(
            aufnahme: aufnahme, verbunden: verbunden, server: server);
    expect(status(false, true, true), startsWith('Bitte bestätigen'));
    expect(status(true, false, false),
        startsWith('Verbindung zum NetFusion-Server'));
    // Den Anfang dieses Satzes sucht der Emulator-Test
    expect(status(true, false, true), startsWith('Bereit. Warten Sie'));
    expect(status(true, true, true), startsWith('Verbunden.'));
    // Die Kunden-App ist für den Techniker gesperrt, ohne diesen Satz wirkt das wie ein Defekt
    expect(status(true, true, true), contains('Öffnen Sie die App'));
    expect(
        nfFreigabeStatus(
            aufnahme: true, verbunden: true, nurDateien: true, server: true),
        isNot(contains('Bildschirm')));
  });

  test('Überschrift verspricht nichts vor der Bereitschaft', () {
    String titel(bool aufnahme, bool verbunden, bool server) => nfFreigabeTitel(
        aufnahme: aufnahme, verbunden: verbunden, server: server);
    expect(titel(false, false, true), startsWith('Freigabe wird'));
    expect(titel(true, false, false), startsWith('Freigabe wird'));
    expect(titel(true, false, true), startsWith('Bereit'));
    expect(titel(true, true, true), contains('verbunden'));
  });

  test('Hinweis nach dem Ende unterscheidet Abbruch und Sitzungsende', () {
    expect(nfEndeHinweis(warBereit: true), contains('ist beendet'));
    expect(nfEndeHinweis(warBereit: false), contains('nicht freigegeben'));
  });

  test('Bilder der Gegenseite werden nie aus dem Netz geladen', () {
    for (final url in ['http://a.b/c.png', ' HTTPS://a.b/c.png', 'file:///x']) {
      expect(nfBildOhneAdresse(url), isEmpty, reason: url);
    }
    const eigenes = 'data:image/png;base64,AAAA';
    expect(nfBildOhneAdresse(eigenes), eigenes);
  });

  test('Bedienungshilfe geht ohne Freigabe aus, vorher nie', () {
    bool aus(bool geprueft, bool freigabe, bool an) => nfFernsteuerungAusschalten(
        geprueft: geprueft, freigabe: freigabe, fernsteuerung: an);
    expect(aus(true, false, true), isTrue);
    expect(aus(true, true, true), isFalse);
    expect(aus(true, false, false), isFalse);
    expect(aus(false, false, true), isFalse);
  });
}

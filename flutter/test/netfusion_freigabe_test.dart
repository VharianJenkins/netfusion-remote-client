// NetFusion Remote: Zustände der Kunden-App während und nach der Freigabe.
import 'package:flutter_hbb/netfusion/nf_freigabe.dart';
import 'package:flutter_test/flutter_test.dart';

String _status({
  bool aufnahme = true,
  bool warBereit = true,
  bool verbunden = false,
  bool server = true,
}) =>
    nfFreigabeStatus(
        aufnahme: aufnahme,
        warBereit: warBereit,
        verbunden: verbunden,
        server: server);

void main() {
  test('Status während der Freigabe', () {
    expect(_status(aufnahme: false, warBereit: false),
        startsWith('Bitte bestätigen'));
    expect(_status(server: false), startsWith('Verbindung zum NetFusion-Server'));
    // Den Anfang dieses Satzes sucht der Emulator-Test
    expect(_status(), startsWith('Bereit. Warten Sie'));
    expect(_status(verbunden: true), startsWith('Verbunden.'));
  });

  test('beendete Aufnahme wird erklärt, auch bei stehender Verbindung', () {
    for (final verbunden in [false, true]) {
      expect(_status(aufnahme: false, verbunden: verbunden),
          contains('sieht nichts mehr'));
    }
    expect(nfAufnahmeUnterbrochen(aufnahme: false, warBereit: true), isTrue);
    expect(nfAufnahmeUnterbrochen(aufnahme: false, warBereit: false), isFalse);
    expect(nfAufnahmeUnterbrochen(aufnahme: true, warBereit: true), isFalse);
  });

  test('Hinweis nach dem Ende unterscheidet Abbruch und Sitzungsende', () {
    expect(nfEndeHinweis(warBereit: true), contains('beendet'));
    expect(nfEndeHinweis(warBereit: false), contains('nicht freigegeben'));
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

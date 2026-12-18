// NetFusion Remote: Der QR-Code der Techniker-Konsole wird streng geprüft.
import 'package:flutter_hbb/netfusion/nf_api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('gültiger Code', () {
    final c = NfHandyCode.lesen(
        'NFK1:{"n":1,"von":2,"t":"abc","g":{"123456789":"geheim"}}')!;
    expect(c.nummer, 1);
    expect(c.anzahl, 2);
    expect(c.token, 'abc');
    expect(c.geraete, {'123456789': 'geheim'});
  });

  test('ungültige Geräte-Nummern werden ausgelassen', () {
    final c = NfHandyCode.lesen('NFK1:{"n":1,"von":1,"t":"abc",'
        '"g":{"1/../2":"x","12345678?a=b":"x","987654321":"","111222333":"ok"}}')!;
    expect(c.geraete, {'111222333': 'ok'});
  });

  test('Schlüssel entzogener Geräte fallen weg', () {
    final rest = nfOhneEntzogene({
      '111222333': 'a',
      '444555666': 'b',
      '777888999': 'c',
    }, [
      {'device_id': '111222333', 'revoked': 0},
      {'device_id': '444555666', 'revoked': 1},
    ]);
    // Ein Gerät, das der Server nicht (mehr) nennt, behält seinen Schlüssel
    expect(rest, {'111222333': 'a', '777888999': 'c'});
  });

  test('fremde und kaputte Codes', () {
    for (final t in [
      '',
      'https://example.com',
      'NFK1:',
      'NFK1:{}',
      'NFK1:[1]',
      'NFK1:{"n":1,"von":1,"t":"","g":{}}',
      'NFK1:{"n":3,"von":2,"t":"abc","g":{}}',
      'NFK1:{"n":"1","von":1,"t":"abc","g":{}}',
    ]) {
      expect(NfHandyCode.lesen(t), isNull, reason: t);
    }
  });
}

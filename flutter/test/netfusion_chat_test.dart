// NetFusion Remote: Welches Gespräch die Chatseite der Kunden-App zeigt.
import 'package:flutter_hbb/models/server_model.dart';
import 'package:flutter_hbb/netfusion/nf_kunde_chat.dart';
import 'package:flutter_test/flutter_test.dart';

Client _client(int id, {bool angenommen = true, bool dateien = false}) =>
    Client(id, angenommen, dateien, false, 'Techniker', '12345$id', true, true,
        true);

void main() {
  test('Der verbundene Techniker wird ausgewählt', () {
    expect(nfChatPartner([_client(3)], null)?.id, 3);
    // Gespräch einer früheren Sitzung
    expect(nfChatPartner([_client(4)], 3)?.id, 4);
  });

  test('Ein offenes Gespräch bleibt', () {
    expect(nfChatPartner([_client(3)], 3), isNull);
  });

  test('Ohne angenommene Sitzung gibt es kein Gespräch', () {
    expect(nfChatPartner([], -1), isNull);
    expect(nfChatPartner([_client(3, angenommen: false)], -1), isNull);
    expect(nfChatPartner([_client(3, dateien: true)], -1), isNull);
    expect(nfChatPartner([_client(3)..disconnected = true], -1), isNull);
  });
}

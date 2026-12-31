// NetFusion Remote: Welches Gespräch die Chatseite der Kunden-App zeigt.
import 'package:dash_chat_2/dash_chat_2.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/chat_page.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/chat_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_model.dart';
import 'package:flutter_hbb/netfusion/nf_freigabe.dart';
import 'package:flutter_hbb/netfusion/nf_kunde_chat.dart';
import 'package:flutter_test/flutter_test.dart';

class _Binding extends Fake implements RustdeskImpl {
  final gesendet = <(int, String)>[];
  final getrennt = <int>[];

  @override
  Future<void> cmCloseConnection({required int connId, dynamic hint}) async {
    getrennt.add(connId);
  }

  @override
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      name;

  @override
  String mainGetLocalOption({required String key, dynamic hint}) => '';

  @override
  String getLocalFlutterOption({required String k, dynamic hint}) => '';

  @override
  bool isDisableAb({dynamic hint}) => false;

  @override
  bool isDisableAccount({dynamic hint}) => false;

  @override
  bool isDisableGroupPanel({dynamic hint}) => false;

  @override
  bool isCustomClient({dynamic hint}) => false;

  @override
  String mainGetOptionSync({required String key, dynamic hint}) => '';

  @override
  Future<String> mainGetOption({required String key, dynamic hint}) async => '';

  @override
  String mainGetBuildinOption({required String key, dynamic hint}) => '';

  @override
  Future<void> cmSendChat(
      {required int connId, required String msg, dynamic hint}) async {
    gesendet.add((connId, msg));
  }
}

Client _client(int id,
        {String nummer = 'A', bool angenommen = true, bool dateien = false}) =>
    Client(id, angenommen, dateien, false, 'Techniker $nummer', nummer, true,
        true, true);

void main() {
  final binding = _Binding();

  setUpAll(() async {
    isTest = true;
    platformFFI.setBindingForTesting(binding);
    await initGlobalFFI();
  });

  test('Es zählt die neueste angenommene Verbindung', () {
    expect(nfChatPartner([_client(3)])?.id, 3);
    // Nach einem Netzabbruch steht die alte Verbindung noch in der Liste
    expect(nfChatPartner([_client(5), _client(9)])?.id, 9);
    expect(nfChatPartner([_client(9), _client(5)])?.id, 9);
    expect(nfChatPartner([_client(5), _client(9, angenommen: false)])?.id, 5);
  });

  test('Ohne angenommene Sitzung gibt es kein Gespräch', () {
    expect(nfChatPartner([]), isNull);
    expect(nfChatPartner([_client(3, angenommen: false)]), isNull);
    expect(nfChatPartner([_client(3, dateien: true)]), isNull);
    expect(nfChatPartner([_client(3)..disconnected = true]), isNull);
  });

  test('Eine neu angenommene Verbindung löst die alte ab', () {
    final alt = _client(5), offen = _client(7, angenommen: false);
    final dateien = _client(6, dateien: true), neu = _client(9);
    expect(nfAbgeloest([alt, dateien, offen, neu], neu), [alt, offen]);
    // Dateien übertragen beendet den Bildschirm nicht
    expect(nfAbgeloest([alt, dateien, neu], dateien), isEmpty);
  });

  test('Annehmen trennt genau die alte Verbindung', () {
    final chat = gFFI.chatModel;
    final alt = _client(5), dateien = _client(6, dateien: true);
    final neu = _client(9), fremd = _client(4, nummer: 'B');
    chat.changeCurrentKey(MessageKey('A', 5));
    binding.getrennt.clear();
    nfNachAnnahme([alt, dateien, fremd, neu], dateien, chat);
    expect(binding.getrennt, isEmpty);
    expect(chat.currentKey.connId, 5);
    nfNachAnnahme([alt, dateien, fremd, neu], neu, chat);
    expect(binding.getrennt, [5]);
    expect(chat.currentKey.connId, 9);
  });

  test('Das kleine Chatfenster öffnet die neue Verbindung', () {
    final letzter = MessageKey('A', 5);
    int nummer(List<Client> c) => nfFensterGespraech(c, letzter).connId;
    expect(nummer([_client(9)]), 9);
    expect(nummer([_client(5), _client(9)]), 9);
    expect(nfFensterGespraech([_client(6, nummer: 'B')], letzter).peerId, 'B');
    expect(nummer([]), 5);
  });

  group('Chatseite', () {
    late ChatModel chat;

    Future<void> verbunden(WidgetTester tester, List<Client> clients) async {
      gFFI.serverModel.clients
        ..clear()
        ..addAll(clients);
      chat.notifyListeners();
      await tester.pump();
      await tester.pump();
    }

    Future<void> oeffnen(WidgetTester tester) async {
      chat = gFFI.chatModel..nfKunde = true;
      chat.messages.clear();
      chat.textController.clear();
      binding.gesendet.clear();
      gFFI.serverModel.clients.clear();
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          appBar: AppBar(
              title: NfChatStand(
                  builder: () => Text('Titel ${chat.currentUser?.id}'))),
          body: NfKundeChat(
              child: ChatPage(chatModel: chat, type: ChatPageType.mobileMain)),
        ),
      ));
    }

    Future<void> senden(WidgetTester tester, String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.pump();
      await tester.tap(find.byIcon(Icons.send));
      await tester.pump();
    }

    testWidgets('Ohne Techniker steht dort ein Hinweis', (tester) async {
      await oeffnen(tester);
      expect(find.text(kNfChatLeer), findsOneWidget);
      await verbunden(tester, [_client(2, dateien: true)]);
      expect(find.text(kNfChatLeer), findsOneWidget);
    });

    testWidgets(
        'Nach einem Netzabbruch geht die Nachricht an die neue '
        'Verbindung', (tester) async {
      await oeffnen(tester);
      await verbunden(tester, [_client(5)]);
      await senden(tester, 'eins');
      await verbunden(tester, [_client(5), _client(9, angenommen: false)]);
      await senden(tester, 'zwei');
      await tester.enterText(find.byType(TextField), 'drei');
      await verbunden(tester, [_client(5), _client(9)]);
      // Derselbe Techniker: Der angefangene Text bleibt stehen
      expect(chat.textController.text, 'drei');
      await senden(tester, 'drei');
      expect(binding.gesendet, [(5, 'eins'), (5, 'zwei'), (9, 'drei')]);
    });

    testWidgets('Die Warnung erscheint auch bei schon offener Anfrage',
        (tester) async {
      await oeffnen(tester);
      await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: NfSchonVerbunden())));
      await verbunden(tester, [_client(7, angenommen: false)]);
      expect(find.text(kNfSchonVerbunden), findsNothing);
      await verbunden(tester, [_client(5), _client(7, angenommen: false)]);
      expect(find.text(kNfSchonVerbunden), findsOneWidget);
    });

    testWidgets('An eine nicht angenommene Verbindung geht nichts',
        (tester) async {
      await oeffnen(tester);
      await verbunden(tester, [_client(5)]);
      await senden(tester, 'eins');
      // Ohne neues Bild, wie bei Enter auf einer echten Tastatur
      gFFI.serverModel.clients.single.authorized = false;
      chat.send(
          ChatMessage(text: 'zwei', user: chat.me, createdAt: DateTime.now()));
      await tester.pump();
      expect(binding.gesendet, [(5, 'eins')]);
      expect(chat.messages[chat.currentKey]!.chatMessages, hasLength(1));
      expect(chat.textController.text, 'zwei');
    });

    testWidgets('Ein anderer Techniker bekommt den Entwurf nicht',
        (tester) async {
      await oeffnen(tester);
      await verbunden(tester, [_client(5)]);
      expect(find.text('Titel A'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'nur für A');
      await verbunden(tester, []);
      await verbunden(tester, [_client(6, nummer: 'B')]);
      expect(find.text('Titel B'), findsOneWidget);
      expect(chat.textController.text, isEmpty);
      await senden(tester, 'für B');
      expect(binding.gesendet, [(6, 'für B')]);
    });
  });
}

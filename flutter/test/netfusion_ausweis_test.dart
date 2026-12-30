// NetFusion Remote: Foto, Logo und Firmendaten im Verbindungsfenster gibt es nur mit gültigem Ausweis.
// Mit NF_FOTOS=<Ordner> entstehen Bilder des Fensters.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/server_page.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_model.dart';
import 'package:flutter_hbb/netfusion/nf_ausweis.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

class _Binding extends Fake implements RustdeskImpl {
  final gemerkt = <String>[];

  @override
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      const {
        'Permissions': 'Berechtigungen',
        'Connected': 'Verbunden',
        'Disconnect': 'Verbindung trennen',
        'Accept': 'Akzeptieren',
        'Cancel': 'Abbrechen',
        'Accept and Elevate': 'Akzeptieren und Rechte erhöhen',
        'Request access to your device': 'Zugriff auf Ihr Gerät angefragt',
      }[name] ??
      name;

  @override
  Future<String> mainGetMyId({dynamic hint}) async => '123456789';

  @override
  bool cmCanElevate({dynamic hint}) => true;

  @override
  String mainGetLocalOption({required String key, dynamic hint}) => '';

  @override
  String getLocalFlutterOption({required String k, dynamic hint}) => '';

  @override
  bool mainIsOptionFixed({required String key, dynamic hint}) =>
      key == kOptionEnableRecordSession;

  @override
  String mainGetOptionSync({required String key, dynamic hint}) => '';

  @override
  Future<String> mainGetOption({required String key, dynamic hint}) async => '';

  @override
  String mainSupportedPrivacyModeImpls({dynamic hint}) => '[["x","y"]]';

  @override
  String mainGetBuildinOption({required String key, dynamic hint}) => '';

  @override
  bool mainSetPeerOptionSync(
      {required String id,
      required String key,
      required String value,
      dynamic hint}) {
    gemerkt.add('$id $key $value');
    return true;
  }
}

Future<String> _png(int b, int h, Color farbe) async {
  final r = ui.PictureRecorder();
  Canvas(r).drawRect(
      Rect.fromLTWH(0, 0, b.toDouble(), h.toDouble()), Paint()..color = farbe);
  final bild = await r.endRecording().toImage(b, h);
  final d = await bild.toByteData(format: ui.ImageByteFormat.png);
  return 'data:image/png;base64,${base64Encode(d!.buffer.asUint8List())}';
}

String _token(String z) => z * 43;
Future<String> _id() async => '123456789';

void main() {
  final binding = _Binding();
  final profil = <String, dynamic>{
    'name': 'Erika Muster',
    'role': 'IT-Technikerin',
    'company': 'Muster IT',
    'street': 'Musterweg 1',
    'city': '12345 Musterstadt',
    'phone': '+49 2931 000000',
    'email': 'hilfe@example.com',
    'website': 'example.com',
    'logo_light': false,
  };

  setUpAll(() async {
    isTest = true;
    platformFFI.setBindingForTesting(binding);
    await initGlobalFFI();
    profil['photo'] = await _png(320, 320, const Color(0xFFCC9966));
    profil['logo'] = await _png(600, 130, const Color(0xFF22D3EE));
    final schrift = File(r'C:\Windows\Fonts\segoeui.ttf');
    if (!schrift.existsSync()) return;
    await (FontLoader('Segoe UI')
          ..addFont(
              Future.value(ByteData.sublistView(schrift.readAsBytesSync()))))
        .load();
  });

  http.Client Function() server(http.Response Function(Map) antwort,
          [List<Map>? anfragen]) =>
      () => MockClient((r) async {
            expect(r.url.path, '/v1/badges/open');
            final d = jsonDecode(r.body) as Map;
            anfragen?.add(d);
            return antwort(d);
          });
  http.Response gut(Map _) => http.Response.bytes(
      utf8.encode(jsonEncode(profil)), 200,
      headers: {'content-type': 'application/json'});

  test('Ohne gültigen Ausweis wird kein Server gefragt', () async {
    for (final avatar in [
      '',
      'https://example.com/person.png',
      'data:image/png;base64,AAAA',
      'nf-ausweis:',
      'nf-ausweis:${'a' * 42}/',
    ]) {
      expect(
          await nfProfil(avatar, _id,
              client: () => fail('Anfrage für $avatar')),
          isNull);
    }
  });

  test('Ausweis wird mit der eigenen Nummer eingelöst, nur einmal', () async {
    final anfragen = <Map>[];
    final c = server(gut, anfragen);
    final p =
        await Future.wait([for (var i = 0; i < 2; i++) nfProfil('nf-ausweis:${_token('a')}', _id, client: c)]);
    expect(p.first!.name, 'Erika Muster');
    expect(p.first!.adresse, 'Musterweg 1, 12345 Musterstadt');
    expect(identical(p[0], p[1]), isTrue);
    expect(anfragen, [
      {'token': _token('a'), 'device_id': '123456789'}
    ]);
  });

  test('Abgelehnt bleibt neutral, Serverfehler wird wiederholt', () async {
    final anfragen = <Map>[];
    expect(
        await nfProfil('nf-ausweis:${_token('b')}', _id,
            client: server((_) => http.Response('{}', 404), anfragen),
            pause: Duration.zero),
        isNull);
    expect(anfragen.length, 1);
    var n = 0;
    expect(
        (await nfProfil('nf-ausweis:${_token('c')}', _id,
                client: server(
                    (d) => ++n < 3 ? http.Response('', 502) : gut(d)),
                pause: Duration.zero))!
            .firma,
        'Muster IT');
  });

  test('Kaputte Bilder werden weggelassen', () {
    final p = NfProfil({'name': 'A', 'photo': 'data:image/png;base64,%%%', 'logo': 'https://example.com/x.png'});
    expect((p.foto, p.logo), (null, null));
  });

  test('Ausweis kommt aus dem Aufruf der Konsole an', () async {
    final t = _token('d');
    expect(
        urlLinkToCmdArgs(Uri.parse('netfusion-remote://connect/987654321?'
            'request-approval=true&nf-ausweis=$t')),
        ['--connect', '987654321', '--request-approval', '--nf-ausweis', t]);
    expect(
        urlLinkToCmdArgs(
            Uri.parse('netfusion-remote://connect/987654321?nf-ausweis=x')),
        ['--connect', '987654321']);
  });

  final fotos = Platform.environment['NF_FOTOS'];
  for (final (name, mitAusweis, angenommen) in [
    ('neutral', false, true),
    ('angefragt', true, false),
    ('verbunden', true, true),
  ]) {
    testWidgets('Fenster $name', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = kConnectionManagerWindowSizeClosedChat;
      addTearDown(tester.view.reset);
      final token = _token(angenommen ? 'e' : 'f');
      if (mitAusweis) {
        await tester.runAsync(
            () => nfProfil('nf-ausweis:$token', _id, client: server(gut)));
      }
      final client = Client(1, angenommen, false, false, 'Fremder Name',
          '73017653', true, true, true)
        ..avatar =
            mitAusweis ? 'nf-ausweis:$token' : 'https://example.com/fremd.png';
      gFFI.serverModel.setShowElevation(true);
      final rand = GlobalKey();
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: MyTheme.lightTheme,
        home: ChangeNotifierProvider.value(
          value: gFFI.serverModel,
          child: RepaintBoundary(
            key: rand,
            child: Scaffold(
                body: Padding(
                    padding: const EdgeInsets.only(
                        top: kDesktopRemoteTabBarHeight),
                    child: buildConnectionCard(client))),
          ),
        ),
      ));
      await tester.pump();
      if (mitAusweis) {
        await tester.runAsync(() async {
          for (final e in find.byType(Image).evaluate()) {
            await precacheImage((e.widget as Image).image, e);
          }
        });
        await tester.pump();
      }
      expect(tester.takeException(), isNull);
      expect(find.text('Erika Muster'),
          mitAusweis ? findsOneWidget : findsNothing);
      expect(find.text('Fremder Name'),
          mitAusweis ? findsNothing : findsOneWidget);
      expect(find.byType(NfFirma), mitAusweis ? findsOneWidget : findsNothing);
      expect(find.byType(Image), findsNWidgets(mitAusweis ? 2 : 0));
      final knopf = find.text(angenommen ? 'Verbindung trennen' : 'Akzeptieren');
      expect(tester.getBottomLeft(knopf).dy,
          lessThan(kConnectionManagerWindowSizeClosedChat.height));
      if (mitAusweis) {
        expect(tester.getBottomLeft(find.byType(NfFirma)).dy,
            lessThan(tester.getTopLeft(knopf).dy));
      }
      if (fotos != null) {
        await tester.runAsync(() async {
          final bild = await (rand.currentContext!.findRenderObject()
                  as RenderRepaintBoundary)
              .toImage(pixelRatio: 2);
          final d = await bild.toByteData(format: ui.ImageByteFormat.png);
          File('$fotos/$name.png')
            ..createSync(recursive: true)
            ..writeAsBytesSync(d!.buffer.asUint8List());
        });
      }
      await tester.pumpWidget(const SizedBox());
    });
  }
}

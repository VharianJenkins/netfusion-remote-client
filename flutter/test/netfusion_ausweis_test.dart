// NetFusion Remote: Foto, Logo und Firmendaten im Verbindungsfenster gibt es nur mit gültigem Ausweis.
// Mit NF_FOTOS=<Ordner> entstehen Bilder des Fensters.
import 'dart:async';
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
import 'package:flutter_hbb/mobile/pages/server_page.dart' as mobil;
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_model.dart';
import 'package:flutter_hbb/netfusion/nf_ausweis.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

// Texte aus der Sprachdatei, damit der Test die echten Längen prüft
String _deutsch(String name) => RegExp('\\("$name", "([^"]+)"\\)')
    .firstMatch(File('../src/lang/de.rs').readAsStringSync())!
    .group(1)!;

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
      }[name] ??
      (name.startsWith('nf_') || name == 'Request access to your device'
          ? _deutsch(name)
          : name);

  @override
  Future<String> mainGetMyId({dynamic hint}) async => '123456789';

  @override
  bool isDisableAb({dynamic hint}) => false;

  @override
  bool isDisableAccount({dynamic hint}) => false;

  @override
  bool isDisableGroupPanel({dynamic hint}) => false;

  @override
  bool isCustomClient({dynamic hint}) => false;

  @override
  bool mainIsInstalled({dynamic hint}) => true;

  @override
  Future<bool> optionSynced({dynamic hint}) async => true;

  @override
  Future<String> mainGetTemporaryPassword({dynamic hint}) async => '';

  @override
  Future<String> mainGetCommon({required String key, dynamic hint}) async => '';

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
    final schriften = [
      for (final f in ['segoeui', 'segoeuib'])
        File('C:\\Windows\\Fonts\\$f.ttf')
    ].where((f) => f.existsSync());
    if (schriften.isNotEmpty) {
      final segoe = FontLoader('Segoe UI');
      for (final f in schriften) {
        segoe.addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())));
      }
      await segoe.load();
    }
    await (FontLoader('MaterialIcons')
          ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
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
    // Die nächste Verbindung prüft neu: entzogen heißt entzogen
    expect(
        await nfProfil('nf-ausweis:${_token('a')}', _id,
            verbindung: 2, client: server((_) => http.Response('{}', 404))),
        isNull);
  });

  test('Abgelehnt bleibt neutral, Serverfehler wird wiederholt', () async {
    final anfragen = <Map>[];
    expect(
        await nfProfil('nf-ausweis:${_token('b')}', _id,
            client: server((_) => http.Response('{}', 404), anfragen),
            pause: Duration.zero),
        isNull);
    expect(anfragen.length, 1);
    // Die Bremse sagt nichts über den Ausweis: später gilt er wieder
    expect(
        await nfProfil('nf-ausweis:${_token('g')}', _id,
            client: server((_) => http.Response('{}', 429)),
            pause: Duration.zero),
        isNull);
    await Future<void>.delayed(Duration.zero);
    expect(await nfProfil('nf-ausweis:${_token('g')}', _id, client: server(gut)),
        isNotNull);
    var n = 0;
    expect(
        (await nfProfil('nf-ausweis:${_token('c')}', _id,
                client: server(
                    (d) => ++n < 3 ? http.Response('', 502) : gut(d)),
                pause: Duration.zero))!
            .firma,
        'Muster IT');
  });

  test('Als Nummer erscheint nie frei gewählter Text', () {
    String nummer(String id) =>
        Client(1, true, false, false, 'x', id, true, true, true).nummer;
    expect(nummer('73017653'), '73017653');
    for (final id in ['NetFusion Systems', 'NetFusion', '', '123', '1234567 8']) {
      expect(nummer(id), _deutsch('nf_no_id'));
    }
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
        ['--connect', '987654321', '--nf-ausweis', 'x']);
    // Ungültig löscht den Ausweis der letzten Verbindung
    nfAusweisMerken('987654321', t);
    nfAusweisMerken('987654321', 'keiner');
    expect(binding.gemerkt,
        ['987654321 nf-ausweis $t', '987654321 nf-ausweis ']);
  });

  final fotos = Platform.environment['NF_FOTOS'];

  Future<void> zeige(WidgetTester tester, String name, Size groesse,
      Widget Function() inhalt,
      {double schrift = 1}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = groesse;
    addTearDown(tester.view.reset);
    final rand = GlobalKey();
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: MyTheme.lightTheme,
      home: MediaQuery(
        data: MediaQueryData(
            size: groesse, textScaler: TextScaler.linear(schrift)),
        child: ChangeNotifierProvider.value(
          value: gFFI.serverModel,
          child: RepaintBoundary(key: rand, child: Scaffold(body: inhalt())),
        ),
      ),
    ));
    // Das Profil ist außerhalb der Testzeit geladen, sein Ergebnis kommt auch nur dort an
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    await tester.pump();
    expect(tester.takeException(), isNull);
    if (fotos == null) return;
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

  Widget fenster(Client client) => Padding(
      padding: const EdgeInsets.only(top: kDesktopRemoteTabBarHeight),
      child: buildConnectionCard(client));

  final lang = {
    'name': 'Maximiliane-Alexandra Mustermann-Beispi',
    'role': 'Leitung Technik und Kundenbetreuung Süd',
    'company': 'Mustermann und Beispiel Gesellschaft für Informationstechnik mbH',
    'street': 'Straße des siebzehnten Beispielmonats 123a, Hinterhaus',
    'city': '12345 Musterstadt-Oberbeispielhausen',
    'phone': '+49 2931 000000 und +49 170 0000000',
    'email': 'eine.sehr.lange.adresse.fuer.den.kundendienst@beispiel.example.com',
    'website': 'www.eine-sehr-lange-webseite-fuer-tests.example.com',
  };
  final lader = <String, Future<NfProfil?> Function(String)>{
    'gut': (t) => nfProfil(t, _id, verbindung: 1, client: server(gut)),
    'hell': (t) => nfProfil(t, _id, verbindung: 1,
        client: server((_) => http.Response.bytes(
            utf8.encode(jsonEncode({...profil, 'logo_light': true})), 200))),
    'lang': (t) => nfProfil(t, _id, verbindung: 1,
        client: server((_) => http.Response.bytes(
            utf8.encode(jsonEncode({...profil, ...lang})), 200))),
  };

  var nr = 0;
  Future<Client> gegenseite(WidgetTester tester, String? art,
      {bool angenommen = true, bool datei = false}) async {
    // Jeder Fall mit eigenem Ausweis, das Ergebnis wird je Ausweis gemerkt
    final avatar = 'nf-ausweis:${'${nr++}'.padLeft(43, 'z')}';
    if (art != null) {
      await tester.runAsync(() async {
        final p = await lader[art]!(avatar);
        // Bilder vorab dekodieren, im Test läuft die Zeit sonst nicht weiter
        for (final b in [p!.foto!, p.logo!]) {
          final fertig = Completer<void>();
          MemoryImage(b).resolve(ImageConfiguration.empty).addListener(
              ImageStreamListener((_, __) => fertig.complete()));
          await fertig.future;
        }
      });
    }
    return Client(1, angenommen, datei, false, 'Jörg, NetFusion Systems',
        '73017653', true, true, true)
      ..avatar = art == null ? 'https://example.com/fremd.png' : avatar;
  }

  final hoch = kConnectionManagerWindowSizeClosedChat;
  const niedrig = Size(300, 490);
  // Echte Schrift der Windows-Oberfläche, damit Breiten und Umbrüche stimmen
  const windows = TargetPlatformVariant({TargetPlatform.windows});
  for (final (name, art, groesse, angenommen, datei, schrift) in [
    ('fremd-angefragt', null, hoch, false, false, 1.0),
    ('fremd-verbunden', null, hoch, true, false, 1.0),
    ('angefragt', 'gut', hoch, false, false, 1.0),
    ('verbunden', 'gut', hoch, true, false, 1.0),
    ('dateien', 'gut', hoch, true, true, 1.0),
    ('niedrig-angefragt', 'gut', niedrig, false, false, 1.0),
    ('niedrig-fremd', null, niedrig, false, false, 1.0),
    ('heller-grund', 'hell', hoch, true, false, 1.0),
    ('lange-texte', 'lang', niedrig, true, false, 1.0),
    ('grosse-schrift', 'lang', niedrig, false, false, 1.5),
  ]) {
    testWidgets('Fenster $name', (tester) async {
      gFFI.serverModel.setShowElevation(true);
      final client = await gegenseite(tester, art,
          angenommen: angenommen, datei: datei);
      await zeige(tester, name, groesse, () => fenster(client),
          schrift: schrift);
      final bestaetigt = art != null;
      expect(find.byType(NfFirma), bestaetigt ? findsOneWidget : findsNothing);
      expect(find.text(_deutsch('nf_unverified')),
          bestaetigt ? findsNothing : findsOneWidget);
      expect(find.text('Jörg, NetFusion Systems'),
          bestaetigt ? findsNothing : findsOneWidget);
      expect(find.byType(Image), findsNWidgets(bestaetigt ? 2 : 0));
      for (final text in angenommen
          ? ['Verbindung trennen']
          : ['Akzeptieren', 'Abbrechen']) {
        expect(find.text(text).hitTestable(), findsOneWidget, reason: text);
      }
      await tester.pumpWidget(const SizedBox());
    }, variant: windows);
  }

  testWidgets('Mit Sprachanruf bleibt „Trennen“ erreichbar', (tester) async {
    gFFI.serverModel.setShowElevation(true);
    final client = await gegenseite(tester, 'gut')
      ..inVoiceCall = true
      ..incomingVoiceCall = true;
    await zeige(tester, 'sprachanruf', niedrig, () => fenster(client));
    expect(find.text('Verbindung trennen').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  }, variant: windows);

  testWidgets('Solange geprüft wird, steht das da', (tester) async {
    await zeige(tester, 'prueft', hoch,
        () => const NfHerkunft(profil: null, prueft: true));
    expect(find.text(_deutsch('nf_checking')), findsOneWidget);
    expect(find.text(_deutsch('nf_unverified')), findsNothing);
  }, variant: windows);

  for (final art in [null, 'gut', 'lang']) {
    testWidgets('Handy, ${art ?? 'fremd'}', (tester) async {
      final client = await gegenseite(tester, art);
      await zeige(
          tester,
          'handy-${art ?? 'fremd'}',
          const Size(340, 480),
          () => SingleChildScrollView(child: mobil.ClientInfo(client)));
      expect(find.byType(NfFirma), art == null ? findsNothing : findsOneWidget);
      expect(find.text(_deutsch('nf_unverified')),
          art == null ? findsOneWidget : findsNothing);
    }, variant: windows);
  }
}

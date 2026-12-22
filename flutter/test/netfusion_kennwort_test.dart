// NetFusion Remote: Das feste Kennwort ist der Schlüssel des Geräts. Der Kunde kann es nur entfernen.
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/desktop_setting_page.dart';
import 'package:flutter_hbb/desktop/pages/server_page.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _Binding extends Fake implements RustdeskImpl {
  String zustand = 'N';
  String freigabemodus = '';
  bool aufnahmeFest = true;
  final List<String> gesetzt = [];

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
  bool mainIsInstalled({dynamic hint}) => true;

  // Vorgabe der installierten Version, siehe apply_netfusion_windows_role
  @override
  bool mainIsOptionFixed({required String key, dynamic hint}) =>
      key == kOptionVerificationMethod ||
      key == kOptionDirectServer ||
      (aufnahmeFest && key == kOptionEnableRecordSession);

  @override
  String mainGetOptionSync({required String key, dynamic hint}) => '';

  @override
  Future<String> mainGetOption({required String key, dynamic hint}) async =>
      key == kOptionApproveMode
          ? freigabemodus
          : key == kOptionVerificationMethod
              ? kUsePermanentPassword
              : '';

  @override
  Future<bool> optionSynced({dynamic hint}) async => true;

  @override
  Future<String> mainGetTemporaryPassword({dynamic hint}) async => '';

  @override
  String mainSupportedPrivacyModeImpls({dynamic hint}) => '[]';

  @override
  String mainGetBuildinOption({required String key, dynamic hint}) => '';

  @override
  Future<String> mainGetCommon({required String key, dynamic hint}) async =>
      key == 'nf-permanent-password-state' ? zustand : '';

  @override
  Future<bool> mainSetPermanentPasswordWithResult(
      {required String password, dynamic hint}) async {
    gesetzt.add(password);
    zustand = password.isEmpty ? 'N' : 'Y';
    return true;
  }
}

void main() {
  final binding = _Binding();

  setUpAll(() async {
    isTest = true;
    platformFFI.setBindingForTesting(binding);
    await initGlobalFFI();
  });

  Future<void> zeigeKarte(WidgetTester tester, String zustand) async {
    binding.zustand = zustand;
    binding.gesetzt.clear();
    await gFFI.serverModel.updatePermanentPasswordState(sofort: true);
    await tester.pumpWidget(MaterialApp(
      navigatorKey: globalKey,
      theme: MyTheme.lightTheme,
      home: Scaffold(
          body: SingleChildScrollView(child: kennwortKarteForTesting())),
    ));
    await tester.pump();
  }

  test('Der Schalter gegen das Setzen des Kennworts ist fest an', () {
    expect(isChangePermanentPasswordDisabled(), isTrue);
  });

  test('Gespeicherter Freigabemodus „Kennwort“ gilt als „Beides“', () async {
    final model = gFFI.serverModel;
    for (final (gespeichert, erwartet) in [
      ('click', 'click'),
      ('password', ''),
      ('', ''),
    ]) {
      binding.freigabemodus = gespeichert;
      await model.updatePasswordModel();
      expect(model.approveMode, erwartet, reason: gespeichert);
    }
  });

  testWidgets('Zur Wahl stehen „Beides“ und „Nur Klick“', (tester) async {
    await zeigeKarte(tester, 'N');
    await tester.tap(find.text('nf_access_both'));
    await tester.pumpAndSettle();
    expect(find.text('nf_access_click'), findsWidgets);
    for (final art in ['password', 'click', 'both']) {
      expect(find.text('Accept sessions via $art'), findsNothing);
    }
  });

  testWidgets('Das Verbindungsfenster bietet keine Aufnahme an',
      (tester) async {
    for (final kamera in [false, true]) {
      // Ohne die feste Vorgabe ist der Schalter da, sonst würde der Test nichts belegen
      for (final fest in [false, true]) {
        binding.aufnahmeFest = fest;
        final client =
            Client(1, true, false, kamera, 'Test', '1', true, true, true);
        await tester.pumpWidget(MaterialApp(
            home: Scaffold(
                body: SizedBox(
                    key: UniqueKey(),
                    width: 300,
                    child: rechteForTesting(client)))));
        expect(find.byIcon(Icons.videocam_rounded, skipOffstage: false),
            fest ? findsNothing : findsOneWidget);
      }
    }
  });

  testWidgets('Direkter IP-Zugriff wird nicht angeboten', (tester) async {
    await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: direktzugriffForTesting())));
    expect(find.text('Enable direct IP access'), findsNothing);
  });

  for (final zustand in ['Y', 'N', '']) {
    testWidgets('Einstellungen bieten kein Kennwort an, Zustand "$zustand"',
        (tester) async {
      await zeigeKarte(tester, zustand);
      expect(find.text('nf_access_both'), findsOneWidget);
      for (final text in [
        'Set permanent password',
        'Use permanent password',
        'Use one-time password',
        'Use both passwords',
        'One-time password length',
        'Numeric one-time password',
      ]) {
        expect(find.text(text), findsNothing, reason: text);
      }
      expect(find.text('nf_remove_access'),
          zustand == 'Y' ? findsOneWidget : findsNothing);
    });
  }

  testWidgets('Der Kunde kann den dauerhaften Zugriff beenden',
      (tester) async {
    await zeigeKarte(tester, 'Y');
    await tester.tap(find.text('nf_remove_access'));
    await tester.pumpAndSettle();
    expect(find.text('nf_remove_access_tip'), findsOneWidget);
    expect(binding.gesetzt, isEmpty);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(binding.gesetzt, ['']);
    expect(find.text('nf_remove_access'), findsNothing);
  });
}

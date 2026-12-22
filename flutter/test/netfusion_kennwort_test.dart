// NetFusion Remote: Das feste Kennwort ist der Schlüssel des Geräts. Der Kunde kann es nur entfernen.
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/desktop_setting_page.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _Binding extends Fake implements RustdeskImpl {
  String zustand = 'N';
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
      key == kOptionVerificationMethod;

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

  test('Setzen ist in allen Menüs gesperrt, auch in der App für Android', () {
    expect(isChangePermanentPasswordDisabled(), isTrue);
  });

  for (final zustand in ['Y', 'N', '']) {
    testWidgets('Einstellungen bieten kein Kennwort an, Zustand "$zustand"',
        (tester) async {
      await zeigeKarte(tester, zustand);
      expect(find.text('Accept sessions via both'), findsOneWidget);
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

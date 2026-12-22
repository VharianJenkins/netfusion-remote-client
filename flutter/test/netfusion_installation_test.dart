// NetFusion Remote: Hinweis und Lizenz auf der Installationsseite.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/desktop/pages/install_page.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _Binding extends Fake implements RustdeskImpl {
  _Binding({this.nurSteuern = false, this.texte = const {}});

  final bool nurSteuern;
  final Map<String, String> texte;

  @override
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      texte[name] ?? name;

  @override
  bool isOutgoingOnly({dynamic hint}) => nurSteuern;

  @override
  String mainGetLocalOption({required String key, dynamic hint}) => '';

  @override
  String mainGetAppNameSync({dynamic hint}) => 'NetFusion-Remote';

  @override
  bool mainIsInstalled({dynamic hint}) => false;

  @override
  String installInstallPath({dynamic hint}) =>
      r'C:\Program Files\NetFusion-Remote';

  @override
  String installInstallOptions({dynamic hint}) => '{}';

  @override
  bool installShowRunWithoutInstall({dynamic hint}) => false;
}

const _windows = TargetPlatformVariant({TargetPlatform.windows});

Future<void> _zeigeSeite(WidgetTester tester, _Binding binding) async {
  platformFFI.setBindingForTesting(binding);
  // Fenstergröße aus runInstallPage, abzüglich Titelleiste
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(800, 600 - 28);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
      theme: MyTheme.lightTheme, home: installPageBodyForTesting()));
  await tester.pump();
}

void main() {
  // Echte Schrift der Windows-Oberfläche, damit die gemessene Höhe stimmt
  final schrift = File(r'C:\Windows\Fonts\segoeui.ttf');
  setUpAll(() async {
    if (!schrift.existsSync()) return;
    final daten = schrift.readAsBytesSync();
    await (FontLoader('Segoe UI')
          ..addFont(Future.value(ByteData.sublistView(daten))))
        .load();
  });

  // Die Testschrift ist viel breiter als eine echte. Kurze Beschriftungen halten die Knopfzeile im Fenster.
  const kurz = {
    'Cancel': 'a',
    'Accept and Install': 'b',
    'Run without install': 'c',
    'agreement_tip': 'd',
    'End-user license agreement': 'e',
    'Change Path': 'f',
  };

  testWidgets('Hinweis steht über dem Knopf, Lizenz im eigenen Repo',
      (tester) async {
    await _zeigeSeite(tester, _Binding(texte: kurz));
    final hinweis = find.text('nf_install_tip');
    expect(hinweis, findsOneWidget);
    expect(find.text('nf_screen_tip'), findsOneWidget);
    expect(tester.getBottomLeft(find.text('nf_screen_tip')).dy,
        lessThanOrEqualTo(tester.getTopLeft(find.text('b')).dy));
    expect(
        find.byTooltip(
            'https://github.com/VharianJenkins/netfusion-remote-client/blob/master/LICENCE'),
        findsOneWidget);
  }, variant: _windows);

  testWidgets('ohne Hinweis, wenn das Programm nur steuert', (tester) async {
    await _zeigeSeite(tester, _Binding(nurSteuern: true, texte: kurz));
    expect(find.text('b'), findsOneWidget);
    expect(find.text('nf_install_tip'), findsNothing);
    expect(find.text('nf_screen_tip'), findsNothing);
  }, variant: _windows);

  testWidgets('deutscher Text passt ohne Scrollen ins Fenster', (tester) async {
    String deutsch(String name) => RegExp('\\("$name", "([^"]+)"\\)')
        .firstMatch(File('../src/lang/de.rs').readAsStringSync())!
        .group(1)!;
    final text = deutsch('nf_install_tip');
    await _zeigeSeite(
        tester,
        _Binding(texte: {
          ...kurz,
          'nf_install_tip': text,
          'nf_screen_tip': deutsch('nf_screen_tip'),
        }));
    final hinweis = tester.getRect(find.text(text));
    final knopf = tester.getRect(find
        .ancestor(of: find.text('b'), matching: find.bySubtype<ElevatedButton>()));
    debugPrint('Hinweis $hinweis, Knopf $knopf');
    expect(knopf.bottom, lessThanOrEqualTo(600 - 28));
  }, variant: _windows, skip: !schrift.existsSync());
}

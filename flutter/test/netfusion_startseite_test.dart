// NetFusion Remote: Der Hinweis zum Zugang passt in die schmale Spalte der Startseite.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/netfusion/nf_startseite.dart';
import 'package:flutter_test/flutter_test.dart';

String _text(String sprache, String name) =>
    RegExp('\\("$name", "([^"]+)"\\)')
        .firstMatch(File('../src/lang/$sprache.rs').readAsStringSync())!
        .group(1)!;

Future<void> _zeige(WidgetTester tester, Size fenster, String text) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = fenster;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: MyTheme.lightTheme,
    home: Scaffold(
      body: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          width: nfSpaltenBreite,
          child: NfStartspalte(children: [
            const SizedBox(height: 60),
            Padding(padding: nfHinweisRand, child: NfHinweistext(text)),
            const SizedBox(key: Key('ende'), height: 160, width: 100),
          ]),
        ),
      ]),
    ),
  ));
}

void main() {
  // Echte Schrift der Windows-Oberfläche, damit die Zeilenumbrüche stimmen
  final schrift = File(r'C:\Windows\Fonts\segoeui.ttf');
  setUpAll(() async {
    if (!schrift.existsSync()) return;
    final daten = schrift.readAsBytesSync();
    await (FontLoader('Segoe UI')
          ..addFont(Future.value(ByteData.sublistView(daten))))
        .load();
  });

  const windows = TargetPlatformVariant({TargetPlatform.windows});
  const hinweise = [
    'nf_click_only_tip',
    'nf_unattended_tip',
    'nf_unattended_unknown_tip',
    'nf_installed_beside_tip',
    'nf_screen_tip',
  ];

  for (final fenster in const [Size(800, 572), Size(400, 240)]) {
    for (final sprache in ['de', 'en']) {
      testWidgets('$sprache, Fenster ${fenster.width} x ${fenster.height}',
          (tester) async {
        for (final name in hinweise) {
          final text = _text(sprache, name);
          await _zeige(tester, fenster, text);
          expect(tester.takeException(), isNull, reason: name);

          final hinweis = tester.getRect(find.text(text));
          expect(hinweis.left, greaterThanOrEqualTo(nfHinweisRand.left));
          expect(hinweis.right,
              lessThanOrEqualTo(nfSpaltenBreite - nfHinweisRand.right));
          if (schrift.existsSync()) {
            final absatz = tester.renderObject<RenderParagraph>(find.descendant(
                of: find.text(text), matching: find.byType(RichText)));
            for (final wort in RegExp(r'\S+').allMatches(text)) {
              final teile = absatz.getBoxesForSelection(TextSelection(
                  baseOffset: wort.start, extentOffset: wort.end));
              expect(teile.map((t) => t.top).toSet(), hasLength(1),
                  reason: '„${wort[0]}“ ist getrennt');
            }
          }

          await tester.ensureVisible(find.byKey(const Key('ende')));
          await tester.pump();
          expect(tester.getRect(find.byKey(const Key('ende'))).bottom,
              lessThanOrEqualTo(fenster.height));
        }
      }, variant: windows);
    }
  }

  test('beide Sprachen nennen Administratorrechte und Entsperr-PIN', () {
    expect(_text('de', 'nf_unattended_tip'),
        contains('Administratorrechte oder Ihre Entsperr-PIN'));
    expect(_text('en', 'nf_unattended_tip'),
        contains('administrator rights or your unlock PIN'));
  });
}

// NetFusion Remote: Hinweis und Einmalkennwort auf der Startseite in allen Zuständen.
import 'package:flutter_hbb/netfusion/nf_zugang.dart';
import 'package:flutter_test/flutter_test.dart';

const fest = 'use-permanent-password';

String? hinweis({
  bool portabel = false,
  bool installiertAufPc = true,
  bool geladen = true,
  String approveMode = '',
  String verificationMethod = fest,
  String kennwort = '',
}) =>
    nfZugangHinweis(
      portabel: portabel,
      installiertAufPc: installiertAufPc,
      geladen: geladen,
      approveMode: approveMode,
      verificationMethod: verificationMethod,
      kennwort: kennwort,
    );

void main() {
  test('portabel: nur per Klick, schon vor dem Laden', () {
    for (final geladen in [false, true]) {
      for (final modus in ['', 'click', 'password']) {
        expect(
          hinweis(
              portabel: true,
              installiertAufPc: false,
              geladen: geladen,
              approveMode: modus),
          'nf_click_only_tip',
        );
      }
    }
  });

  test('portabel neben installierter Version: Hinweis trotz eigenem Klick', () {
    for (final geladen in [false, true]) {
      for (final modus in ['', 'click', 'password']) {
        expect(
          hinweis(portabel: true, geladen: geladen, approveMode: modus),
          'nf_installed_beside_tip',
        );
      }
    }
  });

  test('installiert: Text folgt dem festen Kennwort', () {
    // Auch ein gespeichertes „Kennwort“: Ohne Schlüssel wird am Gerät gefragt
    for (final modus in ['', nfFreigabemodus('password')]) {
      expect(hinweis(approveMode: modus, kennwort: 'Y'), 'nf_unattended_tip');
      expect(hinweis(approveMode: modus, kennwort: 'N'), 'nf_click_only_tip');
      expect(hinweis(approveMode: modus), 'nf_unattended_unknown_tip');
    }
  });

  test('Freigabemodus: „Kennwort“ gilt als „Beides“, „Klick“ bleibt', () {
    expect(nfFreigabemodus('password'), '');
    expect(nfFreigabemodus('click'), 'click');
    expect(nfFreigabemodus(''), '');
  });

  test('installiert, nur per Klick: Kennwort spielt keine Rolle', () {
    for (final kennwort in ['Y', 'N', '']) {
      expect(hinweis(approveMode: 'click', kennwort: kennwort),
          'nf_click_only_tip');
    }
  });

  test('beim Start steht noch kein Text da', () {
    for (final verfahren in ['', fest]) {
      for (final modus in ['', 'click']) {
        for (final kennwort in ['Y', 'N', '']) {
          expect(
            hinweis(
                geladen: false,
                approveMode: modus,
                verificationMethod: verfahren,
                kennwort: kennwort),
            isNull,
          );
        }
      }
    }
  });

  test('Einmalkennwort nur, wenn es gilt', () {
    bool zeigt({
      bool portabel = false,
      bool geladen = true,
      String modus = '',
      String verfahren = '',
    }) =>
        nfZeigtEinmalkennwort(
          portabel: portabel,
          geladen: geladen,
          approveMode: modus,
          verificationMethod: verfahren,
        );
    expect(zeigt(), isTrue);
    expect(hinweis(verificationMethod: ''), 'desk_tip');
    expect(zeigt(geladen: false), isFalse);
    expect(zeigt(portabel: true), isFalse);
    expect(zeigt(modus: 'click'), isFalse);
    expect(zeigt(verfahren: fest), isFalse);
  });
}

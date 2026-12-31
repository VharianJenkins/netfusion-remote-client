// NetFusion Remote – Kunden-App: Zustimmungen einholen, dann den Bildschirm freigeben.
import 'dart:async';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/mobile/pages/home_page.dart';
import 'package:flutter_hbb/mobile/pages/server_page.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_model.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'nf_api.dart';
import 'nf_freigabe.dart';

class NfKundePage extends StatefulWidget implements PageShape {
  NfKundePage({Key? key}) : super(key: key);

  @override
  final title = 'Freigabe';

  @override
  final icon = const Icon(Icons.mobile_screen_share);

  @override
  final List<Widget> appBarActions = [];

  @override
  State<NfKundePage> createState() => _NfKundePageState();
}

/// Zurück-Taste während der Freigabe.
Future<void> nfFragtSitzungBeenden() async {
  final kontext = globalKey.currentContext;
  if (kontext == null) return;
  final beenden = await showDialog<bool>(
    context: kontext,
    builder: (c) => AlertDialog(
      title: const Text('Sitzung beenden?'),
      content: const Text('Ihr Techniker wird getrennt. Möchten Sie nur eine '
          'andere App öffnen, nutzen Sie die Home-Taste.'),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Weiter freigeben')),
        TextButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Beenden')),
      ],
    ),
  );
  if (beenden == true) await gFFI.serverModel.stopService();
}

enum _Schritt { datenschutz, zugriff, freigabe }

class _NfKundePageState extends State<NfKundePage> {
  var _schritt = _Schritt.datenschutz;
  bool _ok = false;
  bool _laeuft = false;
  String? _fehler;
  String? _hinweis;

  /// Der Stand von Android (Aufnahme, Bedienungshilfe) ist abgefragt.
  bool _geprueft = false;

  /// Die Bildschirmaufnahme lief in dieser Freigabe schon einmal.
  bool _warBereit = false;
  final ServerModel _modell = gFFI.serverModel;

  @override
  void initState() {
    super.initState();
    _modell.addListener(_statusGeaendert);
    // Läuft die Freigabe noch (App neu geöffnet), direkt die Nummer zeigen.
    if (_modell.isStart) _schritt = _Schritt.freigabe;
    _standAbfragen();
    _modell.checkAndroidPermission();
  }

  Future<void> _standAbfragen() async {
    await gFFI.invokeMethod('check_service');
    // Die Antworten kommen als eigene Nachrichten, erst die Bedienungshilfe, dann die Aufnahme
    await Future.delayed(const Duration(seconds: 1));
    _geprueft = true;
    if (!_modell.isStart && !_modell.mediaOk && !_laeuft) {
      // Rest einer Freigabe, die mit der App abgebrochen wurde: Gerät sicher abmelden
      await _modell.stopService();
    }
    _statusGeaendert();
  }

  @override
  void dispose() {
    _modell.removeListener(_statusGeaendert);
    super.dispose();
  }

  void _statusGeaendert() {
    if (!mounted) return;
    if (!_warBereit && _modell.isStart && _modell.mediaOk) {
      _warBereit = true;
    }
    if (nfFernsteuerungAusschalten(
        geprueft: _geprueft && !_laeuft,
        freigabe: _modell.isStart,
        fernsteuerung: _modell.inputOk)) {
      gFFI.invokeMethod('stop_input');
    }
    if (_laeuft) return;
    if (_modell.isStart && _schritt != _Schritt.freigabe) {
      setState(() => _schritt = _Schritt.freigabe);
    } else if (!_modell.isStart && _schritt == _Schritt.freigabe) {
      // Freigabe beendet oder abgelehnt: für die nächste Sitzung neu zustimmen.
      // Eine noch offene Anfrage ist damit hinfällig.
      gFFI.dialogManager.dismissAll();
      gFFI.chatModel.close();
      // Auch „Sitzung beenden?“ und „Fernsteuerung einschalten“ schließen
      Navigator.of(context).popUntil((r) => r.isFirst);
      _gehe(_Schritt.datenschutz, hinweis: nfEndeHinweis(warBereit: _warBereit));
      _warBereit = false;
    }
  }

  void _gehe(_Schritt s, {String? hinweis}) => setState(() {
        _schritt = s;
        _hinweis = hinweis;
        _ok = false;
        _fehler = null;
      });

  Future<void> _freigeben() async {
    setState(() {
      _laeuft = true;
      _fehler = null;
    });
    try {
      final geraet = await DeviceInfoPlugin().androidInfo;
      var name = '${geraet.manufacturer} ${geraet.model}'.trim();
      if (name.length > 64) name = name.substring(0, 64);
      // Ohne gespeicherte Zustimmung wird nichts freigegeben.
      await NfApi.ruf('POST', '/v1/consents', body: {
        'device_id': await bind.mainGetMyId(),
        'mode': 'once',
        'privacy_version': kNfDatenschutzVersion,
        'full_access_version': kNfZugriffVersion,
        'accepted_privacy': true,
        'accepted_full_access': true,
        'hostname': name,
      });
      await _modell.checkRequestNotificationPermission();
      await _modell.startService();
      if (mounted) setState(() => _schritt = _Schritt.freigabe);
    } catch (e) {
      if (mounted) {
        setState(() => _fehler = e is NfFehler
            ? e.text
            : 'Die Freigabe konnte nicht gestartet werden.');
      }
    } finally {
      _laeuft = false;
      if (mounted) {
        setState(() {});
        _statusGeaendert();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider.value(
      value: _modell,
      child: SafeArea(
        child: SingleChildScrollView(
          key: ValueKey(_schritt),
          // ServerModel blättert bei einer neuen Anfrage hierher
          controller: _modell.controller,
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: switch (_schritt) {
                _Schritt.datenschutz => _datenschutz(),
                _Schritt.zugriff => _zugriff(),
                _Schritt.freigabe => const _Freigabe(),
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _seite(String titel, String text, List<Widget> inhalt) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(titel,
              style: const TextStyle(
                  fontSize: 24, fontWeight: FontWeight.w600, height: 1.25)),
          const SizedBox(height: 8),
          Text(text, style: const TextStyle(fontSize: 16, height: 1.45)),
          const SizedBox(height: 20),
          ...inhalt,
        ],
      );

  Widget _haken(String text) => CheckboxListTile(
        value: _ok,
        onChanged: _laeuft ? null : (v) => setState(() => _ok = v ?? false),
        controlAffinity: ListTileControlAffinity.leading,
        contentPadding: EdgeInsets.zero,
        title: Text(text, style: const TextStyle(fontSize: 15, height: 1.4)),
      );

  Widget _knopf(String text, VoidCallback? aktion) => FilledButton(
        onPressed: aktion,
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
        child: Text(text, style: const TextStyle(fontSize: 16)),
      );

  Widget _datenschutz() => _seite(
        'Willkommen bei NetFusion Remote',
        'Mit dieser App kann Ihr Techniker Ihnen auf diesem Gerät helfen. '
            'Geben Sie es nur frei, wenn Sie gerade mit NetFusion Systems sprechen.',
        [
          if (_hinweis != null) ...[
            _Hinweis(_hinweis!),
            const SizedBox(height: 16),
          ],
          const _Punkte({
            'Zweck': 'Fernwartung und technischer Support. Der Bildschirm wird '
                'nur während einer aktiven Sitzung übertragen.',
            'Übertragung': 'Verschlüsselt über eigene Server von NetFusion '
                'Systems. Der Bildschirm wird nicht als Video aufgezeichnet. '
                'Der Techniker kann einzelne Bildschirmfotos speichern.',
            'Protokoll': 'Datum, Dauer, Gerätename, IP-Adresse und Ihre '
                'Zustimmung werden zu Nachweiszwecken gespeichert.',
            'Verantwortung': 'NetFusion Systems, Arnsberg, ist '
                'Auftragsverarbeiter. Verantwortlich für Ihre Daten bleiben Sie.',
            'Ihre Rechte': 'Auskunft, Berichtigung, Löschung und Widerruf '
                'jederzeit über net-fusion.eu.',
          }),
          const SizedBox(height: 8),
          const _Link(
              'Datenschutzerklärung', 'https://net-fusion.eu/datenschutz'),
          const _Link('Auftragsverarbeitungsvertrag (AVV)',
              'https://net-fusion.eu/avv'),
          const SizedBox(height: 8),
          _haken('Ich habe die Datenschutzerklärung und den '
              'Auftragsverarbeitungsvertrag gelesen und stimme ihnen zu.'),
          const SizedBox(height: 16),
          _knopf('Zustimmen und weiter',
              _ok ? () => _gehe(_Schritt.zugriff) : null),
          const SizedBox(height: 20),
          const _Link('Basiert auf RustDesk (AGPL-3.0), Quellcode ansehen',
              'https://github.com/VharianJenkins/netfusion-remote-client',
              klein: true),
        ],
      );

  Widget _zugriff() => _seite(
        'Zugriff erlauben',
        'Während der Sitzung kann Ihr Techniker:',
        [
          const _Punkte({
            'Bildschirm sehen':
                'Alles, was dieses Gerät anzeigt, auch Nachrichten.',
            'Gerät bedienen':
                'Nur wenn Sie die Fernsteuerung danach zusätzlich einschalten.',
            'Dateien übertragen':
                'Nur im Ordner dieser App, zum Beispiel für Anleitungen. Dort '
                    'kann er Dateien auch lesen, umbenennen und löschen.',
            'Text in die Zwischenablage legen':
                'Er steht dann auf diesem Gerät zum Einfügen bereit. Was Sie '
                    'selbst kopieren, sendet die App ihm nicht.',
            'Ihnen schreiben': 'Nachrichten im Bereich „Chat“ dieser App.',
          }),
          const SizedBox(height: 12),
          const Text(
              'Jede Verbindung nehmen Sie selbst an. Sie können die Freigabe '
              'jederzeit beenden. Sie endet auch, wenn Sie das Gerät sperren '
              'oder die App schließen. Schließen Sie vorher Apps mit Passwörtern '
              'oder Bankdaten.',
              style: TextStyle(fontSize: 15, height: 1.45)),
          const SizedBox(height: 12),
          _haken('Ja, ich erlaube NetFusion Systems diesen Zugriff für die '
              'Dauer der Sitzung.'),
          if (_fehler != null) _Fehler(_fehler!),
          const SizedBox(height: 16),
          _knopf(_laeuft ? 'Wird gestartet …' : 'Bildschirm freigeben',
              _ok && !_laeuft ? _freigeben : null),
          const SizedBox(height: 8),
          TextButton(
              onPressed: _laeuft ? null : () => _gehe(_Schritt.datenschutz),
              child: const Text('Zurück')),
        ],
      );
}

/// Laufende Freigabe: Nummer, Anfragen annehmen, Fernsteuerung, Beenden.
class _Freigabe extends StatefulWidget {
  const _Freigabe();

  @override
  State<_Freigabe> createState() => _FreigabeState();
}

class _FreigabeState extends State<_Freigabe> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = periodic_immediate(const Duration(seconds: 3), () async {
      await gFFI.serverModel.fetchID();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// Einschalten kann nur der Kunde selbst, in den Einstellungen von Android.
  Future<void> _fernsteuerung() async {
    final weiter = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Fernsteuerung einschalten'),
        scrollable: true,
        content: const Text('1. Tippen Sie auf „Einstellungen öffnen“.\n'
            '2. Wählen Sie „NetFusion Remote“, oft unter „Installierte Apps“.\n'
            '3. Schalten Sie die Bedienungshilfe ein und kehren Sie zurück.\n\n'
            'Ist der Schalter grau, öffnen Sie in den Android-Einstellungen '
            'die App-Info von NetFusion Remote, tippen oben rechts auf die '
            'drei Punkte und dann auf „Eingeschränkte Einstellungen zulassen“.\n\n'
            'Lässt Android das während eines Telefonats nicht zu, legen Sie auf, '
            'geben den Bildschirm falls nötig neu frei, schalten die '
            'Bedienungshilfe ein und rufen Ihren Techniker wieder an.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Abbrechen')),
          TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Einstellungen öffnen')),
        ],
      ),
    );
    if (weiter == true) {
      AndroidPermissionManager.startAction(kActionAccessibilitySettings);
    }
  }

  @override
  Widget build(BuildContext context) {
    final modell = Provider.of<ServerModel>(context);
    final bereit = modell.mediaOk && modell.connectStatus > 0;
    final id = modell.serverId.value.text.replaceAll(' ', '');
    final offen = modell.clients.where((c) => c.authorized && !c.disconnected);
    final verbunden = offen.isNotEmpty;
    final status = nfFreigabeStatus(
        aufnahme: modell.mediaOk,
        verbunden: verbunden,
        nurDateien: verbunden && offen.every((c) => c.isFileTransfer),
        server: modell.connectStatus > 0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
            nfFreigabeTitel(
                aufnahme: modell.mediaOk,
                verbunden: verbunden,
                server: modell.connectStatus > 0),
            style: const TextStyle(
                fontSize: 24, fontWeight: FontWeight.w600, height: 1.25)),
        const SizedBox(height: 8),
        const Text(
            'Nennen Sie Ihrem Techniker diese Sitzungsnummer am Telefon.',
            style: TextStyle(fontSize: 16, height: 1.45)),
        const SizedBox(height: 20),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(children: [
              const Text('Ihre Sitzungsnummer', style: TextStyle(fontSize: 14)),
              const SizedBox(height: 6),
              FittedBox(
                child: Text(id.isEmpty ? '…' : formatID(id),
                    style: const TextStyle(
                        fontSize: 38, fontWeight: FontWeight.w700)),
              ),
              TextButton.icon(
                onPressed: id.isEmpty
                    ? null
                    : () {
                        Clipboard.setData(ClipboardData(text: id));
                        showToast('Nummer kopiert');
                      },
                icon: const Icon(Icons.copy_outlined, size: 18),
                label: const Text('Nummer kopieren'),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 14),
        Row(children: [
          bereit
              ? const Icon(Icons.check_circle, color: Color(0xFF16A34A))
              : const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.5)),
          const SizedBox(width: 12),
          Expanded(child: Text(status, style: const TextStyle(fontSize: 15))),
        ]),
        const SizedBox(height: 6),
        // Anfragen und laufende Verbindungen mit Annehmen, Ablehnen, Trennen
        const ConnectionManager(),
        const SizedBox(height: 6),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Fernsteuerung erlauben'),
          subtitle: Text(modell.inputOk
              ? 'Eingeschaltet. In dieser App kann der Techniker nichts '
                  'antippen. Er kann erst helfen, wenn Sie eine andere App öffnen.'
              : 'Dafür die Bedienungshilfe „NetFusion Remote“ '
                  'einschalten. Sonst sieht der Techniker nur zu.'),
          value: modell.inputOk,
          onChanged: (_) =>
              modell.inputOk ? modell.toggleInput() : _fernsteuerung(),
        ),
        const SizedBox(height: 14),
        FilledButton(
          onPressed: modell.stopService,
          style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFB91C1C),
              foregroundColor: Colors.white,
              minimumSize: const Size.fromHeight(52)),
          child: const Text('Sitzung beenden', style: TextStyle(fontSize: 16)),
        ),
        const SizedBox(height: 8),
        const Text('Auch wenn Sie das Gerät sperren, endet die Sitzung sofort.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, height: 1.35)),
      ],
    );
  }
}

class _Punkte extends StatelessWidget {
  const _Punkte(this.punkte);

  final Map<String, String> punkte;

  @override
  Widget build(BuildContext context) => Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final p in punkte.entries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text.rich(
                      TextSpan(children: [
                        TextSpan(
                            text: '${p.key}: ',
                            style:
                                const TextStyle(fontWeight: FontWeight.w600)),
                        TextSpan(text: p.value),
                      ]),
                      style: const TextStyle(fontSize: 15, height: 1.45)),
                ),
            ],
          ),
        ),
      );
}

class _Link extends StatelessWidget {
  const _Link(this.text, this.url, {this.klein = false});

  final String text;
  final String url;
  final bool klein;

  @override
  Widget build(BuildContext context) => Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton(
          onPressed: () =>
              launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
          style: TextButton.styleFrom(
              padding: EdgeInsets.zero,
              alignment: AlignmentDirectional.centerStart),
          child: Text(text,
              style: TextStyle(
                  fontSize: klein ? 13 : 15,
                  decoration: TextDecoration.underline)),
        ),
      );
}

class _Hinweis extends StatelessWidget {
  const _Hinweis(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
        liveRegion: true,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.info_outline, size: 22),
          const SizedBox(width: 10),
          Expanded(
              child: Text(text,
                  style: const TextStyle(fontSize: 15, height: 1.4))),
        ]),
      );
}

class _Fehler extends StatelessWidget {
  const _Fehler(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Text(text,
            style: TextStyle(
                fontSize: 15, color: Theme.of(context).colorScheme.error)),
      );
}

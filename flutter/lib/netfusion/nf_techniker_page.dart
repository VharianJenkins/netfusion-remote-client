// NetFusion Remote – Techniker-App: Geräte der Kunden, Verbinden, Sitzungsprotokoll.
// Gerätenamen kommen von fremden Rechnern und werden nur als Text angezeigt.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/mobile/pages/file_manager_page.dart';
import 'package:flutter_hbb/mobile/pages/home_page.dart';
import 'package:flutter_hbb/mobile/pages/remote_page.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:qr_code_scanner/qr_code_scanner.dart';

import 'nf_api.dart';
import 'nf_ausweis.dart';

class NfTechnikerPage extends StatefulWidget implements PageShape {
  NfTechnikerPage({Key? key}) : super(key: key);

  @override
  final title = 'Geräte';

  @override
  final icon = const Icon(Icons.devices);

  @override
  final List<Widget> appBarActions = [];

  @override
  State<NfTechnikerPage> createState() => _NfTechnikerPageState();
}

/// Bleibt beim Wechsel zwischen den Bereichen der App erhalten, nie auf der Platte.
class _Sitzung {
  static bool offen = false;
  static String? token;
  static Map<String, String> schluessel = {};
  static List<Map<String, dynamic>> geraete = [];
  static DateTime? verlassen;

  static void sperren() {
    offen = false;
    token = null;
    schluessel = {};
    geraete = [];
  }
}

class _NfTechnikerPageState extends State<NfTechnikerPage>
    with WidgetsBindingObserver {
  static const _sperrzeit = Duration(minutes: 2);

  bool _laeuft = false;
  bool _inSitzung = false;
  String? _fehler;
  final _suche = TextEditingController();
  final _token = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _suche.addListener(() => setState(() {}));
    if (!_Sitzung.offen) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _entsperren());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _suche.dispose();
    _token.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _Sitzung.verlassen = DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      final seit = _Sitzung.verlassen;
      _Sitzung.verlassen = null;
      if (seit != null &&
          !_inSitzung &&
          !_laeuft &&
          DateTime.now().difference(seit) > _sperrzeit) {
        setState(_Sitzung.sperren);
      }
    }
  }

  /// Führt eine Aktion aus, zeigt Fehler an und verhindert Doppelklicks.
  Future<void> _tu(Future<void> Function() aktion) async {
    if (_laeuft) return;
    setState(() {
      _laeuft = true;
      _fehler = null;
    });
    try {
      await aktion();
    } catch (e) {
      if (e is NfFehler && e.abgemeldet) _Sitzung.token = null;
      _fehler = e is NfFehler ? e.text : 'Das hat nicht geklappt.';
    } finally {
      _laeuft = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _entsperren() => _tu(() async {
        if (!await NfTresor.entsperren()) {
          throw NfFehler('Das Handy wurde nicht entsperrt. Die App braucht eine '
              'Bildschirmsperre mit PIN, Muster oder Passwort.');
        }
        final t = await NfTresor.lesen();
        _Sitzung.token = t['token'] as String?;
        _Sitzung.schluessel =
            Map<String, String>.from(t['geraete'] as Map? ?? {});
        _Sitzung.offen = true;
        if (_Sitzung.token != null) await _laden();
      });

  Future<void> _laden() async {
    final liste = await NfApi.ruf('GET', '/v1/admin/devices',
        token: _Sitzung.token) as List;
    _Sitzung.geraete = liste.cast<Map<String, dynamic>>();
    final gueltig = nfOhneEntzogene(_Sitzung.schluessel, _Sitzung.geraete);
    if (gueltig.length != _Sitzung.schluessel.length) {
      _Sitzung.schluessel = gueltig;
      await _speichern();
    }
  }

  Future<void> _speichern() => NfTresor.schreiben(
      {'token': _Sitzung.token, 'geraete': _Sitzung.schluessel});

  Future<void> _anmelden(String token) => _tu(() async {
        token = token.trim().replaceFirst('NF_ADMIN_TOKEN=', '').trim();
        if (token.isEmpty || RegExp(r'[^\x21-\x7e]').hasMatch(token)) {
          throw NfFehler('Bitte den vollständigen Techniker-Token eingeben.');
        }
        _Sitzung.token = token;
        await _laden();
        await _speichern();
        _token.clear();
      });

  Future<void> _scannen() async {
    final codes = await Navigator.push<List<NfHandyCode>>(
        context, MaterialPageRoute(builder: (_) => const _NfScanPage()));
    if (codes == null || codes.isEmpty) return;
    await _tu(() async {
      _Sitzung.token = codes.first.token;
      await _laden();
      // Die Konsole ist maßgeblich: entzogene Geräte fallen hier ebenfalls weg.
      _Sitzung.schluessel = {for (final c in codes) ...c.geraete};
      await _speichern();
      showToast('${_Sitzung.schluessel.length} Geräte übernommen');
    });
  }

  Future<void> _abmelden() async {
    final ja = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Auf diesem Handy abmelden?'),
        content: const Text('Token und Geräte-Schlüssel werden vom Handy '
            'gelöscht. Auf dem PC bleibt alles erhalten.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Abbrechen')),
          TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Abmelden')),
        ],
      ),
    );
    if (ja != true) return;
    await _tu(() async {
      await NfTresor.loeschen();
      _Sitzung.sperren();
      _Sitzung.offen = true;
    });
  }

  Future<void> _verbinden(String id, String name, {bool dateien = false}) async {
    final schluessel = _Sitzung.schluessel[id];
    // Ohne Schlüssel bestätigt der Kunde die Verbindung an seinem Bildschirm.
    final methode = schluessel == null ? 'request-approval' : '';
    if (_inSitzung) return; // zweites Tippen, während der Ausweis geholt wird
    _inSitzung = true;
    // Ohne Ausweis sieht der Kunde „Nicht bestätigt“. Daran scheitert keine Fernwartung.
    String? ausweis;
    try {
      final r = await NfApi.ruf('POST', '/v1/admin/badges',
          token: _Sitzung.token,
          body: {'device_id': id},
          frist: const Duration(seconds: 4));
      ausweis = r['token'];
    } catch (_) {}
    if (!mounted) return;
    nfAusweisMerken(id, ausweis);
    if (!nfAusweisGueltig(ausweis)) {
      showToast('Der Kunde sieht „Nicht bestätigt“ statt Ihres Profils',
          timeout: const Duration(seconds: 6));
    }
    final beginn = DateTime.now();
    stateGlobal.isInMainPage = false;
    try {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => dateien
              ? FileManagerPage(
                  id: id, password: schluessel, loginMethod: methode)
              : RemotePage(id: id, password: schluessel, loginMethod: methode),
        ),
      );
    } finally {
      nfAusweisMerken(id, null); // nach der Sitzung nicht liegen lassen
      _inSitzung = false;
      stateGlobal.isInMainPage = true;
    }
    if (mounted) await _protokollieren(id, name, beginn);
  }

  Future<void> _protokollieren(String id, String name, DateTime beginn) async {
    final minuten = (DateTime.now().difference(beginn).inSeconds / 60)
        .round()
        .clamp(1, 24 * 60);
    final notiz = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (c) => AlertDialog(
        title: const Text('Sitzung protokollieren?'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('$name, $minuten min'),
          const SizedBox(height: 12),
          TextField(
            controller: notiz,
            maxLength: 2000,
            minLines: 2,
            maxLines: 5,
            decoration: const InputDecoration(
                labelText: 'Was wurde gemacht?', counterText: ''),
          ),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Nicht speichern')),
          TextButton(
              onPressed: () => Navigator.pop(c, notiz.text.trim()),
              child: const Text('Speichern')),
        ],
      ),
    );
    if (text == null) return;
    await _tu(() async {
      await NfApi.ruf('POST', '/v1/admin/sessions',
          token: _Sitzung.token,
          body: {
            'device_id': id,
            'started_at': beginn.toUtc().toIso8601String(),
            'duration_min': minuten,
            'note': text,
            'technician': 'Handy',
          });
      showToast('Sitzung protokolliert');
      await _laden();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_Sitzung.offen) return _gesperrt();
    if (_Sitzung.token == null) return _anmeldung();
    return _liste();
  }

  Widget _mitte(List<Widget> inhalt) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: inhalt),
          ),
        ),
      );

  Widget _titel(String text) => Text(text,
      style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600));

  Widget _fehlerText() => _fehler == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(_fehler!,
              style: TextStyle(color: Theme.of(context).colorScheme.error)),
        );

  Widget _gesperrt() => _mitte([
        _titel('Gesperrt'),
        const SizedBox(height: 8),
        const Text('Entsperren Sie die App mit der Bildschirmsperre Ihres '
            'Handys.'),
        _fehlerText(),
        const SizedBox(height: 20),
        FilledButton(
            onPressed: _laeuft ? null : _entsperren,
            child: const Text('Entsperren')),
      ]);

  Widget _anmeldung() => _mitte([
        _titel('Mit der Konsole verbinden'),
        const SizedBox(height: 8),
        const Text('Öffnen Sie am PC in der Techniker-Konsole den Bereich '
            '„Handy“ und scannen Sie den Code. Damit kommen auch die '
            'Schlüssel Ihrer gekoppelten Geräte auf das Handy.'),
        _fehlerText(),
        const SizedBox(height: 20),
        FilledButton.icon(
            onPressed: _laeuft ? null : _scannen,
            icon: const Icon(Icons.qr_code_scanner),
            label: const Text('Code scannen')),
        const SizedBox(height: 28),
        const Text('Oder nur den Token eingeben, dann ohne '
            'Geräte-Schlüssel:'),
        const SizedBox(height: 8),
        TextField(
          controller: _token,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(labelText: 'Techniker-Token'),
          onSubmitted: _anmelden,
        ),
        const SizedBox(height: 12),
        OutlinedButton(
            onPressed: _laeuft ? null : () => _anmelden(_token.text),
            child: const Text('Anmelden')),
      ]);

  static String _text(Map<String, dynamic> g, String feld) =>
      (g[feld] as String? ?? '').trim();

  static String _name(Map<String, dynamic> g) {
    if (_text(g, 'label').isNotEmpty) return _text(g, 'label');
    if (_text(g, 'hostname').isNotEmpty) return _text(g, 'hostname');
    return formatID(g['device_id']);
  }

  (Color, String) _zugriff(Map<String, dynamic> g) {
    if (g['revoked'] == 1) return (const Color(0xFFDC2626), 'Entzogen');
    if (g['paired'] == 1) {
      return _Sitzung.schluessel.containsKey(g['device_id'])
          ? (const Color(0xFF16A34A), 'Dauerhaft')
          : (const Color(0xFFD97706), 'Schlüssel fehlt, Code neu scannen');
    }
    return (const Color(0xFF64748B), 'Einmalig');
  }

  Widget _liste() {
    final q = _suche.text.trim().toLowerCase();
    final nummer = q.replaceAll(' ', '');
    final treffer = _Sitzung.geraete
        .where((g) =>
            q.isEmpty ||
            ['label', 'hostname', 'customer_name', 'customer_city']
                .any((f) => _text(g, f).toLowerCase().contains(q)) ||
            (g['device_id'] as String).toLowerCase().contains(nummer))
        .toList();
    // Einmalige Sitzung: Nummer eintippen und direkt verbinden.
    final direkt = RegExp(r'^[0-9]{6,12}$').hasMatch(nummer) &&
        !_Sitzung.geraete.any((g) => g['device_id'] == nummer);
    return Column(children: [
      if (_laeuft) const LinearProgressIndicator(),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 4, 4),
        child: Row(children: [
          Expanded(
            child: TextField(
              controller: _suche,
              autocorrect: false,
              decoration: InputDecoration(
                hintText: 'Suchen oder Sitzungsnummer',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: q.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Leeren',
                        icon: const Icon(Icons.close),
                        onPressed: _suche.clear),
              ),
            ),
          ),
          PopupMenuButton<VoidCallback>(
            tooltip: 'Mehr',
            onSelected: (f) => f(),
            itemBuilder: (_) => [
              PopupMenuItem(
                  value: _scannen, child: const Text('Code neu scannen')),
              PopupMenuItem(value: _abmelden, child: const Text('Abmelden')),
            ],
          ),
        ]),
      ),
      Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _fehlerText()),
      if (direkt)
        ListTile(
          leading: const Icon(Icons.connected_tv),
          title: Text('Mit ${formatID(nummer)} verbinden'),
          subtitle: const Text('Einmalige Sitzung, der Kunde nimmt an'),
          onTap: () => _verbinden(nummer, formatID(nummer)),
        ),
      Expanded(
        child: RefreshIndicator(
          onRefresh: () => _tu(_laden),
          child: treffer.isEmpty && !direkt
              ? ListView(children: [
                  Padding(
                    padding: const EdgeInsets.all(40),
                    child: Text(
                        q.isEmpty
                            ? 'Noch keine Geräte. Für eine einmalige Sitzung '
                                'oben die Sitzungsnummer eingeben.'
                            : 'Kein Gerät passt zur Suche.',
                        textAlign: TextAlign.center),
                  )
                ])
              : ListView.separated(
                  itemCount: treffer.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) => _zeile(treffer[i])),
        ),
      ),
    ]);
  }

  Widget _zeile(Map<String, dynamic> g) {
    final (farbe, zugriff) = _zugriff(g);
    final kunde = [_text(g, 'customer_name'), _text(g, 'customer_city')]
        .where((s) => s.isNotEmpty)
        .join(', ');
    final id = g['device_id'] as String;
    final gesperrt = g['revoked'] == 1;
    return ListTile(
      title: Text(_name(g), maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(kunde.isEmpty ? 'Nicht zugeordnet' : kunde,
            maxLines: 1, overflow: TextOverflow.ellipsis),
        Row(children: [
          Icon(Icons.circle, size: 10, color: farbe),
          const SizedBox(width: 6),
          Expanded(
              child: Text('$zugriff · ${formatID(id)}',
                  maxLines: 1, overflow: TextOverflow.ellipsis)),
        ]),
      ]),
      isThreeLine: true,
      enabled: !gesperrt,
      trailing: gesperrt
          ? null
          : IconButton(
              tooltip: 'Dateien übertragen',
              icon: const Icon(Icons.folder_outlined),
              onPressed: () => _verbinden(id, _name(g), dateien: true)),
      onTap: () => _verbinden(id, _name(g)),
    );
  }
}

/// Liest die QR-Codes der Konsole. Bei vielen Geräten sind es mehrere Codes.
class _NfScanPage extends StatefulWidget {
  const _NfScanPage();

  @override
  State<_NfScanPage> createState() => _NfScanPageState();
}

class _NfScanPageState extends State<_NfScanPage> {
  final _key = GlobalKey(debugLabel: 'NfQr');
  final _codes = <int, NfHandyCode>{};
  StreamSubscription? _abo;
  bool _fertig = false;
  String _hinweis = 'Code aus der Techniker-Konsole scannen';

  @override
  void dispose() {
    _abo?.cancel();
    super.dispose();
  }

  void _gelesen(Barcode b) {
    if (_fertig || b.code == null) return;
    final code = NfHandyCode.lesen(b.code!);
    if (code == null) {
      setState(() => _hinweis = 'Das ist kein Code der Techniker-Konsole.');
      return;
    }
    // Teile verschiedener Durchgänge nicht mischen.
    if (_codes.isNotEmpty &&
        (_codes.values.first.anzahl != code.anzahl ||
            _codes.values.first.token != code.token)) {
      _codes.clear();
    }
    _codes[code.nummer] = code;
    if (_codes.length == code.anzahl) {
      _fertig = true;
      Navigator.pop(context, _codes.values.toList());
    } else {
      setState(() => _hinweis = '${_codes.length} von ${code.anzahl} gelesen. '
          'Bitte den nächsten Code zeigen.');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Code scannen')),
        body: Column(children: [
          Expanded(
            child: QRView(
              key: _key,
              formatsAllowed: const [BarcodeFormat.qrcode],
              overlay: QrScannerOverlayShape(
                  borderColor: const Color(0xFF22D3EE),
                  borderRadius: 12,
                  borderLength: 32,
                  borderWidth: 8,
                  cutOutSize: 300),
              onQRViewCreated: (c) =>
                  _abo = c.scannedDataStream.listen(_gelesen),
              onPermissionSet: (_, erlaubt) {
                if (!erlaubt) {
                  setState(() => _hinweis =
                      'Bitte den Zugriff auf die Kamera erlauben.');
                }
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Text(_hinweis,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 16)),
          ),
        ]),
      );
}

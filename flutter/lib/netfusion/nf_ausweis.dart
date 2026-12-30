// NetFusion Remote: Wer verbindet sich? Foto, Logo und Firmendaten im Fenster des Kunden.
//
// Der Client des Technikers schickt beim Anmelden einen Ausweis mit (LoginRequest.avatar), den die
// Konsole für genau dieses Gerät geholt hat. Nur der eigene Server macht daraus ein Profil. Bilder
// oder Adressen, die die Gegenseite selbst mitschickt, zeigt das Fenster nie an: Sonst könnte sich
// jeder mit diesem öffentlichen Client als NetFusion Systems ausgeben.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' show translate;
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:http/http.dart' as http;

import 'nf_api.dart';

const kNfAusweisOption = 'nf-ausweis';
const kNfAusweisPraefix = 'nf-ausweis:';

final _ausweisForm = RegExp(r'^[0-9A-Za-z_-]{43}$');

bool nfAusweisGueltig(String? token) =>
    token != null && _ausweisForm.hasMatch(token);

/// Der Sitzungsprozess liest den Ausweis beim Anmelden aus den Einstellungen des Geräts. Ohne
/// gültigen Ausweis wird der der letzten Verbindung gelöscht.
void nfAusweisMerken(String id, String? token) => bind.mainSetPeerOptionSync(
    id: id,
    key: kNfAusweisOption,
    value: nfAusweisGueltig(token) ? token! : '');

class NfProfil {
  NfProfil(Map<String, dynamic> d)
      : name = _text(d['name']),
        rolle = _text(d['role']),
        firma = _text(d['company']),
        adresse = [_text(d['street']), _text(d['city'])]
            .where((t) => t.isNotEmpty)
            .join(', '),
        telefon = _text(d['phone']),
        email = _text(d['email']),
        webseite = _text(d['website']),
        foto = _bild(d['photo']),
        logo = _bild(d['logo']),
        logoHell = d['logo_light'] == true;

  final String name, rolle, firma, adresse, telefon, email, webseite;
  final Uint8List? foto, logo;

  /// Logo mit dunkler Schrift, braucht hellen Grund
  final bool logoHell;

  static String _text(dynamic w) => w is String ? w.trim() : '';

  static Uint8List? _bild(dynamic w) {
    if (w is! String || !w.startsWith('data:image/')) return null;
    try {
      return base64Decode(w.substring(w.indexOf(',') + 1));
    } catch (_) {
      return null;
    }
  }
}

final _profile = <(String, int), Future<NfProfil?>>{};

/// Profil zum mitgeschickten Ausweis, null ohne gültigen Ausweis. Kopf und Firmenkarte fragen
/// gemeinsam nur einmal; ein Netzfehler wird nicht behalten. Jede neue Verbindung wird neu geprüft,
/// sonst bliebe ein entzogener oder abgelaufener Ausweis auf diesem Gerät gültig.
Future<NfProfil?> nfProfil(String avatar, Future<String> Function() eigeneId,
    {int verbindung = 0,
    http.Client Function() client = http.Client.new,
    Duration pause = const Duration(seconds: 2)}) {
  if (!avatar.startsWith(kNfAusweisPraefix)) return Future.value(null);
  final token = avatar.substring(kNfAusweisPraefix.length);
  if (!nfAusweisGueltig(token)) return Future.value(null);
  final schluessel = (token, verbindung);
  _profile.removeWhere((k, _) => k.$1 == token && k != schluessel);
  return _profile[schluessel] ??= () async {
    for (var versuch = 0; versuch < 3; versuch++) {
      if (versuch > 0) await Future.delayed(pause);
      final c = client();
      try {
        final antwort = await c
            .post(Uri.parse('${NfApi.basis}/v1/badges/open'),
                headers: {'Content-Type': 'application/json'},
                body:
                    jsonEncode({'token': token, 'device_id': await eigeneId()}))
            .timeout(const Duration(seconds: 5));
        if (antwort.statusCode == 200) {
          final profil = NfProfil(jsonDecode(utf8.decode(antwort.bodyBytes)));
          return profil.name.isEmpty ? null : profil;
        }
        // Abgelehnt: Wiederholen ändert nichts. Die Bremse (429) sagt nichts über den Ausweis.
        if (const {404, 422}.contains(antwort.statusCode)) return null;
      } catch (e) {
        debugPrint('Technikerprofil nicht geladen: ${e.runtimeType}');
      } finally {
        c.close();
      }
    }
    _profile.remove(schluessel);
    return null;
  }();
}

/// Baut `builder` neu, sobald das Profil da ist. Bis dahin und ohne Ausweis ist es null;
/// `prueft` unterscheidet beides.
class NfMitProfil extends StatefulWidget {
  const NfMitProfil(
      {super.key,
      required this.avatar,
      required this.verbindung,
      required this.eigeneId,
      required this.builder});

  final String avatar;

  /// Nummer der Verbindung auf diesem Gerät
  final int verbindung;
  final Future<String> Function() eigeneId;
  final Widget Function(BuildContext, NfProfil?, bool prueft) builder;

  @override
  State<NfMitProfil> createState() => _NfMitProfilState();
}

class _NfMitProfilState extends State<NfMitProfil> {
  late Future<NfProfil?> _laden = _hole();

  Future<NfProfil?> _hole() =>
      nfProfil(widget.avatar, widget.eigeneId, verbindung: widget.verbindung);

  @override
  void didUpdateWidget(NfMitProfil alt) {
    super.didUpdateWidget(alt);
    if (alt.avatar != widget.avatar || alt.verbindung != widget.verbindung) {
      _laden = _hole();
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<NfProfil?>(
      future: _laden, builder: (c, s) => widget.builder(
          c, s.data, s.connectionState != ConnectionState.done));
}

// Farben und Maße wie in der Vorschau der Techniker-Konsole (console/ui/app.css)
const nfDunkel = Color(0xFF0E1729);
const _nfFlaeche = Color(0xFF1E2A44);
const nfAkzent = Color(0xFF67E8F9);
const _nfLeise = Color(0xFFCBD5E1);

/// Foto des Technikers, ohne Profil der Anfangsbuchstabe.
class NfFoto extends StatelessWidget {
  const NfFoto(
      {super.key, required this.profil, required this.name, this.groesse = 84});

  final NfProfil? profil;
  final String name;
  final double groesse;

  @override
  Widget build(BuildContext context) {
    final anfang = Container(
      width: groesse,
      height: groesse,
      color: _nfFlaeche,
      alignment: Alignment.center,
      child: Text(
          name.isEmpty ? '?' : String.fromCharCode(name.runes.first),
          style: TextStyle(
              color: Colors.white,
              fontSize: groesse * 0.48,
              fontWeight: FontWeight.w600)),
    );
    final foto = profil?.foto;
    return ClipRRect(
      borderRadius: BorderRadius.circular(groesse / 7),
      child: foto == null
          ? anfang
          : Image.memory(foto,
              width: groesse,
              height: groesse,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              semanticLabel: name,
              errorBuilder: (_, __, ___) => anfang),
    );
  }
}

/// Unter dem Kopf: die Firma, oder die Warnung, dass niemand die Gegenseite bestätigt hat.
class NfHerkunft extends StatelessWidget {
  const NfHerkunft({super.key, required this.profil, required this.prueft});

  final NfProfil? profil;
  final bool prueft;

  @override
  Widget build(BuildContext context) {
    final p = profil;
    if (p != null) return NfFirma(profil: p);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(horizontal: 5),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
          color: prueft ? const Color(0xFFEEF2F7) : const Color(0xFFFEF3C7),
          borderRadius: BorderRadius.circular(10)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(translate(prueft ? 'nf_checking' : 'nf_unverified'),
              style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF0B1220))),
          if (!prueft)
            Text(translate('nf_unverified_tip'),
                style: const TextStyle(
                    fontSize: 12, height: 1.4, color: Color(0xFF451A03))),
        ],
      ),
    );
  }
}

/// Logo und Firmendaten, unter dem Kopf des Verbindungsfensters.
class NfFirma extends StatelessWidget {
  const NfFirma({super.key, required this.profil});

  final NfProfil profil;

  @override
  Widget build(BuildContext context) {
    final p = profil;
    final hell = p.logoHell;
    final text = TextStyle(
        fontSize: 12,
        height: 1.4,
        color: hell ? const Color(0xFF334155) : _nfLeise);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(horizontal: 5),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
          color: hell ? const Color(0xFFEEF2F7) : nfDunkel,
          borderRadius: BorderRadius.circular(10)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (p.logo != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Image.memory(p.logo!,
                  height: 44,
                  fit: BoxFit.contain,
                  alignment: Alignment.centerLeft,
                  gaplessPlayback: true,
                  semanticLabel: p.firma,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink()),
            ),
          Text(p.firma,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: hell ? const Color(0xFF0B1220) : Colors.white)),
          for (final zeile in [
            p.adresse,
            p.telefon,
            p.email,
            p.webseite
          ])
            if (zeile.isNotEmpty)
              Text(zeile,
                  maxLines: 2, overflow: TextOverflow.ellipsis, style: text),
        ],
      ),
    );
  }
}

// NetFusion Remote: Zugriff auf die NetFusion-Remote-API und den Tresor des Handys.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:http/http.dart' as http;

/// Versionen der Zustimmungstexte. Bei Textänderungen hochzählen.
const kNfDatenschutzVersion = '2026-12b';
const kNfZugriffVersion = '2026-12b-mobil';

class NfFehler implements Exception {
  NfFehler(this.text, {this.abgemeldet = false});

  final String text;

  /// Der Server hat den Techniker-Token abgelehnt.
  final bool abgemeldet;

  @override
  String toString() => text;
}

class NfApi {
  static const basis = String.fromEnvironment('NF_API_URL',
      defaultValue: 'https://api.remote.net-fusion.eu');

  static Future<dynamic> ruf(String methode, String pfad,
      {String? token,
      Object? body,
      Duration frist = const Duration(seconds: 15)}) async {
    final client = http.Client();
    try {
      final anfrage = http.Request(methode, Uri.parse('$basis$pfad'));
      if (token != null) anfrage.headers['Authorization'] = 'Bearer $token';
      if (body != null) {
        anfrage.headers['Content-Type'] = 'application/json';
        anfrage.body = jsonEncode(body);
      }
      final http.Response antwort;
      try {
        antwort = await client
            .send(anfrage)
            .then(http.Response.fromStream)
            .timeout(frist);
      } catch (_) {
        throw NfFehler(
            'NetFusion-Server nicht erreichbar. Bitte Internetverbindung prüfen.');
      }
      dynamic daten;
      try {
        daten = jsonDecode(utf8.decode(antwort.bodyBytes));
      } catch (_) {
        daten = null;
      }
      if (antwort.statusCode == 200) return daten;
      if (antwort.statusCode == 401) {
        throw NfFehler('Der Techniker-Token wurde vom Server nicht akzeptiert.',
            abgemeldet: true);
      }
      final detail =
          daten is Map && daten['detail'] is String ? daten['detail'] : null;
      throw NfFehler(
          detail ?? 'Der Server meldet Fehler ${antwort.statusCode}.');
    } finally {
      client.close();
    }
  }
}

/// Verschlüsselte Ablage für Token und Geräte-Schlüssel (Android Keystore).
/// Der Schlüssel dafür ist nur kurz nach der Bildschirmsperre benutzbar.
class NfTresor {
  /// Fragt PIN, Muster oder Fingerabdruck ab.
  static Future<bool> entsperren() async =>
      await gFFI.invokeMethodWithResult<bool>('nf_entsperren') ?? false;

  static Future<Map<String, dynamic>> lesen() async {
    final text = await _mitSperre(
        () => gFFI.invokeMethodWithResult<String>('nf_tresor_lesen'));
    if (text == null || text.isEmpty) return {};
    final daten = jsonDecode(text);
    return daten is Map<String, dynamic> ? daten : {};
  }

  static Future<void> schreiben(Map<String, dynamic> daten) => _mitSperre(() =>
      gFFI.invokeMethodWithResult<bool>(
          'nf_tresor_schreiben', jsonEncode(daten)));

  static Future<void> loeschen() =>
      gFFI.invokeMethodWithResult<bool>('nf_tresor_loeschen');

  static Future<T?> _mitSperre<T>(Future<T?> Function() aufruf) async {
    try {
      return await aufruf();
    } on PlatformException catch (e) {
      if (e.code != 'gesperrt') {
        throw NfFehler(e.message ?? 'Der Tresor ist nicht verfügbar.');
      }
    }
    if (!await entsperren()) throw NfFehler('Das Handy wurde nicht entsperrt.');
    return await aufruf();
  }
}

/// Geräte-Schlüssel ohne die Geräte, deren Zugriff am Server entzogen wurde. Geräte, die in
/// der Liste fehlen, bleiben: Ihr Schlüssel ließe sich sonst nicht wiederherstellen.
Map<String, String> nfOhneEntzogene(
    Map<String, String> schluessel, List<Map<String, dynamic>> geraete) {
  final entzogen = {
    for (final g in geraete)
      if (g['revoked'] == 1) g['device_id']
  };
  return {
    for (final e in schluessel.entries)
      if (!entzogen.contains(e.key)) e.key: e.value
  };
}

/// Inhalt eines QR-Codes aus der Techniker-Konsole (Bereich „Handy“).
class NfHandyCode {
  NfHandyCode(this.nummer, this.anzahl, this.token, this.geraete);

  final int nummer;
  final int anzahl;
  final String token;
  final Map<String, String> geraete;

  static const praefix = 'NFK1:';

  /// null, wenn es kein gültiger Code der Konsole ist.
  static NfHandyCode? lesen(String text) {
    if (!text.startsWith(praefix)) return null;
    try {
      final d = jsonDecode(text.substring(praefix.length));
      final geraete = <String, String>{};
      (d['g'] as Map).forEach((id, s) {
        if (RegExp(r'^[0-9A-Za-z]{6,32}$').hasMatch(id) &&
            s is String &&
            s.isNotEmpty) {
          geraete[id] = s;
        }
      });
      final code = NfHandyCode(d['n'], d['von'], d['t'], geraete);
      final gueltig = code.token.isNotEmpty &&
          code.nummer >= 1 &&
          code.nummer <= code.anzahl;
      return gueltig ? code : null;
    } catch (_) {
      return null;
    }
  }
}

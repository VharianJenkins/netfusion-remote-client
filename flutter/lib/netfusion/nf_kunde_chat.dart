// NetFusion Remote: Chatseite der Kunden-App.
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/chat_model.dart';
import 'package:flutter_hbb/models/server_model.dart';

const kNfChatLeer =
    'Hier können Sie Ihrem Techniker schreiben, sobald er verbunden ist.';

/// Verbundener Techniker, mit dem der Kunde schreibt. Nach einem Netzabbruch ist die alte
/// Verbindung noch bis zu 30 Sekunden da, deshalb zählt immer die neueste.
Client? nfChatPartner(List<Client> clients) {
  Client? neueste;
  for (final c in clients) {
    if (!c.authorized || c.disconnected || c.isFileTransfer) continue;
    if (neueste == null || c.id > neueste.id) neueste = c;
  }
  return neueste;
}

/// Verbindungen, die [neu] nach dem Annehmen ablöst: dieselbe Nummer, laufend oder noch offen.
/// Die Nummer meldet die Gegenseite selbst, ein zweiter Zuschauer soll nicht dazukommen.
/// Dateiübertragungen laufen neben der Bildschirmverbindung weiter.
List<Client> nfAbgeloest(List<Client> clients, Client neu) => neu.isFileTransfer
    ? []
    : clients
        .where((c) =>
            c.id != neu.id &&
            c.peerId == neu.peerId &&
            !c.disconnected &&
            !c.isFileTransfer)
        .toList();

/// Baut neu, sobald sich das Gespräch oder die Verbindung ändert, auch in der Titelzeile.
class NfChatStand extends StatelessWidget {
  const NfChatStand({super.key, required this.builder});

  final Widget Function() builder;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([gFFI.serverModel, gFFI.chatModel]),
        builder: (_, __) => builder(),
      );
}

/// Wählt das Gespräch mit dem Techniker von selbst aus. Ohne Auswahl bliebe die Seite leer,
/// wenn der Kunde unten auf „Chat“ tippt.
class NfKundeChat extends StatelessWidget {
  const NfKundeChat({super.key, required this.child});

  final Widget child;

  /// Nummer des offenen Gesprächs. Beim Verbinden merkt sich das ChatModel nur den Techniker und
  /// legt noch kein Gespräch an, das zählt nicht als offen.
  static int? _offen(ChatModel chat) =>
      chat.currentUser == null ? null : chat.currentKey.connId;

  @override
  Widget build(BuildContext context) {
    final chat = gFFI.chatModel;
    return NfChatStand(
      builder: () {
        final partner = nfChatPartner(gFFI.serverModel.clients);
        if (partner != null && partner.id != _offen(chat)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            // Bis hierhin kann sich die Auswahl geändert haben
            if (nfChatPartner(gFFI.serverModel.clients)?.id == partner.id &&
                partner.id != _offen(chat)) {
              chat.changeCurrentKey(MessageKey(partner.peerId, partner.id));
            }
          });
        }
        final leer =
            chat.messages[chat.currentKey]?.chatMessages.isEmpty ?? true;
        if (leer && partner == null) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(kNfChatLeer,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyLarge),
            ),
          );
        }
        return child;
      },
    );
  }
}

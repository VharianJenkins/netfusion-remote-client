// NetFusion Remote: Chatseite der Kunden-App.
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/chat_model.dart';
import 'package:flutter_hbb/models/server_model.dart';

const kNfChatLeer =
    'Hier können Sie Ihrem Techniker schreiben, sobald er verbunden ist.';

/// Verbundener Techniker, dessen Gespräch die Chatseite zeigen soll. null, wenn schon das
/// richtige Gespräch offen ist oder niemand verbunden ist.
Client? nfChatPartner(List<Client> clients, int? offen) {
  final verbunden = clients
      .where((c) => c.authorized && !c.disconnected && !c.isFileTransfer)
      .toList();
  if (verbunden.isEmpty || verbunden.any((c) => c.id == offen)) return null;
  return verbunden.first;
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
    return ListenableBuilder(
      listenable: Listenable.merge([gFFI.serverModel, chat]),
      builder: (context, _) {
        final clients = gFFI.serverModel.clients;
        final partner = nfChatPartner(clients, _offen(chat));
        if (partner != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            // Bis hierhin kann sich die Auswahl geändert haben
            if (nfChatPartner(clients, _offen(chat))?.id == partner.id) {
              chat.changeCurrentKey(MessageKey(partner.peerId, partner.id));
            }
          });
        }
        final leer =
            chat.messages[chat.currentKey]?.chatMessages.isEmpty ?? true;
        final niemand = !clients.any((c) => c.authorized && !c.disconnected);
        if (leer && niemand) {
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

import 'package:flutter/material.dart';

import '../../wallet/data/wallet_repository.dart' show friendlyError;
import '../data/chat_repository.dart';
import 'chat_screen.dart';

/// Opens the caller's "SaloneMarket Support" chat (created on first use).
/// Old support-request and feedback links land here.
class SupportChatScreen extends StatefulWidget {
  const SupportChatScreen({super.key});

  @override
  State<SupportChatScreen> createState() => _SupportChatScreenState();
}

class _SupportChatScreenState extends State<SupportChatScreen> {
  late Future<String> _id = ChatRepository().startSupportConversation();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String>(
      future: _id,
      builder: (context, snap) {
        if (snap.hasData) return ChatScreen(conversationId: snap.data!);
        return Scaffold(
          appBar: AppBar(title: const Text('SaloneMarket Support')),
          body: Center(
            child: snap.hasError
                ? Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(friendlyError(snap.error!),
                        textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      onPressed: () => setState(() =>
                          _id = ChatRepository().startSupportConversation()),
                      child: const Text('Try again'),
                    ),
                  ])
                : const CircularProgressIndicator(),
          ),
        );
      },
    );
  }
}

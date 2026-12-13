import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/user_avatar.dart';
import '../../auth/presentation/controllers/auth_notifier.dart';
import '../data/chat_models.dart';
import 'chat_inbox_notifier.dart';
import 'open_chat.dart';

/// The Chats tab: every conversation, newest first.
class ChatsScreen extends StatefulWidget {
  const ChatsScreen({super.key});

  @override
  State<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends State<ChatsScreen> {
  bool _onlyNeedsHelp = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final inbox = context.read<ChatInboxNotifier>();
      inbox.load(quiet: inbox.loadedOnce);
    });
  }

  @override
  Widget build(BuildContext context) {
    final inbox = context.watch<ChatInboxNotifier>();
    final auth = context.watch<AuthNotifier>();
    final isAdmin = auth.isAdmin;
    final me = auth.currentUserId;
    var items = inbox.conversations;
    if (isAdmin && _onlyNeedsHelp)
      items = items.where((c) => c.openCase || c.isSupport).toList();

    return Scaffold(
      backgroundColor: SaloneColors.background,
      appBar: AppBar(
        title: Text(isAdmin ? 'Help chats' : 'Chats'),
        backgroundColor: SaloneColors.surface,
        actions: [
          if (!isAdmin)
            IconButton(
              tooltip: 'Chat with SaloneMarket Support',
              icon: const Icon(Icons.support_agent_rounded),
              onPressed: () => openSupportChat(context),
            ),
        ],
        bottom: isAdmin
            ? PreferredSize(
                preferredSize: const Size.fromHeight(48),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: Row(children: [
                    ChoiceChip(
                      label: const Text('All'),
                      selected: !_onlyNeedsHelp,
                      onSelected: (_) => setState(() => _onlyNeedsHelp = false),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: const Text('Waiting for a decision'),
                      selected: _onlyNeedsHelp,
                      onSelected: (_) => setState(() => _onlyNeedsHelp = true),
                    ),
                  ]),
                ),
              )
            : null,
      ),
      body: RefreshIndicator(
        onRefresh: () => inbox.load(quiet: true),
        child: !inbox.loadedOnce && inbox.isLoading
            ? const Center(child: CircularProgressIndicator())
            : items.isEmpty
                ? _Empty(
                    isAdmin: isAdmin,
                    isVendor: auth.isVendor,
                    error: inbox.error)
                : ListView.separated(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    itemCount: items.length,
                    separatorBuilder: (_, __) =>
                        const Divider(height: 1, indent: 76),
                    itemBuilder: (_, i) =>
                        _ConversationTile(c: items[i], me: me),
                  ),
      ),
    );
  }
}

class _ConversationTile extends StatelessWidget {
  const _ConversationTile({required this.c, required this.me});

  final ChatConversation c;
  final String? me;

  String _time(DateTime t) {
    final now = DateTime.now();
    if (t.year == now.year && t.month == now.month && t.day == now.day)
      return DateFormat('HH:mm').format(t);
    if (now.difference(t).inDays < 7) return DateFormat('EEE').format(t);
    return DateFormat('d MMM').format(t);
  }

  @override
  Widget build(BuildContext context) {
    final unread = c.unread > 0;
    final preview =
        (c.lastSenderId != null && c.lastSenderId == me ? 'You: ' : '') +
            (c.lastPreview ?? '');
    return InkWell(
      onTap: () => context.push(chatRoute(c.id)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            c.isSupport && c.myRole != ChatRole.admin
                ? const CircleAvatar(
                    radius: 25,
                    backgroundColor: SaloneColors.primary,
                    child:
                        Icon(Icons.support_agent_rounded, color: Colors.white),
                  )
                : UserAvatar(name: c.title, imageUrl: c.avatarUrl, size: 50),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Expanded(
                      child: Text(c.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 15.5,
                              fontWeight:
                                  unread ? FontWeight.w800 : FontWeight.w600)),
                    ),
                    Text(_time(c.lastMessageAt),
                        style: TextStyle(
                            fontSize: 12,
                            color: unread
                                ? SaloneColors.primary
                                : SaloneColors.textSecondary,
                            fontWeight:
                                unread ? FontWeight.w700 : FontWeight.w400)),
                  ]),
                  const SizedBox(height: 3),
                  Row(children: [
                    Expanded(
                      child: Text(preview,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 13.5,
                              color: unread
                                  ? SaloneColors.textPrimary
                                  : SaloneColors.textSecondary,
                              fontWeight:
                                  unread ? FontWeight.w600 : FontWeight.w400)),
                    ),
                    if (unread)
                      Container(
                        margin: const EdgeInsets.only(left: 8),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                            color: SaloneColors.primary,
                            borderRadius: BorderRadius.circular(10)),
                        child: Text(c.unread > 99 ? '99+' : '${c.unread}',
                            style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800)),
                      ),
                  ]),
                  if (c.openCase || c.activeOrders > 0) ...[
                    const SizedBox(height: 5),
                    Wrap(spacing: 6, children: [
                      if (c.openCase)
                        const _Tag('Needs a decision', Color(0xFFD97706)),
                      if (c.activeOrders > 0)
                        _Tag(
                            c.activeOrders == 1
                                ? '1 open order'
                                : '${c.activeOrders} open orders',
                            SaloneColors.primary),
                    ]),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.text, this.color);
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
            color: color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(6)),
        child: Text(text,
            style: TextStyle(
                fontSize: 11, color: color, fontWeight: FontWeight.w700)),
      );
}

class _Empty extends StatelessWidget {
  const _Empty({required this.isAdmin, required this.isVendor, this.error});
  final bool isAdmin, isVendor;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final text = error ??
        (isAdmin
            ? 'No one has asked for help yet. Support chats and order cases appear here.'
            : isVendor
                ? 'Customers who message your shop, and the chats for your orders, appear here.'
                : 'Ask a shop about a product, and every order you place gets a chat with the shop.');
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        const SizedBox(height: 120),
        Icon(error != null ? Icons.cloud_off_rounded : Icons.forum_outlined,
            size: 64, color: SaloneColors.textSecondary),
        const SizedBox(height: 14),
        Text(error != null ? 'Something went wrong' : 'No chats yet',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 8),
          child: Text(text,
              textAlign: TextAlign.center,
              style: const TextStyle(color: SaloneColors.textSecondary)),
        ),
      ],
    );
  }
}

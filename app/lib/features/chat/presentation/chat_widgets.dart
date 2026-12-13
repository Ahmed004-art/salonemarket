import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/app_theme.dart';
import '../../wallet/presentation/wallet_widgets.dart' show sle;
import '../data/chat_models.dart';
import '../data/chat_repository.dart';

/// One action button on a card in the chat.
class ChatCardAction {
  const ChatCardAction(this.label, this.onPressed,
      {this.primary = false, this.danger = false});
  final String label;
  final VoidCallback onPressed;
  final bool primary, danger;
}

/// Centered grey line for order updates and notices, with optional buttons.
class SystemLine extends StatelessWidget {
  const SystemLine({super.key, required this.message, this.actions = const []});

  final ChatMessage message;
  final List<ChatCardAction> actions;

  IconData get _icon => switch (message.event) {
        'paid' => Icons.lock_rounded,
        'processing' => Icons.inventory_2_outlined,
        'ready' => Icons.inventory_rounded,
        'shipped' || 'tracking' => Icons.delivery_dining_rounded,
        'delivered' => Icons.check_circle_rounded,
        'cancelled' => Icons.cancel_outlined,
        'reported' => Icons.flag_rounded,
        _ => Icons.info_outline_rounded,
      };

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 24),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: SaloneColors.surfaceContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(_icon, size: 16, color: SaloneColors.primaryDark),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(message.body ?? '',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 12.5,
                          color: SaloneColors.textPrimary,
                          height: 1.35)),
                ),
              ],
            ),
          ),
          if (actions.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                alignment: WrapAlignment.center,
                children: [for (final a in actions) _ActionButton(a)],
              ),
            ),
        ],
      ),
    );
  }
}

/// Card for a cancellation request, a dispute or a SaloneMarket decision.
class CaseCard extends StatelessWidget {
  const CaseCard({super.key, required this.message, this.actions = const []});

  final ChatMessage message;
  final List<ChatCardAction> actions;

  @override
  Widget build(BuildContext context) {
    final status = message.caseStatus;
    final open = status == 'pending' || status == 'escalated';
    final color = open ? const Color(0xFFD97706) : SaloneColors.success;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 16),
      child: Container(
        decoration: BoxDecoration(
          color: SaloneColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color.withValues(alpha: 0.5)),
        ),
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(open ? Icons.gavel_rounded : Icons.verified_rounded,
                  size: 18, color: color),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  switch (status) {
                    'pending' => 'Cancellation request',
                    'escalated' => 'SaloneMarket is reviewing',
                    'refunded' => 'Refunded',
                    'released' => 'Paid to the shop',
                    'rejected' => 'Order continues',
                    _ => 'Case closed',
                  },
                  style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: color,
                      fontSize: 13.5),
                ),
              ),
            ]),
            const SizedBox(height: 6),
            Text(message.body ?? '',
                style: const TextStyle(fontSize: 13.5, height: 1.4)),
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [for (final a in actions) _ActionButton(a)]),
            ],
          ],
        ),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton(this.a);
  final ChatCardAction a;

  @override
  Widget build(BuildContext context) {
    final style = a.primary
        ? FilledButton.styleFrom(
            backgroundColor:
                a.danger ? SaloneColors.error : SaloneColors.primary,
            minimumSize: const Size(0, 38),
            padding: const EdgeInsets.symmetric(horizontal: 14))
        : null;
    return a.primary
        ? FilledButton(
            onPressed: a.onPressed, style: style, child: Text(a.label))
        : OutlinedButton(
            onPressed: a.onPressed,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 38),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              foregroundColor:
                  a.danger ? SaloneColors.error : SaloneColors.primary,
            ),
            child: Text(a.label),
          );
  }
}

/// A message from a person (text, photo, location or product).
class MessageBubble extends StatelessWidget {
  const MessageBubble({
    super.key,
    required this.message,
    required this.mine,
    required this.repository,
    this.senderLabel,
    this.read = false,
    this.onRetry,
    this.onOpenProduct,
  });

  final ChatMessage message;
  final bool mine;
  final bool read;
  final String? senderLabel;
  final ChatRepository repository;
  final VoidCallback? onRetry;
  final void Function(String productId)? onOpenProduct;

  @override
  Widget build(BuildContext context) {
    final isAdmin = message.senderRole == 'admin';
    final bg = mine
        ? SaloneColors.primary
        : isAdmin
            ? const Color(0xFFFFF4E5)
            : SaloneColors.surface;
    final fg = mine ? Colors.white : SaloneColors.textPrimary;
    final radius = BorderRadius.only(
      topLeft: const Radius.circular(16),
      topRight: const Radius.circular(16),
      bottomLeft: Radius.circular(mine ? 16 : 4),
      bottomRight: Radius.circular(mine ? 4 : 16),
    );

    Widget content = switch (message.kind) {
      'image' => _Photo(
          message: message,
          repository: repository,
          caption: message.body,
          fg: fg),
      'location' => _Location(message: message, fg: fg),
      'product' => _Product(message: message, fg: fg, onOpen: onOpenProduct),
      _ => Text(message.body ?? '',
          style: TextStyle(color: fg, fontSize: 15, height: 1.35)),
    };

    final time = DateFormat('HH:mm').format(message.createdAt);
    return Padding(
      padding: EdgeInsets.fromLTRB(mine ? 56 : 10, 3, mine ? 10 : 56, 3),
      child: Column(
        crossAxisAlignment:
            mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          if (senderLabel != null)
            Padding(
              padding: const EdgeInsets.only(left: 6, bottom: 2),
              child: Text(senderLabel!,
                  style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: isAdmin
                          ? const Color(0xFFB45309)
                          : SaloneColors.textSecondary)),
            ),
          GestureDetector(
            onTap: message.state == MessageState.failed ? onRetry : null,
            child: Container(
              padding: message.kind == 'text'
                  ? const EdgeInsets.symmetric(horizontal: 12, vertical: 8)
                  : const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: radius,
                border: mine
                    ? null
                    : Border.all(
                        color: isAdmin
                            ? const Color(0xFFF5C98B)
                            : SaloneColors.border),
              ),
              child: content,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 2, left: 4, right: 4),
            // Wrap, not Row: the "not sent" note must never overflow.
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (message.state == MessageState.failed)
                  const Text('Not sent · tap to retry  ',
                      style: TextStyle(
                          fontSize: 11,
                          color: SaloneColors.error,
                          fontWeight: FontWeight.w600)),
                Text(time,
                    style: const TextStyle(
                        fontSize: 10.5, color: SaloneColors.textSecondary)),
                if (mine) ...[
                  const SizedBox(width: 3),
                  Icon(
                    switch (message.state) {
                      MessageState.sending => Icons.schedule_rounded,
                      MessageState.failed => Icons.error_outline_rounded,
                      MessageState.sent =>
                        read ? Icons.done_all_rounded : Icons.done_rounded,
                    },
                    size: 14,
                    color: message.state == MessageState.failed
                        ? SaloneColors.error
                        : read
                            ? SaloneColors.secondary
                            : SaloneColors.textSecondary,
                  ),
                ],
              ],
            ),
          ),
          if (message.warn)
            Container(
              margin: const EdgeInsets.only(top: 4),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                  color: const Color(0xFFFFF7ED),
                  borderRadius: BorderRadius.circular(8)),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.shield_outlined,
                      size: 14, color: Color(0xFFB45309)),
                  SizedBox(width: 6),
                  Flexible(
                    child: Text(
                        'Pay only in SaloneMarket. Payments outside the app are not protected.',
                        style: TextStyle(
                            fontSize: 11.5, color: Color(0xFF92400E))),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Photo extends StatelessWidget {
  const _Photo(
      {required this.message,
      required this.repository,
      required this.fg,
      this.caption});
  final ChatMessage message;
  final ChatRepository repository;
  final String? caption;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    Widget image;
    if (message.localBytes != null) {
      image = Image.memory(message.localBytes!, fit: BoxFit.cover);
    } else if (message.attachmentPath != null) {
      image = FutureBuilder<String>(
        future: repository.photoUrl(message.attachmentPath!),
        builder: (context, snap) => snap.hasData
            ? CachedNetworkImage(
                imageUrl: snap.data!,
                // The signed link changes; the file doesn't.
                cacheKey: message.attachmentPath,
                fit: BoxFit.cover,
                placeholder: (_, __) => const _PhotoPlaceholder(),
                errorWidget: (_, __, ___) =>
                    const _PhotoPlaceholder(broken: true),
              )
            : _PhotoPlaceholder(broken: snap.hasError),
      );
    } else {
      image = const _PhotoPlaceholder(broken: true);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          onTap: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) =>
                _PhotoViewer(message: message, repository: repository),
          )),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(width: 230, height: 230, child: image),
          ),
        ),
        if (caption != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
            child: Text(caption!, style: TextStyle(color: fg, fontSize: 14.5)),
          ),
      ],
    );
  }
}

class _PhotoPlaceholder extends StatelessWidget {
  const _PhotoPlaceholder({this.broken = false});
  final bool broken;

  @override
  Widget build(BuildContext context) => Container(
        color: SaloneColors.surfaceContainer,
        alignment: Alignment.center,
        child: broken
            ? const Icon(Icons.broken_image_outlined,
                color: SaloneColors.textSecondary)
            : const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2)),
      );
}

class _PhotoViewer extends StatelessWidget {
  const _PhotoViewer({required this.message, required this.repository});
  final ChatMessage message;
  final ChatRepository repository;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar:
          AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white),
      body: Center(
        child: InteractiveViewer(
          maxScale: 5,
          child: message.localBytes != null
              ? Image.memory(message.localBytes!)
              : FutureBuilder<String>(
                  future: repository.photoUrl(message.attachmentPath ?? ''),
                  builder: (_, s) => s.hasData
                      ? CachedNetworkImage(
                          imageUrl: s.data!, cacheKey: message.attachmentPath)
                      : const CircularProgressIndicator(color: Colors.white),
                ),
        ),
      ),
    );
  }
}

class _Location extends StatelessWidget {
  const _Location({required this.message, required this.fg});
  final ChatMessage message;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    final lat = (message.meta['lat'] as num?)?.toDouble();
    final lng = (message.meta['lng'] as num?)?.toDouble();
    if (lat == null || lng == null)
      return Text('Location', style: TextStyle(color: fg));
    final point = LatLng(lat, lng);
    final label = message.meta['label']?.toString();
    return GestureDetector(
      onTap: () => launchUrl(
        Uri.parse('https://www.google.com/maps/search/?api=1&query=$lat,$lng'),
        mode: LaunchMode.externalApplication,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              width: 230,
              height: 140,
              child: IgnorePointer(
                child: FlutterMap(
                  options: MapOptions(
                    initialCenter: point,
                    initialZoom: 16,
                    interactionOptions:
                        const InteractionOptions(flags: InteractiveFlag.none),
                  ),
                  children: [
                    TileLayer(
                      urlTemplate:
                          'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                      userAgentPackageName: 'com.salonemarket.salonemarket',
                    ),
                    MarkerLayer(markers: [
                      Marker(
                        point: point,
                        width: 36,
                        height: 36,
                        child: const Icon(Icons.location_on_rounded,
                            color: SaloneColors.error, size: 36),
                      ),
                    ]),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.place_rounded, size: 15, color: fg),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                    label?.isNotEmpty == true
                        ? label!
                        : 'Shared location · open in maps',
                    style: TextStyle(
                        color: fg,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600)),
              ),
            ]),
          ),
        ],
      ),
    );
  }
}

class _Product extends StatelessWidget {
  const _Product({required this.message, required this.fg, this.onOpen});
  final ChatMessage message;
  final Color fg;
  final void Function(String productId)? onOpen;

  @override
  Widget build(BuildContext context) {
    final id = message.meta['product_id']?.toString();
    final img = message.meta['image_url']?.toString();
    final price = (message.meta['price'] as num?)?.toDouble();
    return GestureDetector(
      onTap: id == null || onOpen == null ? null : () => onOpen!(id),
      child: SizedBox(
        width: 230,
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 64,
                height: 64,
                child: img == null
                    ? Container(
                        color: SaloneColors.surfaceContainer,
                        child: const Icon(Icons.shopping_bag_outlined))
                    : CachedNetworkImage(imageUrl: img, fit: BoxFit.cover),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${message.meta['name'] ?? 'Product'}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: fg,
                          fontWeight: FontWeight.w700,
                          fontSize: 13.5)),
                  if (price != null)
                    Text(sle(price),
                        style: TextStyle(
                            color: fg,
                            fontSize: 13,
                            fontWeight: FontWeight.w600)),
                  Text('View product ›',
                      style: TextStyle(
                          color: fg.withValues(alpha: 0.8), fontSize: 12)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Today", "Yesterday" or a date, between messages of different days.
class DaySeparator extends StatelessWidget {
  const DaySeparator(this.day, {super.key});
  final DateTime day;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final d = DateTime(day.year, day.month, day.day);
    final today = DateTime(now.year, now.month, now.day);
    final text = d == today
        ? 'Today'
        : d == today.subtract(const Duration(days: 1))
            ? 'Yesterday'
            : DateFormat('EEE d MMM yyyy').format(day);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
              color: SaloneColors.border,
              borderRadius: BorderRadius.circular(8)),
          child: Text(text,
              style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: SaloneColors.textSecondary)),
        ),
      ),
    );
  }
}

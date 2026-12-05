import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/user_avatar.dart';
import '../../../wallet/data/wallet_repository.dart' show friendlyError;
import '../../../wallet/presentation/wallet_widgets.dart' show showSaloneSheet;
import '../../data/repositories/reviews_repository.dart';

/// Vendor orders already offered this app session, so a dismissed prompt
/// doesn't pop up again every time the order is opened.
final Set<String> _promptedThisSession = {};

/// Shows the post-delivery prompt once per session for an order that still
/// needs a rating. Returns true if the customer submitted something.
Future<bool> maybePromptRating(BuildContext context, String customerOrderId) async {
  try {
    final pending = await ReviewsRepository().pendingReviews();
    final p = pending.where((x) => x.customerOrderId == customerOrderId && !_promptedThisSession.contains(x.vendorOrderId));
    if (p.isEmpty || !context.mounted) return false;
    _promptedThisSession.add(p.first.vendorOrderId);
    return (await showRateOrderSheet(context, p.first)) == true;
  } catch (_) {
    return false;
  }
}

Future<bool?> showRateOrderSheet(BuildContext context, PendingReview p) =>
    showSaloneSheet<bool>(context, _RateOrderSheet(pending: p));

Widget starRow(int value, {required ValueChanged<int> onChanged, double size = 38}) => Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 1; i <= 5; i++)
          IconButton(
            iconSize: size,
            visualDensity: VisualDensity.compact,
            onPressed: () => onChanged(i),
            icon: Icon(i <= value ? Icons.star_rounded : Icons.star_outline_rounded, color: SaloneColors.gold),
          ),
      ],
    );

class _RateOrderSheet extends StatefulWidget {
  const _RateOrderSheet({required this.pending});
  final PendingReview pending;
  @override
  State<_RateOrderSheet> createState() => _RateOrderSheetState();
}

class _RateOrderSheetState extends State<_RateOrderSheet> {
  final _repo = ReviewsRepository();
  int _shopStars = 0;
  final _shopComment = TextEditingController();
  final Set<String> _tags = {};
  final Map<String, int> _stars = {};
  final Map<String, TextEditingController> _comments = {};
  bool _busy = false;
  String? _error;

  List<PendingReviewProduct> get _products => widget.pending.products.where((p) => !p.reviewed).toList();

  @override
  void dispose() {
    _shopComment.dispose();
    for (final c in _comments.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    final rateShop = !widget.pending.shopRated && _shopStars > 0;
    final products = _products.where((p) => (_stars[p.productId] ?? 0) > 0).toList();
    if (!rateShop && products.isEmpty) {
      setState(() => _error = 'Tap the stars to rate, or choose "Later".');
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      if (rateShop) {
        await _repo.rateShop(widget.pending.vendorOrderId, _shopStars,
            comment: _shopComment.text.trim().isEmpty ? null : _shopComment.text.trim(), tags: _tags.toList());
      }
      for (final p in products) {
        final c = _comments[p.productId]?.text.trim();
        await _repo.reviewProduct(p.productId, _stars[p.productId]!, comment: (c == null || c.isEmpty) ? null : c);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() { _busy = false; _error = friendlyError(e); });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.pending;
    final tags = _shopStars >= 4 || _shopStars == 0 ? kPositiveRatingTags : [...kNegativeRatingTags, ...kPositiveRatingTags];
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('How was your order from ${p.shopName}?', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          const Text('Your rating helps other shoppers. It\'s optional and you can do it later from the order.',
              style: TextStyle(fontSize: 12.5, color: SaloneColors.textSecondary)),
          if (!p.shopRated) ...[
            const SizedBox(height: 14),
            const Text('The shop & delivery', style: TextStyle(fontWeight: FontWeight.w700)),
            starRow(_shopStars, onChanged: (v) => setState(() => _shopStars = v)),
            if (_shopStars > 0) ...[
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final t in tags)
                  FilterChip(
                    label: Text(t),
                    selected: _tags.contains(t),
                    onSelected: (s) => setState(() => s ? _tags.add(t) : _tags.remove(t)),
                  ),
              ]),
              const SizedBox(height: 8),
              TextField(
                controller: _shopComment,
                maxLines: 2,
                maxLength: 500,
                decoration: const InputDecoration(hintText: 'Anything else about the shop or rider? (optional)'),
              ),
            ],
          ],
          for (final prod in _products) ...[
            const Divider(height: 24),
            Row(children: [
              if (prod.image != null)
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: CachedNetworkImage(imageUrl: prod.image!, width: 44, height: 44, fit: BoxFit.cover,
                      errorWidget: (_, __, ___) => const SizedBox(width: 44, height: 44)),
                ),
              if (prod.image != null) const SizedBox(width: 10),
              Expanded(child: Text(prod.name, style: const TextStyle(fontWeight: FontWeight.w700))),
            ]),
            starRow(_stars[prod.productId] ?? 0, size: 32, onChanged: (v) => setState(() => _stars[prod.productId] = v)),
            if ((_stars[prod.productId] ?? 0) > 0)
              TextField(
                controller: _comments.putIfAbsent(prod.productId, TextEditingController.new),
                maxLines: 2,
                maxLength: 500,
                decoration: const InputDecoration(hintText: 'What did you like or not like? (optional)'),
              ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: const TextStyle(color: SaloneColors.error, fontWeight: FontWeight.w600)),
          ],
          const SizedBox(height: 14),
          Row(children: [
            Expanded(child: OutlinedButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('Later'))),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: SizedBox(
                height: 50,
                child: ElevatedButton(
                  onPressed: _busy ? null : _submit,
                  child: _busy
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                      : const Text('Submit'),
                ),
              ),
            ),
          ]),
        ],
      ),
    );
  }
}

/// Public shop ratings for the shop page.
class ShopRatingsSection extends StatefulWidget {
  const ShopRatingsSection({super.key, required this.vendorId, required this.average, required this.count});
  final String vendorId;
  final double average;
  final int count;
  @override
  State<ShopRatingsSection> createState() => _ShopRatingsSectionState();
}

class _ShopRatingsSectionState extends State<ShopRatingsSection> {
  late final Future<List<ShopRating>> _f = ReviewsRepository().shopRatings(widget.vendorId);
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<ShopRating>>(
      future: _f,
      builder: (context, s) {
        final list = s.data ?? const <ShopRating>[];
        final tagCounts = <String, int>{};
        for (final r in list) {
          for (final t in r.tags) {
            tagCounts[t] = (tagCounts[t] ?? 0) + 1;
          }
        }
        final topTags = (tagCounts.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).take(4);
        final shown = _all ? list : list.take(3).toList();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              const Icon(Icons.star_rounded, color: SaloneColors.gold, size: 26),
              const SizedBox(width: 4),
              Text(widget.count > 0 ? widget.average.toStringAsFixed(1) : 'New shop',
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
              const SizedBox(width: 8),
              Text(widget.count > 0 ? '${widget.count} delivery rating${widget.count == 1 ? '' : 's'}' : 'No delivery ratings yet',
                  style: const TextStyle(color: SaloneColors.textSecondary)),
            ]),
            if (topTags.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final t in topTags)
                  Chip(label: Text('${t.key} · ${t.value}'), visualDensity: VisualDensity.compact),
              ]),
            ],
            for (final r in shown)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    UserAvatar(name: r.reviewerName, imageUrl: r.reviewerAvatarUrl, size: 28),
                    const SizedBox(width: 8),
                    Expanded(child: Text(r.reviewerName ?? 'Verified buyer', style: const TextStyle(fontWeight: FontWeight.w700))),
                    for (var i = 0; i < 5; i++)
                      Icon(i < r.rating ? Icons.star_rounded : Icons.star_outline_rounded, size: 14, color: SaloneColors.gold),
                  ]),
                  if (r.tags.isNotEmpty)
                    Text(r.tags.join(' · '), style: const TextStyle(fontSize: 12, color: SaloneColors.textSecondary)),
                  if (r.comment != null) Text(r.comment!),
                  Text('Verified delivery · ${DateFormat('d MMM yyyy').format(r.createdAt)}',
                      style: const TextStyle(fontSize: 11, color: SaloneColors.textSecondary)),
                  if (r.reply != null) ShopReplyBox(text: r.reply!),
                ]),
              ),
            if (list.length > 3 && !_all)
              TextButton(onPressed: () => setState(() => _all = true), child: Text('See all ${list.length} ratings')),
          ],
        );
      },
    );
  }
}

class ShopReplyBox extends StatelessWidget {
  const ShopReplyBox({super.key, required this.text});
  final String text;
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(top: 6),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: SaloneColors.primaryTint, borderRadius: BorderRadius.circular(10)),
        child: Text.rich(TextSpan(children: [
          const TextSpan(text: 'Shop reply: ', style: TextStyle(fontWeight: FontWeight.w700)),
          TextSpan(text: text),
        ]), style: const TextStyle(fontSize: 12.5)),
      );
}

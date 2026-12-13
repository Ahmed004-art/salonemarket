import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../marketplace/data/repositories/reviews_repository.dart';
import '../../../marketplace/presentation/widgets/rate_order_sheet.dart'
    show ShopReplyBox;
import '../../../wallet/data/wallet_repository.dart' show friendlyError;
import '../controllers/vendor_notifier.dart';

/// Shop owner's view of product reviews and delivery ratings, with replies.
class VendorReviewsScreen extends StatefulWidget {
  const VendorReviewsScreen({super.key});
  @override
  State<VendorReviewsScreen> createState() => _VendorReviewsScreenState();
}

class _VendorReviewsScreenState extends State<VendorReviewsScreen> {
  Future<List<ShopFeedback>>? _f;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _f ??= _load();
  }

  Future<List<ShopFeedback>> _load() async {
    final id = await context.read<VendorNotifier>().ensureStoreId();
    if (id == null) return const <ShopFeedback>[];
    return ReviewsRepository().myShopFeedback(id);
  }

  Future<void> _reply(ShopFeedback f) async {
    final c = TextEditingController(text: f.reply);
    final text = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Reply publicly'),
        content: TextField(
          controller: c,
          maxLines: 4,
          maxLength: 600,
          decoration: const InputDecoration(
              hintText: 'Thank the customer or explain how you\'ll fix it'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          ElevatedButton(
              onPressed: () => Navigator.pop(d, c.text.trim()),
              child: const Text('Post reply')),
        ],
      ),
    );
    if (text == null) return;
    try {
      await ReviewsRepository().reply(f, text);
      setState(() => f.reply = text.isEmpty ? null : text);
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = context.watch<VendorNotifier>().vendorStore;
    return Scaffold(
      appBar: AppBar(title: const Text('Reviews & ratings')),
      body: FutureBuilder<List<ShopFeedback>>(
        future: _f,
        builder: (context, s) {
          if (s.connectionState != ConnectionState.done)
            return const Center(child: CircularProgressIndicator());
          if (s.hasError) return Center(child: Text(friendlyError(s.error!)));
          final list = s.data!;
          return RefreshIndicator(
            onRefresh: () async {
              setState(() => _f = _load());
              await _f;
            },
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                  16, 16, 16, 24 + MediaQuery.of(context).padding.bottom),
              children: [
                if (v != null)
                  Row(children: [
                    const Icon(Icons.star_rounded,
                        color: SaloneColors.gold, size: 28),
                    Text(
                        v.ratingCount > 0
                            ? ' ${v.ratingAvg.toStringAsFixed(1)}'
                            : ' New',
                        style: const TextStyle(
                            fontSize: 22, fontWeight: FontWeight.w900)),
                    const SizedBox(width: 8),
                    Text(
                        'shop rating from ${v.ratingCount} deliver${v.ratingCount == 1 ? 'y' : 'ies'}',
                        style:
                            const TextStyle(color: SaloneColors.textSecondary)),
                  ]),
                const SizedBox(height: 4),
                const Text(
                    'Replies are public. A polite reply to a low rating builds trust with new customers.',
                    style: TextStyle(
                        fontSize: 12.5, color: SaloneColors.textSecondary)),
                if (list.isEmpty)
                  const Padding(
                      padding: EdgeInsets.only(top: 48),
                      child:
                          Text('No reviews yet.', textAlign: TextAlign.center)),
                for (final f in list)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children: [
                            Expanded(
                                child: Text(f.subject,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w800))),
                            for (var i = 0; i < 5; i++)
                              Icon(
                                  i < f.rating
                                      ? Icons.star_rounded
                                      : Icons.star_outline_rounded,
                                  size: 16,
                                  color: SaloneColors.gold),
                          ]),
                          Text(
                              '${f.reviewerName ?? 'Customer'} · ${DateFormat('d MMM yyyy').format(f.createdAt)}'
                              '${f.hidden ? ' · hidden by SaloneMarket' : ''}',
                              style: const TextStyle(
                                  fontSize: 12,
                                  color: SaloneColors.textSecondary)),
                          if (f.tags.isNotEmpty)
                            Text(f.tags.join(' · '),
                                style: const TextStyle(fontSize: 12.5)),
                          if (f.comment != null)
                            Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Text(f.comment!)),
                          if (f.reply != null) ShopReplyBox(text: f.reply!),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton.icon(
                              onPressed: () => _reply(f),
                              icon: const Icon(Icons.reply_rounded, size: 18),
                              label: Text(
                                  f.reply == null ? 'Reply' : 'Edit reply'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

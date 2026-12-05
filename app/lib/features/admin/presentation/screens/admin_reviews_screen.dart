import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../wallet/data/wallet_repository.dart' show friendlyError;

/// Recent product reviews and shop ratings; hide abusive ones (with a reason,
/// recorded in the audit log) or show them again.
class AdminReviewsScreen extends StatefulWidget {
  const AdminReviewsScreen({super.key});
  @override
  State<AdminReviewsScreen> createState() => _AdminReviewsScreenState();
}

class _AdminReviewsScreenState extends State<AdminReviewsScreen> {
  late Future<List<Map<String, dynamic>>> _f = _load();
  bool _onlyLow = false;

  Future<List<Map<String, dynamic>>> _load() async {
    final res = await Supabase.instance.client.rpc('admin_recent_reviews', params: {'p_limit': 80});
    return (res as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<void> _setVisible(Map<String, dynamic> r, bool visible) async {
    String? reason = 'Restored';
    if (!visible) {
      final c = TextEditingController();
      reason = await showDialog<String>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('Hide this review?'),
          content: TextField(controller: c, decoration: const InputDecoration(hintText: 'Reason, e.g. abusive language, spam')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
            ElevatedButton(onPressed: () => Navigator.pop(d, c.text.trim().isEmpty ? null : c.text.trim()), child: const Text('Hide')),
          ],
        ),
      );
      if (reason == null) return;
    }
    try {
      await Supabase.instance.client.rpc('admin_set_review_visibility',
          params: {'p_kind': r['kind'], 'p_id': r['id'], 'p_visible': visible, 'p_reason': reason});
      setState(() => _f = _load());
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Reviews'),
        actions: [
          FilterChip(
            label: const Text('1–2★ only'),
            selected: _onlyLow,
            onSelected: (v) => setState(() => _onlyLow = v),
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _f,
        builder: (_, s) {
          if (s.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
          if (s.hasError) return Center(child: Text(friendlyError(s.error!)));
          final list = s.data!.where((r) => !_onlyLow || ((r['rating'] as num?) ?? 5) <= 2).toList();
          if (list.isEmpty) return const Center(child: Text('No reviews'));
          return RefreshIndicator(
            onRefresh: () async { setState(() => _f = _load()); await _f; },
            child: ListView.builder(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 24 + MediaQuery.of(context).padding.bottom),
              itemCount: list.length,
              itemBuilder: (_, i) {
                final r = list[i];
                final visible = r['is_visible'] == true;
                final date = DateTime.tryParse('${r['created_at']}')?.toLocal();
                return Card(
                  color: visible ? null : Colors.grey.shade100,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Expanded(
                          child: Text('${r['kind'] == 'shop' ? 'Shop rating' : 'Product'} · ${r['shop_name']}',
                              style: const TextStyle(fontWeight: FontWeight.w800)),
                        ),
                        for (var k = 0; k < 5; k++)
                          Icon(k < ((r['rating'] as num?) ?? 0) ? Icons.star_rounded : Icons.star_outline_rounded,
                              size: 15, color: SaloneColors.gold),
                      ]),
                      Text('${r['subject']} · by ${r['reviewer'] ?? 'customer'}'
                          '${date != null ? ' · ${DateFormat('d MMM').format(date)}' : ''}',
                          style: const TextStyle(fontSize: 12, color: SaloneColors.textSecondary)),
                      if (r['comment'] != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text('${r['comment']}')),
                      if (!visible) Text('Hidden: ${r['hidden_reason'] ?? ''}', style: const TextStyle(color: SaloneColors.error, fontSize: 12)),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: () => _setVisible(r, !visible),
                          child: Text(visible ? 'Hide' : 'Show again'),
                        ),
                      ),
                    ]),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}

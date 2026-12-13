import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../wallet/data/wallet_repository.dart' show friendlyError;
import '../../../wallet/presentation/wallet_widgets.dart'
    show sle, showSaloneSheet;

/// Receipt for a completed vendor payout (vendor or admin), shareable as text.
Future<void> showPayoutReceipt(BuildContext context, String payoutId) async {
  Map<String, dynamic> r;
  try {
    r = Map<String, dynamic>.from(await Supabase.instance.client
        .rpc('get_payout_receipt', params: {'p_payout_id': payoutId}) as Map);
  } catch (e) {
    if (context.mounted)
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(friendlyError(e))));
    return;
  }
  if (!context.mounted) return;
  await showSaloneSheet<void>(context, _Receipt(r: r));
}

class _Receipt extends StatelessWidget {
  const _Receipt({required this.r});
  final Map<String, dynamic> r;

  String _date(dynamic v) {
    final d = DateTime.tryParse('${v ?? ''}')?.toLocal();
    return d == null ? '—' : DateFormat('d MMM yyyy, h:mm a').format(d);
  }

  String get _provider => '${r['destination_provider']}' == 'afrimoney'
      ? 'Africell Money'
      : 'Orange Money';

  List<(String, String)> get _rows => [
        ('Receipt no.', '${r['receipt_number']}'),
        ('Shop', '${r['shop_name']}'),
        ('Amount sent', sle((r['amount'] as num?) ?? 0)),
        if (((r['fee'] as num?) ?? 0) > 0) ('Fee', sle(r['fee'] as num)),
        ('Method', '${r['method']}'),
        (
          'Sent to',
          '$_provider ${r['destination_account']} (${r['destination_name']})'
        ),
        if (r['provider_reference'] != null)
          ('Transfer reference', '${r['provider_reference']}'),
        ('Requested', _date(r['requested_at'])),
        ('Completed', _date(r['completed_at'])),
        if (r['authorized_by'] != null)
          ('Approved by', '${r['authorized_by']}'),
      ];

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.verified_rounded,
              color: SaloneColors.success, size: 44),
          const SizedBox(height: 6),
          const Text('Payout receipt',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
          Text(sle((r['amount'] as num?) ?? 0),
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w900,
                  color: SaloneColors.primary)),
          const SizedBox(height: 12),
          for (final (k, v) in _rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child:
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(
                    width: 130,
                    child: Text(k,
                        style: const TextStyle(
                            color: SaloneColors.textSecondary))),
                Expanded(
                    child: Text(v,
                        style: const TextStyle(fontWeight: FontWeight.w600))),
              ]),
            ),
          const SizedBox(height: 14),
          SizedBox(
            height: 50,
            child: ElevatedButton.icon(
              onPressed: () => Share.share(
                'SaloneMarket payout receipt\n${_rows.map((e) => '${e.$1}: ${e.$2}').join('\n')}',
                subject: 'SaloneMarket payout ${r['payout_reference']}',
              ),
              icon: const Icon(Icons.share_rounded),
              label: const Text('Share receipt'),
            ),
          ),
        ],
      ),
    );
  }
}

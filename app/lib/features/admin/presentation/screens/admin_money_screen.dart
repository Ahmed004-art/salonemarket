import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../wallet/data/wallet_repository.dart';
import '../../../wallet/presentation/wallet_widgets.dart';

/// Admin money centre: where every SLE is, refund/dispute cases and customer
/// withdrawals. Vendor payouts stay on the existing Payouts screen.
class AdminMoneyScreen extends StatelessWidget {
  const AdminMoneyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: _MoneyAppBar(),
        body: TabBarView(children: [_OverviewTab(), _CasesTab(), _WithdrawalsTab()]),
      ),
    );
  }
}

class _MoneyAppBar extends StatelessWidget implements PreferredSizeWidget {
  const _MoneyAppBar();
  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight + 48);
  @override
  Widget build(BuildContext context) => AppBar(
        title: const Text('Money'),
        bottom: const TabBar(tabs: [Tab(text: 'Overview'), Tab(text: 'Cases'), Tab(text: 'Withdrawals')]),
      );
}

Future<String?> _askText(BuildContext context, String title, String hint) {
  final c = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(title),
      content: TextField(controller: c, maxLines: 3, decoration: InputDecoration(hintText: hint)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
        ElevatedButton(onPressed: () => Navigator.pop(d, c.text.trim().isEmpty ? null : c.text.trim()), child: const Text('Confirm')),
      ],
    ),
  );
}

// ── Overview ────────────────────────────────────────────────────────────────
class _OverviewTab extends StatefulWidget {
  const _OverviewTab();
  @override
  State<_OverviewTab> createState() => _OverviewTabState();
}

class _OverviewTabState extends State<_OverviewTab> {
  late Future<Map<String, dynamic>> _f = WalletRepository().financeOverview();

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: () async { setState(() => _f = WalletRepository().financeOverview()); await _f; },
      child: FutureBuilder<Map<String, dynamic>>(
        future: _f,
        builder: (_, s) {
          if (s.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
          if (s.hasError) return ListView(children: [Padding(padding: const EdgeInsets.all(24), child: Text(friendlyError(s.error!)))]);
          final d = s.data!;
          double n(String k) => (d[k] as num?)?.toDouble() ?? 0;
          final diff = n('unexplained_difference');
          Widget row(String label, String key, {String? hint}) => ListTile(
                title: Text(label),
                subtitle: hint == null ? null : Text(hint, style: const TextStyle(fontSize: 12)),
                trailing: Text(sle(n(key)), style: const TextStyle(fontWeight: FontWeight.w800)),
              );
          return ListView(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 24 + MediaQuery.of(context).padding.bottom),
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: (diff.abs() < 0.01 ? SaloneColors.success : SaloneColors.error).withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(children: [
                  Icon(diff.abs() < 0.01 ? Icons.check_circle_rounded : Icons.warning_rounded,
                      color: diff.abs() < 0.01 ? SaloneColors.success : SaloneColors.error),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(diff.abs() < 0.01
                        ? 'Books balance: every SLE received is accounted for.'
                        : 'Unexplained difference of ${sle(diff)}. Check recent top-ups, refunds and payouts.'),
                  ),
                ]),
              ),
              const SizedBox(height: 12),
              Card(child: Column(children: [
                row('Top-ups received', 'topups_received', hint: 'All money customers put in through Monime'),
                const Divider(height: 1),
                row('In customer wallets', 'customer_wallets'),
                row('Held for undelivered orders', 'held_for_delivery'),
                row('Vendor balances (not yet paid out)', 'vendor_balances'),
                row('Vendor payouts in progress', 'vendor_payouts_pending'),
                row('Customer withdrawals in progress', 'customer_withdrawals_pending'),
                const Divider(height: 1),
                row('Platform commission earned', 'platform_commission', hint: '5% of delivered orders'),
                row('Paid out to vendors', 'vendor_payouts_completed'),
                row('Paid out to customers', 'customer_withdrawals_completed'),
              ])),
              const SizedBox(height: 8),
              const Text('Your Monime balance should equal top-ups received minus everything paid out to vendors and customers.',
                  style: TextStyle(fontSize: 12, color: SaloneColors.textSecondary)),
            ],
          );
        },
      ),
    );
  }
}

// ── Refund / dispute cases ──────────────────────────────────────────────────
class _CasesTab extends StatefulWidget {
  const _CasesTab();
  @override
  State<_CasesTab> createState() => _CasesTabState();
}

class _CasesTabState extends State<_CasesTab> {
  late Future<List<RefundCase>> _f = WalletRepository().getRefundCases();

  void _reload() => setState(() => _f = WalletRepository().getRefundCases());

  Future<void> _resolve(RefundCase c, String outcome) async {
    final label = {'refund': 'Refund the customer', 'release': 'Pay the shop', 'reject': 'Close without changes'}[outcome]!;
    final notes = await _askText(context, label, 'What did you check? (saved in the audit log)');
    if (notes == null) return;
    try {
      await WalletRepository().adminResolveCase(c.id, outcome, notes);
      _reload();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Done: $label')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<RefundCase>>(
      future: _f,
      builder: (_, s) {
        if (s.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
        if (s.hasError) return Center(child: Text(friendlyError(s.error!)));
        final cases = s.data!;
        final open = cases.where((c) => c.isOpen).toList();
        final closed = cases.where((c) => !c.isOpen).take(30).toList();
        return RefreshIndicator(
          onRefresh: () async => _reload(),
          child: ListView(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 24 + MediaQuery.of(context).padding.bottom),
            children: [
              Text('Open (${open.length})', style: const TextStyle(fontWeight: FontWeight.w800)),
              if (open.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('Nothing to review.')),
              for (final c in open) _caseCard(c, actionable: true),
              const SizedBox(height: 16),
              const Text('Recently closed', style: TextStyle(fontWeight: FontWeight.w800)),
              for (final c in closed) _caseCard(c, actionable: false),
            ],
          ),
        );
      },
    );
  }

  Widget _caseCard(RefundCase c, {required bool actionable}) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${c.kind == 'dispute' ? 'Delivery dispute' : 'Cancellation'} · ${sle(c.amount)}',
                style: const TextStyle(fontWeight: FontWeight.w800)),
            Text('${c.shopName} · order #${c.vendorOrderId.substring(0, 8).toUpperCase()} · ${c.orderStatus} · '
                '${DateFormat('d MMM, h:mm a').format(c.createdAt)}',
                style: const TextStyle(fontSize: 12, color: SaloneColors.textSecondary)),
            const SizedBox(height: 6),
            Text('${c.openedBy == 'vendor' ? 'Shop' : 'Customer'}: "${c.reason}"'),
            if (c.vendorResponse != null) Text('Shop reply: "${c.vendorResponse}"'),
            if (!actionable) Text('Outcome: ${c.status}${c.adminNotes != null ? ' — ${c.adminNotes}' : ''}',
                style: const TextStyle(fontSize: 12, color: SaloneColors.textSecondary)),
            if (actionable) ...[
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 4, children: [
                ElevatedButton(onPressed: () => _resolve(c, 'refund'), child: const Text('Refund customer')),
                OutlinedButton(onPressed: () => _resolve(c, 'release'), child: const Text('Pay shop')),
                TextButton(onPressed: () => _resolve(c, 'reject'), child: const Text('Close')),
              ]),
            ],
          ],
        ),
      ),
    );
  }
}

// ── Customer withdrawals ────────────────────────────────────────────────────
class _WithdrawalsTab extends StatefulWidget {
  const _WithdrawalsTab();
  @override
  State<_WithdrawalsTab> createState() => _WithdrawalsTabState();
}

class _WithdrawalsTabState extends State<_WithdrawalsTab> {
  late Future<List<Withdrawal>> _f = WalletRepository().adminWithdrawals();
  final _busy = <String>{};

  void _reload() => setState(() => _f = WalletRepository().adminWithdrawals());

  Future<void> _run(Withdrawal w, Future<void> Function() action) async {
    setState(() => _busy.add(w.id));
    try {
      await action();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
    if (mounted) { _busy.remove(w.id); _reload(); }
  }

  Future<void> _send(Withdrawal w) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Send money now?'),
        content: Text('${sle(w.amount)} will be sent from your Monime account to ${w.phone} '
            '(${w.provider == 'orange_money' ? 'Orange Money' : 'Africell Money'}) for ${w.customerName ?? 'the customer'}.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(d, true), child: const Text('Send')),
        ],
      ),
    );
    if (ok != true) return;
    await _run(w, () async {
      final r = await WalletRepository().adminSendWithdrawal(w.id);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${r['message'] ?? r['status']}')));
    });
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Withdrawal>>(
      future: _f,
      builder: (_, s) {
        if (s.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
        if (s.hasError) return Center(child: Text(friendlyError(s.error!)));
        final list = s.data!;
        return RefreshIndicator(
          onRefresh: () async => _reload(),
          child: ListView(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 24 + MediaQuery.of(context).padding.bottom),
            children: [
              if (list.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('No withdrawals yet.')),
              for (final w in list)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          Expanded(child: Text('${sle(w.amount)} → ${w.phone}', style: const TextStyle(fontWeight: FontWeight.w800))),
                          Text(w.status, style: TextStyle(fontWeight: FontWeight.w700, color: switch (w.status) {
                            'completed' => SaloneColors.success,
                            'failed' || 'rejected' => SaloneColors.error,
                            _ => SaloneColors.warning,
                          })),
                        ]),
                        Text('${w.customerName ?? 'Customer'} · ${w.reference} · ${DateFormat('d MMM, h:mm a').format(w.createdAt)}',
                            style: const TextStyle(fontSize: 12, color: SaloneColors.textSecondary)),
                        if (w.failureReason != null) Text(w.failureReason!, style: const TextStyle(fontSize: 12)),
                        if (_busy.contains(w.id))
                          const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator())
                        else if (w.status == 'pending')
                          Wrap(spacing: 8, children: [
                            ElevatedButton(onPressed: () => _send(w), child: const Text('Send via Monime')),
                            TextButton(
                              onPressed: () async {
                                final reason = await _askText(context, 'Reject withdrawal', 'Reason shown to the customer');
                                if (reason != null) await _run(w, () => WalletRepository().adminRejectWithdrawal(w.id, reason));
                              },
                              child: const Text('Reject'),
                            ),
                          ])
                        else if (w.status == 'processing')
                          TextButton(
                            onPressed: () {
                              final messenger = ScaffoldMessenger.of(context);
                              _run(w, () async {
                                final r = await WalletRepository().adminSendWithdrawal(w.id, action: 'check_status');
                                messenger.showSnackBar(SnackBar(content: Text('${r['message'] ?? r['status']}')));
                              });
                            },
                            child: const Text('Check status'),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

import 'wallet_balance_notifier.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/router/app_router.dart';
import '../../../core/theme/app_theme.dart';
import '../data/wallet_repository.dart';
import 'wallet_widgets.dart';

/// Customer wallet: balance, top-up, withdraw and full history.
class WalletScreen extends StatefulWidget {
  const WalletScreen({super.key});
  @override
  State<WalletScreen> createState() => _WalletScreenState();
}

class _WalletScreenState extends State<WalletScreen> {
  final _repo = WalletRepository();
  WalletSummary? _wallet;
  List<WalletTransaction> _tx = [];
  List<Withdrawal> _withdrawals = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    setState(() { _loading = _wallet == null; _error = null; });
    try {
      final r = await Future.wait([_repo.getWallet(), _repo.getTransactions(), _repo.getMyWithdrawals()]);
      if (!mounted) return;
      setState(() {
        _wallet = r[0] as WalletSummary;
        _tx = r[1] as List<WalletTransaction>;
        _withdrawals = (r[2] as List<Withdrawal>).where((w) => w.status == 'pending' || w.status == 'processing').toList();
        _loading = false;
      });
      WalletBalanceNotifier.current?.refresh();
    } catch (e) {
      if (mounted) setState(() { _loading = false; _error = friendlyError(e); });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: SaloneColors.background,
      appBar: AppBar(title: const Text('My Wallet')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: EdgeInsets.fromLTRB(16, 16, 16, 24 + MediaQuery.of(context).padding.bottom),
                children: [
                  if (_error != null)
                    Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(_error!, style: const TextStyle(color: SaloneColors.error))),
                  _balanceCard(),
                  const SizedBox(height: 12),
                  ListTile(
                    tileColor: SaloneColors.surface,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    leading: const Icon(Icons.pin_rounded, color: SaloneColors.primary),
                    title: const Text('My delivery codes', style: TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: const Text('Give a code to the rider only when you have your items'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => context.push(Routes.deliveryCodes),
                  ),
                  const SizedBox(height: 12),
                  const MoneyProtectedNote(),
                  if (_withdrawals.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    const Text('Withdrawals in progress', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                    const SizedBox(height: 8),
                    for (final w in _withdrawals)
                      Card(
                        child: ListTile(
                          leading: const Icon(Icons.schedule_rounded, color: SaloneColors.warning),
                          title: Text('${sle(w.amount)} to ${w.phone}'),
                          subtitle: Text(w.status == 'pending' ? 'Waiting for review' : 'Being sent'),
                        ),
                      ),
                  ],
                  const SizedBox(height: 20),
                  const Text('History', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                  const SizedBox(height: 8),
                  if (_tx.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Text('No transactions yet. Top up to start shopping.', textAlign: TextAlign.center,
                          style: TextStyle(color: SaloneColors.textSecondary)),
                    )
                  else
                    Card(child: Column(children: [for (final t in _tx) _txTile(t)])),
                ],
              ),
            ),
    );
  }

  Widget _balanceCard() {
    final w = _wallet;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(gradient: SaloneColors.brandGradient, borderRadius: BorderRadius.circular(20)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('SaloneMarket balance', style: TextStyle(color: Colors.white70)),
          const SizedBox(height: 6),
          Text(sle(w?.balance ?? 0), style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w900)),
          if (w?.isFrozen == true)
            const Padding(padding: EdgeInsets.only(top: 6), child: Text('This wallet is frozen. Contact support.', style: TextStyle(color: Colors.amberAccent))),
          const SizedBox(height: 16),
          Row(children: [
            Expanded(
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: Colors.white, foregroundColor: SaloneColors.primary, minimumSize: const Size.fromHeight(48)),
                onPressed: () async {
                  await showTopupSheet(context);
                  _load();  // a top-up may finish after the sheet is closed
                },
                icon: const Icon(Icons.add_rounded),
                label: const Text('Top up'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Colors.white70), minimumSize: const Size.fromHeight(48)),
                onPressed: (w == null || w.balance < 10) ? null : () async {
                  if (await showWithdrawSheet(context, w.balance) == true) {
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Withdrawal requested. We will notify you when it is sent.')));
                    _load();
                  }
                },
                icon: const Icon(Icons.north_east_rounded),
                label: const Text('Withdraw'),
              ),
            ),
          ]),
        ],
      ),
    );
  }

  Widget _txTile(WalletTransaction t) {
    final positive = t.amount > 0;
    final (IconData icon, String title) = switch (t.type) {
      'topup' => (Icons.add_circle_outline_rounded, 'Top-up'),
      'purchase' => (Icons.shopping_bag_outlined, 'Purchase'),
      'refund' => (Icons.undo_rounded, 'Refund'),
      'withdrawal' => (Icons.north_east_rounded, 'Withdrawal'),
      'withdrawal_reversal' => (Icons.undo_rounded, 'Withdrawal returned'),
      _ => (Icons.tune_rounded, 'Adjustment'),
    };
    return ListTile(
      leading: Icon(icon, color: positive ? SaloneColors.success : SaloneColors.textSecondary),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text('${t.description}\n${DateFormat('d MMM yyyy, h:mm a').format(t.createdAt)}', style: const TextStyle(fontSize: 12)),
      isThreeLine: true,
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text('${positive ? '+' : '−'}${sle(t.amount.abs())}',
              style: TextStyle(fontWeight: FontWeight.w800, color: positive ? SaloneColors.success : SaloneColors.textPrimary)),
          Text('Bal ${sle(t.balanceAfter)}', style: const TextStyle(fontSize: 11, color: SaloneColors.textSecondary)),
        ],
      ),
    );
  }
}

/// Active delivery codes, one per shop order.
class DeliveryCodesScreen extends StatefulWidget {
  const DeliveryCodesScreen({super.key});
  @override
  State<DeliveryCodesScreen> createState() => _DeliveryCodesScreenState();
}

class _DeliveryCodesScreenState extends State<DeliveryCodesScreen> {
  late Future<List<DeliveryCode>> _future = WalletRepository().getDeliveryCodes();
  final _revealed = <String>{};

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('My delivery codes')),
      body: RefreshIndicator(
        onRefresh: () async { setState(() => _future = WalletRepository().getDeliveryCodes()); await _future; },
        child: FutureBuilder<List<DeliveryCode>>(
          future: _future,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
            if (snap.hasError) return ListView(children: [Padding(padding: const EdgeInsets.all(24), child: Text(friendlyError(snap.error!)))]);
            final codes = snap.data!;
            return ListView(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 24 + MediaQuery.of(context).padding.bottom),
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: SaloneColors.warning.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12)),
                  child: const Text(
                    'Only give a code to the rider once you have checked your items. Giving the code pays the shop. '
                    'SaloneMarket staff will never ask for your code.',
                    style: TextStyle(fontSize: 13, height: 1.35),
                  ),
                ),
                const SizedBox(height: 16),
                if (codes.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 40),
                    child: Text('No active codes. Codes appear here when you place an order and disappear once used.',
                        textAlign: TextAlign.center, style: TextStyle(color: SaloneColors.textSecondary)),
                  ),
                for (final c in codes)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children: [
                            Expanded(child: Text(c.shopName, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
                            Text(sle(c.amount), style: const TextStyle(fontWeight: FontWeight.w700)),
                          ]),
                          Text('Order #${c.vendorOrderId.substring(0, 8).toUpperCase()} · ${_statusText(c.orderStatus)}',
                              style: const TextStyle(color: SaloneColors.textSecondary, fontSize: 12.5)),
                          const SizedBox(height: 14),
                          Center(
                            child: _revealed.contains(c.vendorOrderId)
                                ? Text('${c.code.substring(0, 3)} ${c.code.substring(3)}',
                                    style: const TextStyle(fontSize: 38, fontWeight: FontWeight.w900, letterSpacing: 6, color: SaloneColors.primary))
                                : OutlinedButton.icon(
                                    onPressed: () => setState(() => _revealed.add(c.vendorOrderId)),
                                    icon: const Icon(Icons.visibility_rounded),
                                    label: const Text('Show code'),
                                  ),
                          ),
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(
                              onPressed: () => context.push(Routes.orderDetail.replaceFirst(':orderId', c.customerOrderId)),
                              child: const Text('View order'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  static String _statusText(String s) => switch (s) {
        'confirmed' => 'Paid, waiting for the shop',
        'processing' => 'Being prepared',
        'ready_for_pickup' => 'Packed',
        'shipped' => 'On the way',
        _ => s,
      };
}

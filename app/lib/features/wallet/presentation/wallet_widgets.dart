import 'wallet_balance_notifier.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../../../core/services/platform_settings.dart';
import '../../../core/theme/app_theme.dart';
import '../data/wallet_repository.dart';

final _money = NumberFormat('#,##0.00');
String sle(num v) => 'SLE ${_money.format(v)}';

/// Short, reusable explanation of protected payments.
class MoneyProtectedNote extends StatelessWidget {
  const MoneyProtectedNote({super.key, this.compact = false});
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: SaloneColors.success.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: SaloneColors.success.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.verified_user_rounded,
              color: SaloneColors.success, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              compact
                  ? 'Your money is held safely until you receive your items.'
                  : 'Your money is protected. SaloneMarket holds your payment and only pays the shop after you '
                      'receive your items and give the rider your delivery code. If the order is cancelled before '
                      'delivery, the money comes back to your wallet.',
              style: const TextStyle(
                  fontSize: 12.5,
                  height: 1.35,
                  color: SaloneColors.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}

/// Bottom-sheet scaffold that keeps actions above the Android navigation bar
/// and the keyboard.
Future<T?> showSaloneSheet<T>(BuildContext context, Widget child) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: SaloneColors.surface,
    shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
      child: SafeArea(top: false, child: SingleChildScrollView(child: child)),
    ),
  );
}

class _ProviderChoice extends StatelessWidget {
  const _ProviderChoice({required this.value, required this.onChanged});
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget chip(String id, String label, Color color) => Expanded(
          child: InkWell(
            onTap: () => onChanged(id),
            borderRadius: BorderRadius.circular(12),
            child: Container(
              height: 52,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: value == id
                    ? color.withValues(alpha: 0.12)
                    : SaloneColors.background,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                    color: value == id ? color : SaloneColors.border,
                    width: value == id ? 2 : 1),
              ),
              child: Text(label,
                  style: TextStyle(fontWeight: FontWeight.w700, color: color)),
            ),
          ),
        );
    return Row(children: [
      chip('orange_money', 'Orange Money', const Color(0xFFEA6A00)),
      const SizedBox(width: 10),
      chip('afrimoney', 'Africell Money', const Color(0xFF7B2D8E)),
    ]);
  }
}

/// Top up the wallet. Returns true if money was added.
Future<bool?> showTopupSheet(BuildContext context, {double? suggestedAmount}) =>
    showSaloneSheet<bool>(
        context, _TopupSheet(suggestedAmount: suggestedAmount));

class _TopupSheet extends StatefulWidget {
  const _TopupSheet({this.suggestedAmount});
  final double? suggestedAmount;
  @override
  State<_TopupSheet> createState() => _TopupSheetState();
}

class _TopupSheetState extends State<_TopupSheet> {
  final _repo = WalletRepository();
  final _amount = TextEditingController();
  final _phone = TextEditingController();
  String _provider = 'orange_money';
  String _key = const Uuid().v4();
  // The inputs [_key] was used for. Retrying the same top-up (e.g. after a
  // timeout) reuses the key so it can't be charged twice; changing the
  // amount, network or number starts a new top-up.
  String? _keyFor;
  TopupState? _state;
  bool _busy = false;
  String? _error;
  Timer? _poll;
  int _polls = 0;

  @override
  void initState() {
    super.initState();
    if (widget.suggestedAmount != null && widget.suggestedAmount! > 0) {
      _amount.text = widget.suggestedAmount!.ceil().toString();
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    _amount.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final amount = double.tryParse(_amount.text.replaceAll(',', ''));
    if (amount == null || amount < 1 || amount > 50000) {
      setState(() => _error = 'Enter an amount between SLE 1 and SLE 50,000.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final inputs = '$amount|$_provider|${_phone.text.trim()}';
      if (_keyFor != null && _keyFor != inputs) _key = const Uuid().v4();
      _keyFor = inputs;
      final s = await _repo.startTopup(
          amount: amount,
          provider: _provider,
          phone: _phone.text,
          idempotencyKey: _key);
      if (!mounted) return;
      setState(() {
        _state = s;
        _busy = false;
      });
      if (s.status == 'failed') return;
      _poll?.cancel();
      _polls = 0;
      _poll = Timer.periodic(const Duration(seconds: 5), (_) => _check());
    } catch (e) {
      if (mounted)
        setState(() {
          _busy = false;
          _error = friendlyError(e);
        });
    }
  }

  Future<void> _check() async {
    final s = _state;
    if (s == null || s.isDone) return;
    if (++_polls > 400) {
      _poll?.cancel();
      return;
    } // ~33 minutes
    try {
      final next = await _repo.checkTopup(s.id);
      if (!mounted) return;
      setState(() => _state = next);
      if (next.isDone) {
        _poll?.cancel();
        WalletBalanceNotifier.current?.refresh();
      }
    } catch (_) {/* keep waiting; the webhook may still credit it */}
  }

  Future<void> _dial(String ussd) async {
    final uri = Uri(scheme: 'tel', path: ussd.replaceAll('#', '%23'));
    if (!await launchUrl(uri)) {
      await Clipboard.setData(ClipboardData(text: ussd));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Code copied. Open your phone app and dial it.')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _state;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
              child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                      color: SaloneColors.border,
                      borderRadius: BorderRadius.circular(2)))),
          const SizedBox(height: 14),
          Text(s == null ? 'Top up your wallet' : 'Approve on your phone',
              style:
                  const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
          const SizedBox(height: 14),
          if (s == null) ..._form() else ..._progress(s),
        ],
      ),
    );
  }

  List<Widget> _form() => [
        TextField(
          controller: _amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
              labelText: 'Amount (SLE)', prefixText: 'SLE '),
        ),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [
          for (final v in [50, 100, 200, 500, 1000])
            ActionChip(
                label: Text('$v'),
                onPressed: () => setState(() => _amount.text = '$v')),
        ]),
        const SizedBox(height: 14),
        _ProviderChoice(
            value: _provider, onChanged: (v) => setState(() => _provider = v)),
        const SizedBox(height: 14),
        TextField(
          controller: _phone,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(
            labelText: 'Paying number (optional)',
            hintText: '076 123 456',
            helperText:
                'If you enter a number, only that number can pay this top-up.',
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 10),
          Text(_error!,
              style: const TextStyle(
                  color: SaloneColors.error, fontWeight: FontWeight.w600)),
        ],
        const SizedBox(height: 18),
        SizedBox(
          height: 52,
          child: ElevatedButton(
            onPressed: _busy ? null : _start,
            child: _busy
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                        strokeWidth: 2.4, color: Colors.white))
                : const Text('Continue'),
          ),
        ),
        const SizedBox(height: 8),
        const Text(
            'You will get a USSD code to dial. Nothing is charged until you approve with your PIN.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: SaloneColors.textSecondary)),
      ];

  List<Widget> _progress(TopupState s) {
    if (s.status == 'succeeded') {
      return [
        const Icon(Icons.check_circle_rounded,
            color: SaloneColors.success, size: 64),
        const SizedBox(height: 8),
        Text('${sle(s.amount)} added to your wallet',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        const SizedBox(height: 18),
        SizedBox(
            height: 52,
            child: ElevatedButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Done'))),
      ];
    }
    if (s.status == 'failed' || s.status == 'expired') {
      return [
        const Icon(Icons.error_outline_rounded,
            color: SaloneColors.error, size: 56),
        const SizedBox(height: 8),
        Text(
            s.failureReason ??
                s.message ??
                'The top-up was not completed. No money was taken.',
            textAlign: TextAlign.center),
        const SizedBox(height: 18),
        SizedBox(
          height: 52,
          child: ElevatedButton(
            onPressed: () => setState(() {
              _state = null;
              _key = const Uuid().v4();
              _keyFor = null;
            }),
            child: const Text('Try again'),
          ),
        ),
      ];
    }
    return [
      Text('Top-up of ${sle(s.amount)}',
          textAlign: TextAlign.center,
          style: const TextStyle(fontWeight: FontWeight.w600)),
      const SizedBox(height: 12),
      if (s.ussdCode != null) ...[
        const Text('Dial this code and approve with your PIN:',
            textAlign: TextAlign.center),
        const SizedBox(height: 10),
        SelectableText(s.ussdCode!,
            textAlign: TextAlign.center,
            style: const TextStyle(
                fontSize: 30,
                fontWeight: FontWeight.w900,
                letterSpacing: 1.5,
                color: SaloneColors.primary)),
        const SizedBox(height: 12),
        SizedBox(
          height: 52,
          child: ElevatedButton.icon(
              onPressed: () => _dial(s.ussdCode!),
              icon: const Icon(Icons.call_rounded),
              label: const Text('Dial now')),
        ),
      ] else
        Text(s.message ?? 'Preparing your payment…',
            textAlign: TextAlign.center),
      const SizedBox(height: 16),
      const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2)),
        SizedBox(width: 10),
        Text('Waiting for your approval…'),
      ]),
      const SizedBox(height: 12),
      TextButton(
          onPressed: _check, child: const Text('I have approved — check now')),
      const Text(
          'You can close this; your wallet updates automatically and you will get a notification.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, color: SaloneColors.textSecondary)),
    ];
  }
}

/// Withdraw wallet money to mobile money (reviewed by SaloneMarket).
Future<bool?> showWithdrawSheet(BuildContext context, double balance) =>
    showSaloneSheet<bool>(context, _WithdrawSheet(balance: balance));

class _WithdrawSheet extends StatefulWidget {
  const _WithdrawSheet({required this.balance});
  final double balance;
  @override
  State<_WithdrawSheet> createState() => _WithdrawSheetState();
}

class _WithdrawSheetState extends State<_WithdrawSheet> {
  final _amount = TextEditingController();
  final _phone = TextEditingController();
  String _provider = 'orange_money';
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final amount = double.tryParse(_amount.text.replaceAll(',', ''));
    if (amount == null || amount <= 0) {
      setState(() => _error = 'Enter an amount.');
      return;
    }
    final minimum = await PlatformSettings.number(
        PlatformSettings.minCustomerWithdrawal, 10);
    if (!mounted) return;
    if (amount < minimum) {
      setState(() => _error = 'The smallest withdrawal is ${sleMin(minimum)}.');
      return;
    }
    if (amount > widget.balance) {
      setState(() => _error = 'You only have ${sle(widget.balance)}.');
      return;
    }
    if (_phone.text.trim().isEmpty) {
      setState(() => _error = 'Enter the number to receive the money.');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Confirm withdrawal'),
        content: Text('Send ${sle(amount)} to ${_phone.text.trim()} '
            '(${_provider == 'orange_money' ? 'Orange Money' : 'Africell Money'})?\n\n'
            'The money leaves your wallet now. If it can\'t be sent, it comes back.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel')),
          ElevatedButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Withdraw')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await WalletRepository().requestWithdrawal(
          amount: amount, provider: _provider, phone: _phone.text.trim());
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted)
        setState(() {
          _busy = false;
          _error = friendlyError(e);
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Withdraw to mobile money',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text('Available: ${sle(widget.balance)}',
              style: const TextStyle(color: SaloneColors.textSecondary)),
          const SizedBox(height: 14),
          TextField(
              controller: _amount,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                  labelText: 'Amount (SLE)', prefixText: 'SLE ')),
          const SizedBox(height: 14),
          _ProviderChoice(
              value: _provider,
              onChanged: (v) => setState(() => _provider = v)),
          const SizedBox(height: 14),
          TextField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                  labelText: 'Receiving number', hintText: '076 123 456')),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!,
                style: const TextStyle(
                    color: SaloneColors.error, fontWeight: FontWeight.w600)),
          ],
          const SizedBox(height: 18),
          SizedBox(
              height: 52,
              child: ElevatedButton(
                  onPressed: _busy ? null : _submit,
                  child: const Text('Request withdrawal'))),
          const SizedBox(height: 8),
          const Text(
              'Withdrawals are checked by SaloneMarket and usually sent within 24 hours. Limit SLE 20,000 a day.',
              textAlign: TextAlign.center,
              style:
                  TextStyle(fontSize: 12, color: SaloneColors.textSecondary)),
        ],
      ),
    );
  }
}

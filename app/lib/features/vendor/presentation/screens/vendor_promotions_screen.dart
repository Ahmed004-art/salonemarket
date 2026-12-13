import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../wallet/data/wallet_repository.dart';
import '../../../wallet/presentation/wallet_widgets.dart';

/// Shop promo codes: create, pause, edit, delete. Discounts come out of the
/// shop's earnings; the 5% fee is charged on the discounted price.
class VendorPromotionsScreen extends StatefulWidget {
  const VendorPromotionsScreen({super.key});
  @override
  State<VendorPromotionsScreen> createState() => _VendorPromotionsScreenState();
}

class _VendorPromotionsScreenState extends State<VendorPromotionsScreen> {
  final _repo = WalletRepository();
  late Future<List<Promotion>> _future = _repo.getMyPromotions();

  void _reload() => setState(() => _future = _repo.getMyPromotions());

  Future<void> _edit([Promotion? p]) async {
    final saved = await showSaloneSheet<bool>(context, _PromoForm(existing: p));
    if (saved == true) _reload();
  }

  Future<void> _toggle(Promotion p) async {
    try {
      await _repo.savePromotion(
        id: p.id,
        code: p.code,
        description: p.description,
        discountType: p.discountType,
        discountValue: p.discountValue,
        minOrder: p.minOrder,
        maxDiscount: p.maxDiscount,
        startsAt: p.startsAt,
        expiresAt: p.expiresAt,
        usageLimit: p.usageLimit,
        perCustomerLimit: p.perCustomerLimit,
        isActive: !p.isActive,
      );
      _reload();
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
  }

  Future<void> _delete(Promotion p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Delete ${p.code}?'),
        content: const Text(
            'Customers can no longer use it. Orders that already used it are not affected.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Delete',
                  style: TextStyle(color: SaloneColors.error))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _repo.deletePromotion(p.id);
      _reload();
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).padding.bottom;
    return Scaffold(
      appBar: AppBar(title: const Text('Promo codes')),
      floatingActionButton: Padding(
        padding: EdgeInsets.only(bottom: bottom > 0 ? 4 : 0),
        child: FloatingActionButton.extended(
            onPressed: () => _edit(),
            icon: const Icon(Icons.add),
            label: const Text('New code')),
      ),
      body: FutureBuilder<List<Promotion>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done)
            return const Center(child: CircularProgressIndicator());
          if (snap.hasError)
            return Center(child: Text(friendlyError(snap.error!)));
          final promos = snap.data!;
          return RefreshIndicator(
            onRefresh: () async => _reload(),
            child: ListView(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 96 + bottom),
              children: [
                const Text(
                  'Discounts are paid by your shop. The SaloneMarket fee (5%) is charged on the price the customer actually pays.',
                  style: TextStyle(
                      color: SaloneColors.textSecondary, fontSize: 12.5),
                ),
                const SizedBox(height: 12),
                if (promos.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 48),
                    child: Text('No promo codes yet.',
                        textAlign: TextAlign.center),
                  ),
                for (final p in promos) _tile(p),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _tile(Promotion p) {
    final (String state, Color color) = p.isExpired
        ? ('Expired', SaloneColors.textSecondary)
        : p.isUsedUp
            ? ('Used up', SaloneColors.textSecondary)
            : !p.isActive
                ? ('Paused', SaloneColors.warning)
                : p.isScheduled
                    ? (
                        'Starts ${DateFormat('d MMM').format(p.startsAt)}',
                        SaloneColors.info
                      )
                    : ('Active', SaloneColors.success);
    final df = DateFormat('d MMM yyyy');
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Text(p.code,
                  style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1)),
              const SizedBox(width: 8),
              Chip(
                  label: Text(state),
                  labelStyle: TextStyle(
                      color: color, fontWeight: FontWeight.w700, fontSize: 12),
                  visualDensity: VisualDensity.compact,
                  side: BorderSide(color: color)),
              const Spacer(),
              PopupMenuButton<String>(
                onSelected: (v) => v == 'edit'
                    ? _edit(p)
                    : v == 'toggle'
                        ? _toggle(p)
                        : _delete(p),
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'edit', child: Text('Edit')),
                  PopupMenuItem(
                      value: 'toggle',
                      child: Text(p.isActive ? 'Pause' : 'Resume')),
                  const PopupMenuItem(value: 'delete', child: Text('Delete')),
                ],
              ),
            ]),
            Text(
                '${p.label}${p.maxDiscount != null ? ' (max ${sle(p.maxDiscount!)})' : ''}'
                '${p.minOrder > 0 ? ' · min order ${sle(p.minOrder)}' : ''}'),
            const SizedBox(height: 4),
            Text(
              'Used ${p.usedCount}${p.usageLimit != null ? ' of ${p.usageLimit}' : ''} times · '
              '${p.perCustomerLimit} per customer · '
              '${p.expiresAt != null ? 'until ${df.format(p.expiresAt!)}' : 'no end date'}',
              style: const TextStyle(
                  color: SaloneColors.textSecondary, fontSize: 12.5),
            ),
            if (p.description != null && p.description!.isNotEmpty)
              Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(p.description!,
                      style: const TextStyle(fontSize: 12.5))),
          ],
        ),
      ),
    );
  }
}

class _PromoForm extends StatefulWidget {
  const _PromoForm({this.existing});
  final Promotion? existing;
  @override
  State<_PromoForm> createState() => _PromoFormState();
}

class _PromoFormState extends State<_PromoForm> {
  late final _code = TextEditingController(text: widget.existing?.code);
  late final _desc = TextEditingController(text: widget.existing?.description);
  late final _value =
      TextEditingController(text: widget.existing?.discountValue.toString());
  late final _min = TextEditingController(
      text: (widget.existing?.minOrder ?? 0) > 0
          ? widget.existing!.minOrder.toString()
          : '');
  late final _max =
      TextEditingController(text: widget.existing?.maxDiscount?.toString());
  late final _limit =
      TextEditingController(text: widget.existing?.usageLimit?.toString());
  late final _perCustomer =
      TextEditingController(text: '${widget.existing?.perCustomerLimit ?? 1}');
  late String _type = widget.existing?.discountType ?? 'percentage';
  late DateTime _start = widget.existing?.startsAt ?? DateTime.now();
  late DateTime? _end = widget.existing?.expiresAt ??
      DateTime.now().add(const Duration(days: 14));
  bool _busy = false;
  String? _error;

  Future<void> _pickDate(bool isStart) async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      firstDate: isStart ? now.subtract(const Duration(days: 1)) : now,
      lastDate: now.add(const Duration(days: 365)),
      initialDate: isStart
          ? (_start.isBefore(now) ? now : _start)
          : (_end ?? now.add(const Duration(days: 7))),
    );
    if (d == null) return;
    setState(() {
      if (isStart) {
        _start = DateTime(d.year, d.month, d.day);
      } else {
        _end = DateTime(d.year, d.month, d.day, 23, 59);
      }
    });
  }

  Future<void> _save() async {
    final value = double.tryParse(_value.text);
    if (value == null || value <= 0) {
      setState(() => _error = 'Enter the discount.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await WalletRepository().savePromotion(
        id: widget.existing?.id,
        code: _code.text,
        description: _desc.text.trim().isEmpty ? null : _desc.text.trim(),
        discountType: _type,
        discountValue: value,
        minOrder: double.tryParse(_min.text) ?? 0,
        maxDiscount: _type == 'percentage' ? double.tryParse(_max.text) : null,
        startsAt: _start,
        expiresAt: _end,
        usageLimit: int.tryParse(_limit.text),
        perCustomerLimit: int.tryParse(_perCustomer.text) ?? 1,
        isActive: widget.existing?.isActive ?? true,
      );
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
    final df = DateFormat('d MMM yyyy');
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
              widget.existing == null
                  ? 'New promo code'
                  : 'Edit ${widget.existing!.code}',
              style:
                  const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
          const SizedBox(height: 14),
          TextField(
              controller: _code,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                  labelText: 'Code', hintText: 'e.g. RICE10')),
          const SizedBox(height: 10),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'percentage', label: Text('% off')),
              ButtonSegment(value: 'fixed_amount', label: Text('SLE off')),
            ],
            selected: {_type},
            onSelectionChanged: (s) => setState(() => _type = s.first),
          ),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
                child: TextField(
                    controller: _value,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                        labelText: _type == 'percentage'
                            ? 'Percent (max 90)'
                            : 'Amount (SLE)'))),
            if (_type == 'percentage') ...[
              const SizedBox(width: 10),
              Expanded(
                  child: TextField(
                      controller: _max,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                          labelText: 'Max discount (optional)'))),
            ],
          ]),
          const SizedBox(height: 10),
          TextField(
              controller: _min,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                  labelText: 'Minimum spend at your shop (optional)')),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
                child: TextField(
                    controller: _limit,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                        labelText: 'Total uses (optional)'))),
            const SizedBox(width: 10),
            Expanded(
                child: TextField(
                    controller: _perCustomer,
                    keyboardType: TextInputType.number,
                    decoration:
                        const InputDecoration(labelText: 'Uses per customer'))),
          ]),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
                child: OutlinedButton(
                    onPressed: () => _pickDate(true),
                    child: Text('Starts ${df.format(_start)}'))),
            const SizedBox(width: 10),
            Expanded(
                child: OutlinedButton(
                    onPressed: () => _pickDate(false),
                    child: Text(_end == null
                        ? 'No end date'
                        : 'Ends ${df.format(_end!)}'))),
          ]),
          const SizedBox(height: 10),
          TextField(
              controller: _desc,
              decoration: const InputDecoration(
                  labelText: 'Note for yourself (optional)')),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!,
                style: const TextStyle(
                    color: SaloneColors.error, fontWeight: FontWeight.w600)),
          ],
          const SizedBox(height: 16),
          SizedBox(
              height: 52,
              child: ElevatedButton(
                  onPressed: _busy ? null : _save, child: const Text('Save'))),
        ],
      ),
    );
  }
}

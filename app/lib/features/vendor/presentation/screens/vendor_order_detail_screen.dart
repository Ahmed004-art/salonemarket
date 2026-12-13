import '../../../chat/presentation/open_chat.dart';
import '../../../../core/constants/app_constants.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/widgets/user_avatar.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_theme.dart';
import '../../data/models/vendor_order_model.dart';
import '../../../delivery/data/live_share_service.dart';
import '../../../wallet/data/wallet_repository.dart';
import '../controllers/vendor_notifier.dart';

class VendorOrderDetailScreen extends StatefulWidget {
  const VendorOrderDetailScreen({super.key, required this.vendorOrderId});

  final String vendorOrderId;

  @override
  State<VendorOrderDetailScreen> createState() =>
      _VendorOrderDetailScreenState();
}

class _VendorOrderDetailScreenState extends State<VendorOrderDetailScreen> {
  final _currency = NumberFormat.currency(symbol: 'SLE ', decimalDigits: 2);
  bool _isUpdating = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<VendorNotifier>().loadOrderDetail(widget.vendorOrderId);
    });
  }

  Future<void> _advanceStatus(String newStatus) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Confirm Status Update'),
        content: Text(
            'Update order fulfillment status to "${newStatus.replaceAll('_', ' ')}"?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
                backgroundColor: SaloneMarketTheme.primary),
            child: const Text('Update'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _isUpdating = true);
    final notifier = context.read<VendorNotifier>();
    final success =
        await notifier.updateOrderStatus(widget.vendorOrderId, newStatus);
    setState(() => _isUpdating = false);

    if (mounted) {
      if (success && newStatus == 'shipped') {
        final share = await showDialog<bool>(
          context: context,
          builder: (d) => AlertDialog(
            icon: const Icon(Icons.delivery_dining_rounded, size: 40),
            title: const Text('Share your live location?'),
            content: const Text(
                'The customer will see you on a map until you enter their delivery code. '
                'Sharing stops by itself when the order is delivered.'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(d, false),
                  child: const Text('Not now')),
              ElevatedButton(
                  onPressed: () => Navigator.pop(d, true),
                  child: const Text('Share location')),
            ],
          ),
        );
        if (share == true && mounted) {
          final err =
              await LiveShareService.instance.start(widget.vendorOrderId);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(err ?? 'Sharing your location with the customer.'),
              backgroundColor: err == null ? null : Colors.red,
            ));
          }
        }
      } else if (success) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Order status updated to $newStatus')),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(notifier.errorMessage ?? 'Update failed'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final notifier = context.watch<VendorNotifier>();
    final order = notifier.currentOrder;
    final isLoading = notifier.isLoading && order == null;

    if (isLoading) {
      return Scaffold(
        backgroundColor: SaloneMarketTheme.background,
        appBar: AppBar(title: const Text('Order Details')),
        body: const Center(
            child: CircularProgressIndicator(color: SaloneMarketTheme.primary)),
      );
    }

    if (order == null) {
      return Scaffold(
        backgroundColor: SaloneMarketTheme.background,
        appBar: AppBar(title: const Text('Order Details')),
        body: const Center(child: Text('Order not found')),
      );
    }

    final nextStatuses = order.allowableNextStatuses;

    return Scaffold(
      backgroundColor: SaloneMarketTheme.background,
      appBar: AppBar(
        title: Text(
            'Order #${order.customerOrderId.substring(0, 8).toUpperCase()}'),
        backgroundColor: SaloneMarketTheme.surface,
        elevation: 0,
        actions: [
          IconButton(
            tooltip: 'Chat with customer',
            icon: const Icon(Icons.forum_rounded),
            onPressed: () => openOrderChat(context, order.id),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Status Summary Card
            _buildStatusHeader(context, order),
            const SizedBox(height: AppSpacing.md),

            // Customer & Delivery Details
            _buildCustomerCard(context, order),
            const SizedBox(height: AppSpacing.md),

            // Order Items
            _buildItemsCard(context, order),
            const SizedBox(height: AppSpacing.md),

            // Payout Summary
            _buildFinancialCard(context, order),
            const SizedBox(height: AppSpacing.md),

            // Delivery code, cancellation and refund requests
            if (order.isEscrowOpen)
              _EscrowActions(
                order: order,
                onChanged: () => context
                    .read<VendorNotifier>()
                    .loadOrderDetail(widget.vendorOrderId),
              ),
            const SizedBox(height: AppSpacing.xl),

            // Status Actions (If allowed)
            if (nextStatuses.isNotEmpty) ...[
              const Text(
                'Fulfillment Actions',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: nextStatuses.map((st) {
                  if (st == 'cancelled') {
                    return OutlinedButton.icon(
                      onPressed: _isUpdating ? null : () => _advanceStatus(st),
                      icon:
                          const Icon(Icons.cancel_outlined, color: Colors.red),
                      label: const Text('Cancel Order',
                          style: TextStyle(color: Colors.red)),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: Colors.red),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 12),
                      ),
                    );
                  }
                  return ElevatedButton.icon(
                    onPressed: _isUpdating ? null : () => _advanceStatus(st),
                    icon: const Icon(Icons.arrow_forward),
                    label: Text(_actionLabelForStatus(st)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: SaloneMarketTheme.primary,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 12),
                    ),
                  );
                }).toList(),
              ),
            ] else if (!order.isPaid) ...[
              Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: Colors.amber.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.amber.shade300),
                ),
                child: Row(
                  children: [
                    Icon(Icons.lock, color: Colors.amber.shade900),
                    const SizedBox(width: AppSpacing.sm),
                    const Expanded(
                      child: Text(
                        'This order is awaiting customer payment. Vendors cannot advance fulfillment status until payment is confirmed.',
                        style: TextStyle(fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildStatusHeader(BuildContext context, VendorOrder order) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: SaloneMarketTheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('Fulfillment Status:',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              _buildBadge(order.status, isFulfillment: true),
            ],
          ),
          const Divider(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('Payment Status:',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              _buildBadge(order.paymentStatus, isFulfillment: false),
            ],
          ),
        ],
      ),
    );
  }

  String _actionLabelForStatus(String status) {
    switch (status) {
      case 'processing':
        return 'Start preparing';
      case 'ready_for_pickup':
        return 'Mark as packed';
      case 'shipped':
        return 'Out for delivery';
      default:
        return 'Mark as ${status.replaceAll("_", " ").toUpperCase()}';
    }
  }

  Future<void> _callCustomer(String phone) async {
    final clean = phone.replaceAll(RegExp(r'[^0-9+]'), '');
    final uri = Uri(scheme: 'tel', path: clean);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open dialer for $phone')),
      );
    }
  }

  Widget _buildCustomerCard(BuildContext context, VendorOrder order) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: SaloneMarketTheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('Customer & Delivery',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              Row(mainAxisSize: MainAxisSize.min, children: [
                if (order.customerLat != null)
                  IconButton(
                    tooltip: 'Navigate',
                    onPressed: () => launchUrl(
                      Uri.parse(
                          'https://www.google.com/maps/dir/?api=1&destination=${order.customerLat},${order.customerLng}'),
                      mode: LaunchMode.externalApplication,
                    ),
                    icon: const Icon(Icons.navigation_rounded,
                        color: SaloneMarketTheme.primary),
                  ),
                IconButton(
                  tooltip: 'Chat',
                  onPressed: () => openOrderChat(context, order.id),
                  icon: const Icon(Icons.forum_rounded,
                      color: SaloneMarketTheme.primary),
                ),
                if (order.customerPhone != null &&
                    order.customerPhone!.trim().isNotEmpty)
                  TextButton.icon(
                    onPressed: () => _callCustomer(order.customerPhone!),
                    icon: const Icon(Icons.call_outlined, size: 18),
                    label: const Text('Call'),
                  ),
              ]),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              UserAvatar(
                  name: order.customerName,
                  imageUrl: order.customerAvatarUrl,
                  size: 46),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  order.customerName ?? 'Shopper',
                  style: const TextStyle(
                      fontWeight: FontWeight.w700, fontSize: 15),
                ),
              ),
            ],
          ),
          if (order.customerId.isNotEmpty)
            _CustomerSummaryLine(customerId: order.customerId),
          const SizedBox(height: 10),
          if (order.customerPhone != null)
            Text('Phone: ${order.customerPhone}'),
          if (order.customerPhone == null && order.paymentStatus != 'paid')
            const Text(
              'Phone and delivery address appear once the customer has paid.',
              style: TextStyle(color: Colors.grey, fontSize: 12.5),
            ),
          if (order.shippingAddress != null)
            Text('Address: ${order.shippingAddress}'),
          if (order.notes != null)
            Text('Notes: ${order.notes}',
                style: const TextStyle(color: Colors.grey)),
        ],
      ),
    );
  }

  Widget _buildItemsCard(BuildContext context, VendorOrder order) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: SaloneMarketTheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Ordered Items',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          const SizedBox(height: 8),
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: order.items.length,
            separatorBuilder: (_, __) => const Divider(),
            itemBuilder: (context, index) {
              final item = order.items[index];
              return ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(item.productName,
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text(
                    'Qty: ${item.quantity} × ${_currency.format(item.unitPrice)}'),
                trailing: Text(_currency.format(item.lineTotal),
                    style: const TextStyle(fontWeight: FontWeight.bold)),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildFinancialCard(BuildContext context, VendorOrder order) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: SaloneMarketTheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('Subtotal'),
              Text(_currency.format(order.subtotal)),
            ],
          ),
          const SizedBox(height: 4),
          if (order.discountAmount > 0) ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Promo discount (included above)'),
                Text(_currency.format(order.discountAmount),
                    style: const TextStyle(color: Colors.grey)),
              ],
            ),
            const SizedBox(height: 4),
          ],
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('SaloneMarket fee (5%)'),
              Text('- ${_currency.format(order.commissionAmount)}',
                  style: const TextStyle(color: Colors.red)),
            ],
          ),
          const Divider(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                  order.escrowStatus == 'released' ||
                          order.status == 'delivered'
                      ? 'Added to your balance'
                      : 'You receive on delivery',
                  style: const TextStyle(
                      fontWeight: FontWeight.bold, fontSize: 16)),
              Text(
                _currency.format(order.vendorPayout),
                style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 18,
                    color: SaloneMarketTheme.primary),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBadge(String val, {required bool isFulfillment}) {
    Color bg = Colors.grey.shade100;
    Color fg = Colors.grey.shade800;
    if (val == 'paid' || val == 'delivered') {
      bg = Colors.green.shade50;
      fg = Colors.green.shade800;
    } else if (val == 'processing' || val == 'confirmed') {
      bg = Colors.blue.shade50;
      fg = Colors.blue.shade800;
    } else if (val == 'shipped') {
      bg = Colors.purple.shade50;
      fg = Colors.purple.shade800;
    } else if (val == 'cancelled' || val == 'failed') {
      bg = Colors.red.shade50;
      fg = Colors.red.shade800;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration:
          BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
      child: Text(
        val.replaceAll('_', ' ').toUpperCase(),
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: fg),
      ),
    );
  }
}

/// Delivery-code entry, cancellation and customer refund requests for a paid order.
class _EscrowActions extends StatefulWidget {
  const _EscrowActions({required this.order, required this.onChanged});
  final VendorOrder order;
  final VoidCallback onChanged;
  @override
  State<_EscrowActions> createState() => _EscrowActionsState();
}

class _EscrowActionsState extends State<_EscrowActions> {
  final _repo = WalletRepository();
  RefundCase? _openCase;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _loadCase();
  }

  @override
  void didUpdateWidget(covariant _EscrowActions old) {
    super.didUpdateWidget(old);
    _loadCase();
  }

  Future<void> _loadCase() async {
    try {
      final cases = await _repo.getRefundCases(
          vendorOrderId: widget.order.id, openOnly: true);
      if (mounted)
        setState(() => _openCase = cases.isEmpty ? null : cases.first);
    } catch (_) {}
  }

  void _toast(String m, {bool error = false}) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(m), backgroundColor: error ? Colors.red : null));

  Future<void> _run(Future<void> Function() f) async {
    setState(() => _busy = true);
    try {
      await f();
    } catch (e) {
      _toast(friendlyError(e), error: true);
    }
    if (mounted) setState(() => _busy = false);
    widget.onChanged();
    _loadCase();
  }

  Future<String?> _ask(String title, String hint, {String action = 'Confirm'}) {
    final c = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(title),
        content: TextField(
            controller: c,
            maxLines: 3,
            decoration: InputDecoration(hintText: hint)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d), child: const Text('Back')),
          ElevatedButton(
              onPressed: () => Navigator.pop(
                  d, c.text.trim().isEmpty ? null : c.text.trim()),
              child: Text(action)),
        ],
      ),
    );
  }

  Future<void> _enterCode() async {
    final legacy = widget.order.escrowStatus == 'legacy';
    final c = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(legacy ? 'Confirm delivery' : 'Enter delivery code'),
        content: legacy
            ? const Text(
                'This order was paid before delivery codes. Confirm only if the customer has received the items.')
            : Column(mainAxisSize: MainAxisSize.min, children: [
                const Text(
                    'Ask the customer for their 6-digit code after they have checked the items.'),
                const SizedBox(height: 12),
                TextField(
                  controller: c,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 28,
                      letterSpacing: 8,
                      fontWeight: FontWeight.w800),
                  decoration: const InputDecoration(
                      counterText: '', hintText: '000000'),
                ),
              ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          ElevatedButton(
              onPressed: () =>
                  Navigator.pop(d, legacy ? 'legacy' : c.text.trim()),
              child: const Text('Confirm')),
        ],
      ),
    );
    if (code == null || code.isEmpty) return;
    await _run(() async {
      final r =
          await _repo.confirmDelivery(widget.order.id, legacy ? '' : code);
      if (r['success'] == true) {
        if (LiveShareService.instance.activeOrder.value == widget.order.id)
          await LiveShareService.instance.stop();
        _toast(
            'Delivered. ${NumberFormat.currency(symbol: 'SLE ', decimalDigits: 2).format((r['net'] as num?) ?? widget.order.vendorPayout)} added to your balance.');
      } else {
        _toast(r['message']?.toString() ?? 'Wrong code', error: true);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final o = widget.order;
    final money = NumberFormat.currency(symbol: 'SLE ', decimalDigits: 2);
    final c = _openCase;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: SaloneMarketTheme.surface,
        borderRadius: BorderRadius.circular(12),
        border:
            Border.all(color: SaloneMarketTheme.primary.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            const Icon(Icons.lock_clock_rounded,
                color: SaloneMarketTheme.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                o.escrowStatus == 'legacy'
                    ? 'Paid before delivery codes. Confirm delivery when done.'
                    : 'The customer paid ${money.format(o.subtotal)}. SaloneMarket holds it and adds '
                        '${money.format(o.vendorPayout)} to your balance when you enter their delivery code.',
                style: const TextStyle(fontSize: 13, height: 1.35),
              ),
            ),
          ]),
          if (c != null &&
              c.openedBy == 'customer' &&
              c.status == 'pending') ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                  color: Colors.orange.shade50,
                  borderRadius: BorderRadius.circular(10)),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text('The customer wants to cancel',
                        style: TextStyle(fontWeight: FontWeight.w800)),
                    Text('"${c.reason}"'),
                    const SizedBox(height: 8),
                    Row(children: [
                      Expanded(
                        child: ElevatedButton(
                          onPressed: _busy
                              ? null
                              : () => _run(() async {
                                    await _repo.respondRefund(c.id, true, null);
                                    _toast(
                                        'Cancelled and refunded. Do not deliver this order.');
                                  }),
                          child: const Text('Accept & refund'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _busy
                              ? null
                              : () async {
                                  final note = await _ask(
                                      'Decline cancellation',
                                      'Why? SaloneMarket will review it.',
                                      action: 'Decline');
                                  if (note != null)
                                    await _run(() =>
                                        _repo.respondRefund(c.id, false, note));
                                },
                          child: const Text('Decline'),
                        ),
                      ),
                    ]),
                  ]),
            ),
          ] else if (c != null) ...[
            const SizedBox(height: 12),
            Text(
                c.kind == 'dispute'
                    ? 'You reported a problem. SaloneMarket is reviewing it.'
                    : 'SaloneMarket is reviewing a cancellation request on this order.',
                style: const TextStyle(
                    fontWeight: FontWeight.w700, color: Colors.orange)),
          ],
          if (o.status == 'shipped') ...[
            const SizedBox(height: 12),
            ValueListenableBuilder<String?>(
              valueListenable: LiveShareService.instance.activeOrder,
              builder: (context, active, _) {
                final sharing = active == o.id;
                return Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: (sharing ? Colors.green : Colors.blueGrey).shade50,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(children: [
                    Icon(
                        sharing
                            ? Icons.share_location_rounded
                            : Icons.location_off_outlined,
                        color:
                            sharing ? Colors.green.shade700 : Colors.blueGrey),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        sharing
                            ? 'Customer can see you on the map'
                            : 'Live location is off',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    ValueListenableBuilder<bool>(
                      valueListenable: LiveShareService.instance.starting,
                      builder: (context, starting, _) => starting
                          ? const Padding(
                              padding: EdgeInsets.all(12),
                              child: SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2.4)),
                            )
                          : FilledButton.tonal(
                              onPressed: () async {
                                if (sharing) {
                                  await LiveShareService.instance.stop();
                                } else {
                                  final err = await LiveShareService.instance
                                      .start(o.id);
                                  _toast(
                                      err ??
                                          'Sharing started. The customer can now see you.',
                                      error: err != null);
                                }
                              },
                              child: Text(sharing ? 'Stop' : 'Share'),
                            ),
                    ),
                  ]),
                );
              },
            ),
          ],
          const SizedBox(height: 12),
          if (c == null &&
              (o.status == 'shipped' || o.escrowStatus == 'legacy'))
            SizedBox(
              height: 52,
              child: ElevatedButton.icon(
                onPressed: _busy ? null : _enterCode,
                icon: const Icon(Icons.pin_rounded),
                label: Text(o.escrowStatus == 'legacy'
                    ? 'Confirm delivered'
                    : 'Enter delivery code'),
              ),
            ),
          if (o.status != 'shipped' && o.escrowStatus == 'held')
            const Text(
                'Tap "Out for delivery" when you leave. You will then enter the customer\'s code at the door.',
                style: TextStyle(fontSize: 12.5, color: Colors.grey)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            if (o.escrowStatus == 'held')
              TextButton.icon(
                onPressed: _busy
                    ? null
                    : () async {
                        final reason = await _ask('Cancel and refund customer',
                            'Tell the customer why (e.g. out of stock)',
                            action: 'Cancel order');
                        if (reason != null) {
                          await _run(() async {
                            await _repo.vendorCancel(o.id, reason);
                            if (LiveShareService.instance.activeOrder.value ==
                                o.id) await LiveShareService.instance.stop();
                            if (context.mounted) {
                              await showDialog<void>(
                                context: context,
                                builder: (d) => AlertDialog(
                                  icon: const Icon(Icons.check_circle_rounded,
                                      color: Colors.green, size: 44),
                                  title: const Text('Order cancelled'),
                                  content: const Text(
                                      "The customer has been refunded to their wallet and notified. Do not deliver this order."),
                                  actions: [
                                    ElevatedButton(
                                        onPressed: () => Navigator.pop(d),
                                        child: const Text('OK'))
                                  ],
                                ),
                              );
                            }
                            _toast(
                                'Order cancelled. The customer was refunded.');
                          });
                        }
                      },
                icon: const Icon(Icons.cancel_outlined, color: Colors.red),
                label: const Text('Cancel & refund',
                    style: TextStyle(color: Colors.red)),
              ),
            if (o.status == 'shipped' && o.escrowStatus == 'held' && c == null)
              TextButton.icon(
                onPressed: _busy
                    ? null
                    : () async {
                        final reason = await _ask('Report a delivery problem',
                            'e.g. Customer received the items but won\'t share the code');
                        if (reason != null)
                          await _run(() async {
                            await _repo.openDispute(o.id, reason);
                            _toast('Reported. SaloneMarket will review it.');
                          });
                      },
                icon: const Icon(Icons.flag_outlined),
                label: const Text('Report a problem'),
              ),
          ]),
        ],
      ),
    );
  }
}

/// "Member since … · 3 orders with you · 2 delivered" for the shop.
class _CustomerSummaryLine extends StatelessWidget {
  const _CustomerSummaryLine({required this.customerId});
  final String customerId;

  @override
  Widget build(BuildContext context) {
    if (!AppConstants.isSupabaseConfigured) return const SizedBox.shrink();
    return FutureBuilder<dynamic>(
      future: Supabase.instance.client.rpc('vendor_customer_summary',
          params: {'p_customer_id': customerId}),
      builder: (context, s) {
        if (!s.hasData || s.data is! Map) return const SizedBox.shrink();
        final m = Map<String, dynamic>.from(s.data as Map);
        final since = DateTime.tryParse('${m['member_since']}');
        final parts = <String>[
          if (since != null)
            'Member since ${DateFormat('MMM yyyy').format(since)}',
          '${m['orders_with_you']} order${m['orders_with_you'] == 1 ? '' : 's'} with you',
          '${m['delivered_overall']} delivered on SaloneMarket',
          if (((m['cancelled_with_you'] as num?) ?? 0) > 0)
            '${m['cancelled_with_you']} cancelled with you',
        ];
        return Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(parts.join(' · '),
              style: const TextStyle(fontSize: 12.5, color: Colors.grey)),
        );
      },
    );
  }
}

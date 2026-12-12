import '../../../wallet/presentation/wallet_balance_notifier.dart';
import '../../../marketplace/presentation/widgets/rate_order_sheet.dart';
import '../../../marketplace/data/repositories/reviews_repository.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../marketplace/presentation/widgets/product_review_dialog.dart';
import '../../../payment/data/repositories/payment_repository.dart';
import '../../data/models/customer_order_model.dart';
import '../../data/repositories/customer_orders_repository.dart';
import '../../../../core/utils/contact_links.dart';
import '../../../wallet/data/wallet_repository.dart';
import '../../../wallet/presentation/wallet_widgets.dart';

/// Screen displaying full details for a customer order, items, addresses, and receipts.
class CustomerOrderDetailScreen extends StatefulWidget {
  const CustomerOrderDetailScreen({
    super.key,
    required this.orderId,
    this.repository,
    this.paymentRepository,
  });

  final String orderId;
  final CustomerOrdersRepository? repository;
  final PaymentRepository? paymentRepository;

  @override
  State<CustomerOrderDetailScreen> createState() =>
      _CustomerOrderDetailScreenState();
}

class _CustomerOrderDetailScreenState extends State<CustomerOrderDetailScreen> {
  late final CustomerOrdersRepository _repository;
  late final PaymentRepository _paymentRepository;
  CustomerOrder? _order;
  bool _isLoading = true;
  bool _isMutating = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _repository = widget.repository ?? CustomerOrdersRepository();
    _paymentRepository = widget.paymentRepository ?? PaymentRepository();
    _loadOrder();
  }

  @override
  void didUpdateWidget(covariant CustomerOrderDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.orderId != widget.orderId) {
      _loadOrder();
    }
  }

  Future<void> _loadOrder() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final order = await _repository.getOrderById(widget.orderId);

    if (!mounted) return;

    if (order != null) {
      setState(() {
        _order = order;
        _isLoading = false;
      });
      // After a delivery, invite (once per session) a shop rating and reviews.
      if (order.vendorOrders.any((v) => v.status == 'delivered')) {
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (mounted && await maybePromptRating(context, order.id) && mounted) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Thanks for your rating!')));
          }
        });
      }
    } else {
      setState(() {
        _errorMessage = 'Could not load order details.';
        _isLoading = false;
      });
    }
  }

  Future<void> _handleCheckPaymentStatus() async {
    if (_isMutating) return;
    setState(() => _isMutating = true);
    final result = await _paymentRepository.checkOrderPaymentStatus(
      customerOrderId: widget.orderId,
    );
    await _loadOrder();
    if (!mounted) return;
    setState(() => _isMutating = false);

    if (result != null && result.isSuccess) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Payment confirmed!'),
          backgroundColor: Colors.green,
        ),
      );
    } else if (result?.paymentStatus == 'failed') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(result?.failureReason ?? 'Payment failed. You can retry now.'),
          backgroundColor: SaloneMarketTheme.error,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Still awaiting mobile money confirmation.'),
        ),
      );
    }
  }

  Future<void> _handleCancelOrder() async {
    if (_isMutating || _order == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel Unpaid Order?'),
        content: const Text(
          'This will cancel the unpaid order and release reserved stock. '
          'Financial attempt records remain preserved for auditing.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep Order'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: SaloneMarketTheme.error,
              foregroundColor: Colors.white,
            ),
            child: const Text('Cancel Order'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _isMutating = true);
    final res = await _repository.cancelUnpaidOrder(widget.orderId);
    await _loadOrder();
    if (!mounted) return;
    setState(() => _isMutating = false);

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          res['success'] == true
              ? 'Order cancelled and stock released.'
              : (res['error']?.toString() ?? 'Could not cancel order.'),
        ),
        backgroundColor:
            res['success'] == true ? SaloneMarketTheme.primary : SaloneMarketTheme.error,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: SaloneMarketTheme.background,
      appBar: AppBar(
        title: Text(
          'Order Details',
          style: GoogleFonts.plusJakartaSans(
            fontWeight: FontWeight.w700,
            fontSize: 18,
          ),
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _errorMessage != null
              ? _buildErrorView()
              : _order == null
                  ? const Center(child: Text('Order not found'))
                  : _buildContent(context, _order!),
    );
  }

  Widget _buildErrorView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline, size: 48, color: SaloneMarketTheme.error),
            const SizedBox(height: AppSpacing.sm),
            Text(
              _errorMessage ?? 'An error occurred',
              style: GoogleFonts.dmSans(color: SaloneMarketTheme.textSecondary),
            ),
            const SizedBox(height: AppSpacing.md),
            ElevatedButton(
              onPressed: _loadOrder,
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContent(BuildContext context, CustomerOrder order) {
    final shortId = order.id.length > 8 ? order.id.substring(0, 8).toUpperCase() : order.id;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Card
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: SaloneMarketTheme.border),
            ),
            color: SaloneMarketTheme.surface,
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Order #$shortId',
                        style: GoogleFonts.plusJakartaSans(
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                        ),
                      ),
                      Text(
                        order.formattedDate,
                        style: GoogleFonts.dmSans(
                          fontSize: 12,
                          color: SaloneMarketTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Wrap(
                    spacing: AppSpacing.xs,
                    runSpacing: AppSpacing.xs,
                    children: [
                      _buildStatusBadge(
                        order.isPaid
                            ? 'Payment: Paid'
                            : order.isPaymentFailed
                                ? 'Payment: Failed'
                                : order.isPaymentProcessing
                                    ? 'Payment: Processing'
                                    : 'Payment: ${order.paymentStatus}',
                        isPositive: order.isPaid,
                        isError: order.isPaymentFailed,
                      ),
                      _buildStatusBadge(
                        'Order: ${order.status.replaceAll('_', ' ')}',
                        isPositive: order.isFulfilled || order.status == 'confirmed',
                        isError: order.isCancelled,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),

          // Wallet orders: one card per shop with protection status and code
          if (order.vendorOrders.any((v) => v.escrowStatus != 'none')) ...[
            if (order.vendorOrders.any((v) => v.isProtected)) ...[
              const MoneyProtectedNote(compact: true),
              const SizedBox(height: AppSpacing.sm),
            ],
            for (final vo in order.vendorOrders) _ShopOrderCard(vo: vo, onChanged: _loadOrder),
            const SizedBox(height: AppSpacing.md),
          ],

          // Payment Recovery / Processing / Cancellation Banner
          if (order.canRetryPayment) ...[
            Card(
              elevation: 0,
              color: Colors.red.shade50,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: Colors.red.shade200),
              ),
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      order.isPaymentFailed ? 'Payment Failed' : 'Payment Required',
                      style: GoogleFonts.plusJakartaSans(
                        fontWeight: FontWeight.w700,
                        color: Colors.red.shade900,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      order.latestFailureReason ??
                          'Your payment could not be completed. Please ensure your mobile money wallet has sufficient funds and retry.',
                      style: GoogleFonts.dmSans(
                        fontSize: 13,
                        color: Colors.red.shade800,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Row(
                      children: [
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: _isMutating
                                ? null
                                : () async {
                                    await context.push(
                                      Routes.orderConfirmation
                                          .replaceFirst(':orderId', order.id),
                                    );
                                    if (mounted) _loadOrder();
                                  },
                            icon: const Icon(Icons.refresh, size: 18),
                            label: Text(
                              order.isPaymentFailed ? 'Retry Payment' : 'Pay Now',
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: SaloneMarketTheme.primary,
                              foregroundColor: Colors.white,
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _isMutating ? null : _handleCancelOrder,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: SaloneMarketTheme.error,
                              side: const BorderSide(color: SaloneMarketTheme.error),
                            ),
                            child: const Text('Cancel Order'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
          ] else if (order.isPaymentProcessing) ...[
            Card(
              elevation: 0,
              color: Colors.amber.shade50,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: Colors.amber.shade300),
              ),
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Awaiting Mobile Money Confirmation',
                      style: GoogleFonts.plusJakartaSans(
                        fontWeight: FontWeight.w700,
                        color: Colors.amber.shade900,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Your payment is still processing. To prevent duplicate charges, retrying or cancelling is disabled until confirmation finishes.',
                      style: GoogleFonts.dmSans(
                        fontSize: 13,
                        color: Colors.amber.shade900,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: _isMutating ? null : _handleCheckPaymentStatus,
                        icon: _isMutating
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.sync, size: 18),
                        label: const Text('Check Payment Status'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
          ] else if (order.isCancelled) ...[
            Card(
              elevation: 0,
              color: Colors.grey.shade100,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: const BorderSide(color: SaloneMarketTheme.border),
              ),
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Text(
                  'Order Cancelled: ${order.cancellationReason ?? 'Cancelled'}',
                  style: GoogleFonts.dmSans(
                    fontSize: 13,
                    color: SaloneMarketTheme.textSecondary,
                  ),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
          ],

          // Action Buttons: Track Order & Receipt (when paid/confirmed)
          if (order.isPaid) ...[
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      context.push(
                        Routes.orderTracking.replaceFirst(':orderId', order.id),
                        extra: order,
                      );
                    },
                    icon: const Icon(Icons.local_shipping_outlined, size: 18),
                    label: const Text('Track Order'),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () {
                      context.push(Routes.receipt.replaceFirst(':orderId', order.id));
                    },
                    icon: const Icon(Icons.receipt_outlined, size: 18),
                    label: const Text('View Receipt'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: SaloneMarketTheme.primary,
                      foregroundColor: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
          ],

          // Items Section
          Text(
            'Items (${order.items.length})',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: SaloneMarketTheme.border),
            ),
            color: SaloneMarketTheme.surface,
            child: ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: order.items.length,
              separatorBuilder: (_, __) =>
                  const Divider(height: 1, color: SaloneMarketTheme.border),
              itemBuilder: (context, index) {
                final item = order.items[index];
                return ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                    vertical: AppSpacing.xs,
                  ),
                  title: Text(
                    item.productName,
                    style: GoogleFonts.plusJakartaSans(
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                  subtitle: Text(
                    '${item.quantity} x ${item.formattedPrice}',
                    style: GoogleFonts.dmSans(
                      fontSize: 12,
                      color: SaloneMarketTheme.textSecondary,
                    ),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        item.formattedTotal,
                        style: GoogleFonts.plusJakartaSans(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                        ),
                      ),
                      if (order.isPaid && item.productId != null) ...[
                        const SizedBox(width: AppSpacing.xs),
                        IconButton(
                          icon: const Icon(Icons.star_outline, color: SaloneMarketTheme.accent),
                          tooltip: 'Review Product',
                          onPressed: () {
                            showDialog(
                              context: context,
                              builder: (_) => ProductReviewDialog(
                                productId: item.productId!,
                                productName: item.productName,
                              ),
                            );
                          },
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: AppSpacing.lg),

          // Delivery Address
          if (order.shippingAddress != null) ...[
            Text(
              'Delivery Address',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: const BorderSide(color: SaloneMarketTheme.border),
              ),
              color: SaloneMarketTheme.surface,
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      (order.shippingAddress!['full_name'] ?? order.shippingAddress!['recipient_name'])?.toString() ?? 'Customer',
                      style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [order.shippingAddress!['address_line_1'], order.shippingAddress!['address_line_2']]
                          .where((v) => v != null && v.toString().trim().isNotEmpty)
                          .join(', '),
                      style: GoogleFonts.dmSans(fontSize: 13),
                    ),
                    Text(
                      [order.shippingAddress!['city'], order.shippingAddress!['district'] ?? order.shippingAddress!['region']]
                          .where((v) => v != null && v.toString().trim().isNotEmpty)
                          .join(', '),
                      style: GoogleFonts.dmSans(fontSize: 13, color: SaloneMarketTheme.textSecondary),
                    ),
                    if (order.shippingAddress!['phone'] != null)
                      Text(
                        'Phone: ${order.shippingAddress!['phone']}',
                        style: GoogleFonts.dmSans(fontSize: 13, color: SaloneMarketTheme.textSecondary),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
          ],

          // Order Summary
          Text(
            'Order Summary',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: SaloneMarketTheme.border),
            ),
            color: SaloneMarketTheme.surface,
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                children: [
                  _buildSummaryRow('Subtotal', order.formattedSubtotal),
                  const SizedBox(height: 8),
                  _buildSummaryRow('Delivery Fee', order.formattedDeliveryFee),
                  if (order.platformFee > 0) ...[
                    const SizedBox(height: 8),
                    _buildSummaryRow('Platform Fee', 'SLE ${order.platformFee.toStringAsFixed(2)}'),
                  ],
                  const Divider(height: 24, color: SaloneMarketTheme.border),
                  _buildSummaryRow(
                    'Total',
                    order.formattedTotal,
                    isTotal: true,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => context.push(
                '${Routes.feedback}?orderId=${order.id}',
              ),
              icon: const Icon(Icons.support_agent_outlined, size: 19),
              label: const Text('Need help with this order?'),
            ),
          ),
          const SizedBox(height: AppSpacing.xl),
        ],
      ),
    );
  }

  Widget _buildSummaryRow(String label, String value, {bool isTotal = false}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: isTotal
              ? GoogleFonts.plusJakartaSans(
                  fontWeight: FontWeight.w700,
                  fontSize: 16,
                )
              : GoogleFonts.dmSans(
                  fontSize: 14,
                  color: SaloneMarketTheme.textSecondary,
                ),
        ),
        Text(
          value,
          style: isTotal
              ? GoogleFonts.plusJakartaSans(
                  fontWeight: FontWeight.w700,
                  fontSize: 16,
                  color: SaloneMarketTheme.primary,
                )
              : GoogleFonts.dmSans(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
        ),
      ],
    );
  }

  Widget _buildStatusBadge(
    String text, {
    bool isPositive = false,
    bool isError = false,
  }) {
    final bg = isError
        ? Colors.red.shade50
        : isPositive
            ? Colors.green.shade50
            : Colors.blue.shade50;
    final fg = isError
        ? Colors.red.shade800
        : isPositive
            ? Colors.green.shade800
            : Colors.blue.shade800;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: GoogleFonts.dmSans(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
    );
  }
}

/// One shop's part of an order: protection status, delivery code and cancel.
class _ShopOrderCard extends StatefulWidget {
  const _ShopOrderCard({required this.vo, required this.onChanged});
  final CustomerVendorOrder vo;
  final VoidCallback onChanged;
  @override
  State<_ShopOrderCard> createState() => _ShopOrderCardState();
}

class _ShopOrderCardState extends State<_ShopOrderCard> {
  final _repo = WalletRepository();
  String? _code;
  bool _busy = false;
  RefundCase? _case;

  @override
  void initState() {
    super.initState();
    if (widget.vo.isProtected) {
      _repo.getRefundCases(vendorOrderId: widget.vo.id, openOnly: true).then((c) {
        if (mounted && c.isNotEmpty) setState(() => _case = c.first);
      }).catchError((_) {});
    }
  }

  Future<void> _showCode() async {
    final code = await _repo.getDeliveryCode(widget.vo.id);
    if (mounted) setState(() => _code = code ?? '');
  }

  Future<void> _cancel() async {
    final instant = widget.vo.canCancelInstantly;
    final c = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(instant ? 'Cancel and get a refund?' : 'Ask to cancel?'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(instant
              ? '${sle(widget.vo.subtotal)} goes back to your wallet straight away.'
              : 'This order is already on its way, so the shop must agree. If they decline, SaloneMarket decides within 48 hours. Your money stays protected meanwhile.'),
          const SizedBox(height: 10),
          TextField(controller: c, decoration: const InputDecoration(hintText: 'Reason (e.g. ordered by mistake)')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Keep order')),
          ElevatedButton(onPressed: () => Navigator.pop(d, c.text.trim().isEmpty ? null : c.text.trim()),
              child: Text(instant ? 'Cancel & refund' : 'Send request')),
        ],
      ),
    );
    if (reason == null) return;
    setState(() => _busy = true);
    try {
      final r = await _repo.cancelVendorOrder(widget.vo.id, reason);
      WalletBalanceNotifier.current?.refresh();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(r['mode'] == 'instant'
              ? 'Cancelled. ${sle(widget.vo.subtotal)} is back in your wallet.'
              : (r['message']?.toString() ?? 'Request sent to the shop.')),
        ));
      }
      widget.onChanged();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyError(e)), backgroundColor: Colors.red));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final vo = widget.vo;
    final (String state, Color color) = switch (vo.escrowStatus) {
      'held' => ('Protected: held until you get your items', SaloneColors.success),
      'released' => ('Delivered: shop paid', SaloneColors.textSecondary),
      'refunded' => ('Cancelled: refunded to your wallet', SaloneColors.warning),
      _ => (vo.status.replaceAll('_', ' '), SaloneColors.textSecondary),
    };
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: const BorderSide(color: SaloneMarketTheme.border)),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Expanded(child: Text(vo.shopName ?? 'Shop', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
              Text(sle(vo.subtotal), style: const TextStyle(fontWeight: FontWeight.w800)),
            ]),
            const SizedBox(height: 4),
            Text(state, style: TextStyle(color: color, fontWeight: FontWeight.w600, fontSize: 12.5)),
            if (vo.discountAmount > 0)
              Text('Promo saved you ${sle(vo.discountAmount)}', style: const TextStyle(fontSize: 12, color: SaloneColors.success)),
            if (vo.escrowStatus == 'refunded' && vo.cancellationReason != null)
              Text(vo.cancellationReason!, style: const TextStyle(fontSize: 12, color: SaloneColors.textSecondary)),
            if (_case != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  _case!.status == 'pending' ? 'Cancellation requested: waiting for the shop.' : 'SaloneMarket is reviewing this order.',
                  style: const TextStyle(fontWeight: FontWeight.w700, color: SaloneColors.warning),
                ),
              ),
            if (vo.isProtected) ...[
              const SizedBox(height: 12),
              if (_code == null)
                OutlinedButton.icon(onPressed: _showCode, icon: const Icon(Icons.pin_rounded), label: const Text('Show delivery code'))
              else
                Column(children: [
                  Text(_code!.length == 6 ? '${_code!.substring(0, 3)} ${_code!.substring(3)}' : '—',
                      style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w900, letterSpacing: 6, color: SaloneColors.primary)),
                  const Text('Give this to the rider only after checking your items.', style: TextStyle(fontSize: 12)),
                ]),
            ],
            const SizedBox(height: 6),
            Wrap(spacing: 4, children: [
              if (vo.shopPhone != null && vo.shopPhone!.trim().isNotEmpty)
                TextButton.icon(
                  onPressed: () => openWhatsApp(context, vo.shopPhone!,
                      'Hello ${vo.shopName ?? ''}, I am asking about my SaloneMarket order #${vo.id.substring(0, 8).toUpperCase()}.'),
                  icon: const Icon(Icons.chat_rounded, color: Color(0xFF25D366)),
                  label: const Text('WhatsApp shop'),
                ),
              if (vo.status == 'delivered')
                TextButton.icon(
                  onPressed: () async {
                    final pending = (await ReviewsRepository().pendingReviews()).where((p) => p.vendorOrderId == vo.id);
                    if (!context.mounted) return;
                    if (pending.isEmpty) {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('You have already rated this order. Thank you!')));
                    } else {
                      await showRateOrderSheet(context, pending.first);
                    }
                  },
                  icon: const Icon(Icons.star_rate_rounded, color: SaloneColors.gold),
                  label: const Text('Rate & review'),
                ),
              if (vo.status == 'shipped')
                TextButton.icon(
                  onPressed: () => context.push(Routes.liveTracking.replaceFirst(':vendorOrderId', vo.id)),
                  icon: const Icon(Icons.delivery_dining_rounded),
                  label: const Text('Track rider'),
                ),
              if (vo.isProtected && _case == null)
                TextButton.icon(
                  onPressed: _busy ? null : _cancel,
                  icon: const Icon(Icons.cancel_outlined, color: Colors.red),
                  label: Text(vo.canCancelInstantly ? 'Cancel & refund' : 'Ask to cancel', style: const TextStyle(color: Colors.red)),
                ),
            ]),
          ],
        ),
      ),
    );
  }
}

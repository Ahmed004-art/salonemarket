import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/salone_states.dart';
import '../../data/models/customer_order_model.dart';
import '../controllers/customer_orders_notifier.dart';

/// Screen listing customer order history with filters, separate payment/fulfillment
/// indicators, and safe payment recovery / cancellation actions.
class CustomerOrdersScreen extends StatefulWidget {
  const CustomerOrdersScreen({super.key});

  @override
  State<CustomerOrdersScreen> createState() => _CustomerOrdersScreenState();
}

class _CustomerOrdersScreenState extends State<CustomerOrdersScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<CustomerOrdersNotifier>().loadOrders();
    });
  }

  Future<void> _confirmCancel(
    BuildContext context,
    CustomerOrder order,
    CustomerOrdersNotifier notifier,
  ) async {
    final shortId =
        order.id.length > 8 ? order.id.substring(0, 8).toUpperCase() : order.id;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel Unpaid Order?'),
        content: Text(
          'Order #$shortId will be cancelled and reserved items will be released. '
          'Your past payment attempt records remain preserved for auditing.',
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
    final ok = await notifier.cancelOrder(order.id);
    if (!mounted) return;
    ScaffoldMessenger.of(this.context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Order #$shortId cancelled.'
              : (notifier.errorMessage ?? 'Unable to cancel order.'),
        ),
        backgroundColor: ok ? SaloneMarketTheme.primary : SaloneMarketTheme.error,
      ),
    );
  }

  Future<void> _confirmArchive(
    BuildContext context,
    CustomerOrder order,
    CustomerOrdersNotifier notifier,
  ) async {
    final shortId =
        order.id.length > 8 ? order.id.substring(0, 8).toUpperCase() : order.id;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hide Order from List?'),
        content: Text(
          'Order #$shortId will be hidden from your My Orders view. '
          'Financial transaction records are preserved for auditing.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: SaloneMarketTheme.primary,
              foregroundColor: Colors.white,
            ),
            child: const Text('Hide Order'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    final ok = await notifier.archiveOrder(order.id);
    if (!mounted) return;
    ScaffoldMessenger.of(this.context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Order #$shortId hidden from list.'
              : (notifier.errorMessage ?? 'Could not hide order.'),
        ),
      ),
    );
  }

  Future<void> _confirmClearCancelled(CustomerOrdersNotifier notifier, int count) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Clear cancelled orders?'),
        content: Text(
          'Remove ${count == 1 ? 'this order' : 'these $count orders'} from your list. '
          'Refunds already in your wallet are not affected, and receipts stay on record.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Keep')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Clear all')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final n = await notifier.clearCancelledOrders();
    messenger.showSnackBar(SnackBar(
      content: Text(n == null
          ? (notifier.errorMessage ?? 'Could not clear your orders.')
          : n == 0
              ? 'Nothing to clear.'
              : 'Cleared $n cancelled ${n == 1 ? 'order' : 'orders'}.'),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final notifier = context.watch<CustomerOrdersNotifier>();
    final orders = notifier.orders;
    final isLoading = notifier.isLoading;

    return Scaffold(
      backgroundColor: SaloneMarketTheme.background,
      appBar: AppBar(
        title: Text(
          'My Orders',
          style: GoogleFonts.plusJakartaSans(
            fontWeight: FontWeight.w700,
            fontSize: 18,
          ),
        ),
      ),
      body: Column(
        children: [
          _buildFilterTabs(context, notifier.currentFilter),
          if (notifier.currentFilter == 'cancelled' && orders.isNotEmpty)
            _ClearCancelledBar(
              busy: notifier.isMutating,
              onClear: () => _confirmClearCancelled(notifier, orders.length),
            ),
          Expanded(
            child: isLoading && orders.isEmpty
                ? const SaloneListSkeleton(itemCount: 5)
                : RefreshIndicator(
                    onRefresh: () => notifier.loadOrders(),
                    color: SaloneMarketTheme.primary,
                    child: orders.isEmpty
                        ? _buildEmptyState()
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(AppSpacing.lg,
                                AppSpacing.md, AppSpacing.lg, AppSpacing.xxl),
                            itemCount: orders.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: AppSpacing.md),
                            itemBuilder: (context, index) {
                              return _buildOrderCard(
                                context,
                                orders[index],
                                notifier,
                              );
                            },
                          ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterTabs(BuildContext context, String currentFilter) {
    final filters = [
      {'id': 'active', 'label': 'Active'},
      {'id': 'completed', 'label': 'Completed'},
      {'id': 'cancelled', 'label': 'Cancelled'},
    ];

    return Container(
      color: SaloneMarketTheme.surface,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.xs,
        AppSpacing.md,
        AppSpacing.sm,
      ),
      child: Row(
        children: filters.map((f) {
          final isSelected = currentFilter == f['id'];
          return Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2.0),
              child: ChoiceChip(
                label: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    f['label']!,
                    style: GoogleFonts.dmSans(
                      fontSize: 12,
                      fontWeight:
                          isSelected ? FontWeight.w600 : FontWeight.w400,
                      color: isSelected
                          ? Colors.white
                          : SaloneMarketTheme.textPrimary,
                    ),
                  ),
                ),
                selected: isSelected,
                selectedColor: SaloneMarketTheme.primary,
                backgroundColor: SaloneColors.background,
                side: BorderSide(
                  color: isSelected ? SaloneColors.primary : SaloneColors.border,
                ),
                showCheckmark: false,
                onSelected: (_) {
                  context.read<CustomerOrdersNotifier>().setFilter(f['id']!);
                },
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildOrderCard(
    BuildContext context,
    CustomerOrder order,
    CustomerOrdersNotifier notifier,
  ) {
    final orderId = order.id;
    final shortId =
        orderId.length > 8 ? orderId.substring(0, 8).toUpperCase() : orderId;

    return Container(
      decoration: BoxDecoration(
        color: SaloneColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: Border.all(
          color: order.isPaymentFailed
              ? Colors.red.shade200
              : SaloneColors.border.withValues(alpha: 0.7),
        ),
        boxShadow: AppShadows.card,
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.xl),
        onTap: () async {
          await context.push(
            Routes.orderDetail.replaceFirst(':orderId', orderId),
          );
          if (mounted) {
            notifier.loadOrders();
          }
        },
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header: Order ID & Date
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    margin: const EdgeInsets.only(right: 10),
                    decoration: BoxDecoration(
                      color: SaloneColors.primaryTint,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: const Icon(Icons.shopping_bag_outlined,
                        size: 19, color: SaloneColors.primary),
                  ),
                  Expanded(
                    child: Text(
                      'Order #$shortId',
                      style: GoogleFonts.plusJakartaSans(
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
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

              // Status Badges (Payment & Fulfillment distinct)
              Wrap(
                spacing: AppSpacing.xs,
                runSpacing: AppSpacing.xs,
                children: [
                  _buildPaymentBadge(order.paymentStatus),
                  _buildFulfillmentBadge(
                    order.status,
                    paymentStatus: order.paymentStatus,
                  ),
                ],
              ),

              if (order.canRetryPayment &&
                  order.latestFailureReason != null &&
                  order.latestFailureReason!.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.sm),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(AppSpacing.xs),
                  decoration: BoxDecoration(
                    color: Colors.red.shade50,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    order.latestFailureReason!,
                    style: GoogleFonts.dmSans(
                      fontSize: 11,
                      color: Colors.red.shade800,
                    ),
                  ),
                ),
              ] else if (order.isPaymentProcessing) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  'Awaiting mobile money confirmation. Tap Check Status to verify.',
                  style: GoogleFonts.dmSans(
                    fontSize: 11,
                    color: Colors.amber.shade900,
                  ),
                ),
              ],

              const Divider(height: 20, color: SaloneMarketTheme.border),

              // Items summary and Total
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      '${order.items.length} item(s)',
                      style: GoogleFonts.dmSans(
                        fontSize: 13,
                        color: SaloneMarketTheme.textSecondary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Text(
                    order.formattedTotal,
                    style: GoogleFonts.manrope(
                      fontWeight: FontWeight.w800,
                      fontSize: 16,
                      color: SaloneColors.textPrimary,
                    ),
                  ),
                ],
              ),

              // Contextual Action Bar
              if (order.canRetryPayment ||
                  order.isPaymentProcessing ||
                  order.canHideFromHistory) ...[
                const SizedBox(height: AppSpacing.sm),
                Wrap(
                  spacing: AppSpacing.xs,
                  runSpacing: AppSpacing.xs,
                  children: [
                    if (order.canRetryPayment) ...[
                      ElevatedButton.icon(
                        onPressed: notifier.isMutating
                            ? null
                            : () async {
                                await context.push(
                                  Routes.orderConfirmation
                                      .replaceFirst(':orderId', orderId),
                                );
                                if (mounted) {
                                  notifier.loadOrders();
                                }
                              },
                        icon: const Icon(Icons.refresh, size: 16),
                        label: Text(
                          order.isPaymentFailed ? 'Retry Payment' : 'Pay Now',
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: SaloneMarketTheme.primary,
                          foregroundColor: Colors.white,
                          minimumSize: const Size(0, 36),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                        ),
                      ),
                      OutlinedButton(
                        onPressed: notifier.isMutating
                            ? null
                            : () => _confirmCancel(context, order, notifier),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: SaloneMarketTheme.error,
                          side: const BorderSide(color: SaloneMarketTheme.error),
                          minimumSize: const Size(0, 36),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                        ),
                        child: const Text('Cancel Order'),
                      ),
                    ] else if (order.isPaymentProcessing) ...[
                      OutlinedButton.icon(
                        onPressed: () async {
                          await context.push(
                            Routes.orderConfirmation
                                .replaceFirst(':orderId', orderId),
                          );
                          if (mounted) {
                            notifier.loadOrders();
                          }
                        },
                        icon: const Icon(Icons.sync, size: 16),
                        label: const Text('Check Status'),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 36),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                        ),
                      ),
                    ] else if (order.canHideFromHistory) ...[
                      TextButton.icon(
                        onPressed: notifier.isMutating
                            ? null
                            : () => _confirmArchive(context, order, notifier),
                        icon: const Icon(Icons.visibility_off_outlined, size: 16),
                        label: const Text('Hide from List'),
                        style: TextButton.styleFrom(
                          foregroundColor: SaloneMarketTheme.textSecondary,
                          minimumSize: const Size(0, 34),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
      ),
    );
  }

  Widget _buildPaymentBadge(String status) {
    Color bg;
    Color fg;
    String label;

    switch (status) {
      case 'paid':
        bg = Colors.green.shade50;
        fg = Colors.green.shade800;
        label = 'Payment: Paid';
        break;
      case 'processing':
        bg = Colors.amber.shade50;
        fg = Colors.amber.shade900;
        label = 'Payment Processing';
        break;
      case 'failed':
        bg = Colors.red.shade50;
        fg = Colors.red.shade800;
        label = 'Payment Failed';
        break;
      case 'refunded':
        bg = Colors.purple.shade50;
        fg = Colors.purple.shade800;
        label = 'Refunded';
        break;
      default:
        bg = Colors.grey.shade100;
        fg = Colors.grey.shade700;
        label = 'Unpaid';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: GoogleFonts.dmSans(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
    );
  }

  Widget _buildFulfillmentBadge(String status, {String? paymentStatus}) {
    Color bg;
    Color fg;
    String label;

    switch (status) {
      case 'fulfilled':
        bg = Colors.green.shade50;
        fg = Colors.green.shade800;
        label = 'Delivered';
        break;
      case 'confirmed':
        bg = Colors.blue.shade50;
        fg = Colors.blue.shade800;
        label = 'Order Confirmed';
        break;
      case 'partially_fulfilled':
        bg = Colors.indigo.shade50;
        fg = Colors.indigo.shade800;
        label = 'Preparing';
        break;
      case 'cancelled':
        bg = Colors.red.shade50;
        fg = Colors.red.shade800;
        label = 'Cancelled';
        break;
      case 'pending_payment':
        if (paymentStatus == 'failed') {
          bg = Colors.grey.shade100;
          fg = Colors.grey.shade800;
          label = 'Action Required';
        } else if (paymentStatus == 'processing') {
          bg = Colors.amber.shade50;
          fg = Colors.amber.shade800;
          label = 'Awaiting Confirmation';
        } else {
          bg = Colors.grey.shade100;
          fg = Colors.grey.shade700;
          label = 'Awaiting Payment';
        }
        break;
      default:
        bg = Colors.grey.shade100;
        fg = Colors.grey.shade700;
        label = status;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: GoogleFonts.dmSans(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              Icons.receipt_long_outlined,
              size: 64,
              color: SaloneMarketTheme.textSecondary,
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              'No orders found',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'You have no orders in this status category.',
              textAlign: TextAlign.center,
              style: GoogleFonts.dmSans(
                fontSize: 13,
                color: SaloneMarketTheme.textSecondary,
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            ElevatedButton(
              onPressed: () => context.go(Routes.home),
              style: ElevatedButton.styleFrom(
                backgroundColor: SaloneMarketTheme.primary,
                foregroundColor: Colors.white,
              ),
              child: const Text('Start Shopping'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shown above the Cancelled tab's list.
class _ClearCancelledBar extends StatelessWidget {
  const _ClearCancelledBar({required this.busy, required this.onClear});
  final bool busy;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: SaloneMarketTheme.surface,
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 4, AppSpacing.sm, 4),
      child: Row(children: [
        const Expanded(
          child: Text('Cancelled and unpaid orders. Refunds are already in your wallet.',
              style: TextStyle(fontSize: 12.5, color: SaloneMarketTheme.textSecondary)),
        ),
        TextButton.icon(
          onPressed: busy ? null : onClear,
          icon: const Icon(Icons.delete_sweep_outlined, size: 18),
          label: const Text('Clear all'),
        ),
      ]),
    );
  }
}

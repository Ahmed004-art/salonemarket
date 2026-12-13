import '../../../../core/constants/app_constants.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/salone_cards.dart';
import '../controllers/vendor_notifier.dart';
import '../../../../core/widgets/notification_bell.dart';

class VendorDashboardScreen extends StatefulWidget {
  const VendorDashboardScreen({super.key});

  @override
  State<VendorDashboardScreen> createState() => _VendorDashboardScreenState();
}

class _VendorDashboardScreenState extends State<VendorDashboardScreen> {
  final _currencyFormat =
      NumberFormat.currency(symbol: 'SLE ', decimalDigits: 2);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<VendorNotifier>().loadVendorProfile();
    });
  }

  @override
  Widget build(BuildContext context) {
    final vendorNotifier = context.watch<VendorNotifier>();
    final store = vendorNotifier.vendorStore;
    final stats = vendorNotifier.dashboardStats;
    final isLoading = vendorNotifier.isLoading && stats == null;

    final scrollBody = SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. Status Banner
          _buildStatusBanner(context, vendorNotifier),
          const SizedBox(height: AppSpacing.lg),

          if (vendorNotifier.isApproved && stats != null) ...[
            if ((store?.logoUrl ?? '').isEmpty) ...[
              Card(
                color: SaloneColors.primaryTint,
                child: ListTile(
                  leading: const Icon(Icons.add_a_photo_outlined,
                      color: SaloneColors.primary),
                  title: const Text('Add your shop logo',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text(
                      'Customers trust shops with a logo, cover photo and description.'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push(Routes.vendorShopProfile),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
            ],
            if (stats.awaitingDelivery > 0) ...[
              Card(
                child: ListTile(
                  leading: const Icon(Icons.lock_clock_rounded,
                      color: SaloneColors.warning),
                  title: Text(
                      '${_currencyFormat.format(stats.awaitingDelivery)} awaiting delivery',
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text(
                      "Added to your balance when you enter each customer's delivery code."),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
            ],
            if (stats.totalProducts == 0) ...[
              _buildGettingStartedCard(context),
              const SizedBox(height: AppSpacing.lg),
            ],
            // 2. Overview Metrics Grid
            const SaloneSectionHeader(title: 'Store Overview'),
            const SizedBox(height: AppSpacing.sm),
            _buildMetricsGrid(context, stats),
            const SizedBox(height: AppSpacing.lg),

            // 3. Sales Breakdown
            const SaloneSectionHeader(title: 'Sales & Revenue'),
            const SizedBox(height: AppSpacing.sm),
            _buildSalesBreakdown(context, stats),
            const SizedBox(height: AppSpacing.lg),

            // 4. Quick Actions
            const SaloneSectionHeader(title: 'Store Management'),
            const SizedBox(height: AppSpacing.sm),
            _buildActionButtons(context),
            const SizedBox(height: AppSpacing.lg),

            // 5. Recent Orders
            SaloneSectionHeader(
              title: 'Recent Orders',
              actionLabel: 'View All',
              onAction: () => context.openRoute(Routes.vendorOrders),
            ),
            const SizedBox(height: AppSpacing.sm),
            _buildRecentOrders(context, stats),
          ] else if (vendorNotifier.isPending) ...[
            // Set up while waiting: none of this needs approval.
            const SaloneSectionHeader(title: 'Get ready while you wait'),
            const SizedBox(height: AppSpacing.sm),
            Card(
              child: Column(children: [
                ListTile(
                  leading: const Icon(Icons.add_a_photo_outlined,
                      color: SaloneColors.primary),
                  title: const Text('Add your logo and description'),
                  subtitle: const Text('Customers trust shops with a photo'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push(Routes.vendorShopProfile),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.local_shipping_outlined,
                      color: SaloneColors.primary),
                  title: const Text('Set your delivery fees'),
                  subtitle:
                      const Text('Per area, and pin your shop on the map'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push(Routes.vendorDelivery),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.account_balance_wallet_outlined,
                      color: SaloneColors.primary),
                  title: const Text('Add your payout number'),
                  subtitle: const Text('Where we send your earnings'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push(Routes.vendorPayouts),
                ),
              ]),
            ),
          ] else if (!vendorNotifier.hasStore) ...[
            _buildNoStorePrompt(context),
          ],
        ],
      ),
    );

    return Scaffold(
      backgroundColor: SaloneColors.background,
      appBar: AppBar(
        title: Text(
          store?.shopName.isNotEmpty == true
              ? store!.shopName
              : 'Vendor Portal',
          style: GoogleFonts.manrope(fontWeight: FontWeight.w700, fontSize: 18),
        ),
        backgroundColor: SaloneColors.surface,
        elevation: 0,
        actions: [
          const NotificationBell(),
          IconButton(
            tooltip: 'Account & settings',
            icon: const Icon(Icons.account_circle_outlined),
            onPressed: () => context.push(Routes.account),
          ),
        ],
      ),
      body: isLoading
          ? const Center(
              child: CircularProgressIndicator(color: SaloneColors.primary),
            )
          : kIsWeb
              ? scrollBody
              : RefreshIndicator(
                  onRefresh: () => vendorNotifier.refreshDashboard(),
                  child: scrollBody,
                ),
    );
  }

  Widget _buildStatusBanner(BuildContext context, VendorNotifier notifier) {
    if (!notifier.hasStore) {
      return Container(
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: Colors.blue.shade50,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.blue.shade200),
        ),
        child: Row(
          children: [
            Icon(Icons.storefront, color: Colors.blue.shade800, size: 32),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Finish setting up your shop',
                    style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: Colors.blue.shade900),
                  ),
                  const Text('Add your shop details to send it for approval.'),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            ElevatedButton(
              onPressed: () => context.push(Routes.vendorApplication),
              style: ElevatedButton.styleFrom(
                backgroundColor: SaloneMarketTheme.primary,
                foregroundColor: Colors.white,
                minimumSize: const Size(0, 40),
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              ),
              child: const Text('Set up'),
            ),
          ],
        ),
      );
    }

    if (notifier.isPending) {
      return Container(
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: Colors.amber.shade50,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.amber.shade300),
        ),
        child: Row(
          children: [
            Icon(Icons.hourglass_top, color: Colors.amber.shade900, size: 32),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Your shop is under review',
                    style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: Colors.amber.shade900),
                  ),
                  const Text(
                      'SaloneMarket usually reviews new shops within 24 hours. We will notify you as soon as you can start selling.'),
                ],
              ),
            ),
          ],
        ),
      );
    }

    if (notifier.isSuspended) {
      return Container(
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: Colors.red.shade50,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.red.shade300),
        ),
        child: Row(
          children: [
            Icon(Icons.block, color: Colors.red.shade800, size: 32),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Store Suspended',
                    style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: Colors.red.shade900),
                  ),
                  const Text(
                      'Your shop is suspended. Please contact SaloneMarket support.'),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final shopName = notifier.vendorStore?.shopName ?? 'Your shop';
    final keepPct =
        ((1 - (notifier.vendorStore?.commissionRate ?? 0.05)) * 100).toInt();
    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        gradient: SaloneColors.brandGradient,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        boxShadow: [
          BoxShadow(
            color: SaloneColors.primary.withValues(alpha: 0.25),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Icon(Icons.storefront_rounded,
                color: Colors.white, size: 26),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  shopName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 17,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.verified_rounded,
                            size: 15, color: Colors.white),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            'Verified shop',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 12.5,
                                color: Colors.white.withValues(alpha: 0.85)),
                          ),
                        ),
                      ],
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                      ),
                      child: Text(
                        'You keep $keepPct%',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: SaloneColors.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGettingStartedCard(BuildContext context) {
    return Material(
      color: SaloneMarketTheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
            color: SaloneMarketTheme.primary.withValues(alpha: 0.25)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Get Started with Your Store',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
            ),
            const SizedBox(height: AppSpacing.sm),
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: const Icon(Icons.add_box_outlined,
                  color: SaloneMarketTheme.primary),
              title: const Text('1. Add your first product'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push(Routes.vendorProductCreate),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: const Icon(Icons.account_balance_wallet_outlined,
                  color: SaloneMarketTheme.primary),
              title: const Text(
                  '2. Set up your Orange / AfriMoney payout account'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push(Routes.vendorPayouts),
            ),
            const ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: Icon(Icons.local_shipping_outlined, color: Colors.grey),
              title: Text('3. Fulfill paid customer orders'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMetricsGrid(BuildContext context, dynamic stats) {
    return GridView.count(
      crossAxisCount: 2,
      crossAxisSpacing: AppSpacing.md,
      mainAxisSpacing: AppSpacing.md,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      childAspectRatio: 1.25,
      children: [
        _buildMetricCard(
          title: 'Total Products',
          value: stats.totalProducts.toString(),
          subtitle: '${stats.activeProducts} Active',
          icon: Icons.inventory_2_outlined,
          color: Colors.blue,
          onTap: () => context.openRoute(Routes.vendorProducts),
        ),
        _buildMetricCard(
          title: 'Pending Orders',
          value: stats.pendingOrders.toString(),
          subtitle: 'Awaiting Action',
          icon: Icons.pending_actions_outlined,
          color: Colors.orange,
          onTap: () => context.openRoute(Routes.vendorOrders),
        ),
        _buildMetricCard(
          title: 'Completed Orders',
          value: stats.completedOrders.toString(),
          subtitle: 'Delivered',
          icon: Icons.check_circle_outline,
          color: Colors.green,
          onTap: () => context.openRoute(Routes.vendorOrders),
        ),
        _buildMetricCard(
          title: 'Earned (delivered)',
          value: _currencyFormat.format(stats.totalSales),
          subtitle: 'Available Payouts',
          icon: Icons.payments_outlined,
          color: SaloneMarketTheme.primary,
          onTap: () => context.push(Routes.vendorPayouts),
        ),
      ],
    );
  }

  Widget _buildMetricCard({
    required String title,
    required String value,
    required String subtitle,
    required IconData icon,
    required Color color,
    VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: SaloneMarketTheme.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.grey.shade200),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 4),
                Icon(icon, color: color, size: 20),
              ],
            ),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  value,
                  style: const TextStyle(
                      fontSize: 20, fontWeight: FontWeight.bold),
                  maxLines: 1,
                ),
              ),
            ),
            Text(
              subtitle,
              style: TextStyle(fontSize: 11, color: Colors.grey.shade500),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSalesBreakdown(BuildContext context, dynamic stats) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: SaloneMarketTheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Row(
        children: [
          Expanded(
              child: _buildSalesItem(
                  'Today', _currencyFormat.format(stats.todaySales))),
          Container(width: 1, height: 40, color: Colors.grey.shade200),
          Expanded(
              child: _buildSalesItem(
                  'This Week', _currencyFormat.format(stats.weekSales))),
          Container(width: 1, height: 40, color: Colors.grey.shade200),
          Expanded(
              child: _buildSalesItem(
                  'This Month', _currencyFormat.format(stats.monthSales))),
        ],
      ),
    );
  }

  Widget _buildSalesItem(String label, String amount) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
      child: Column(
        children: [
          Text(
            label,
            style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              amount,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              maxLines: 1,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionButtons(BuildContext context) {
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: ElevatedButton.icon(
                onPressed: () => context.push(Routes.vendorProductCreate),
                icon: const Icon(Icons.add_box, color: Colors.white),
                label: const Text(
                  'Add Product',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: SaloneMarketTheme.primary,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 48),
                  padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm, vertical: AppSpacing.md),
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => context.openRoute(Routes.vendorOrders),
                icon: const Icon(Icons.list_alt),
                label: const Text(
                  'Manage Orders',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 48),
                  padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm, vertical: AppSpacing.md),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: () => context.push(Routes.vendorPayouts),
            icon: const Icon(Icons.account_balance_wallet_outlined),
            label: const Text('Vendor Payouts & Balances'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 48),
              padding: const EdgeInsets.symmetric(vertical: 12),
            ),
          ),
        ),
        if (AppConstants.promoCodesEnabled) ...[
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => context.push(Routes.vendorPromotions),
              icon: const Icon(Icons.local_offer_outlined),
              label: const Text('Promo codes'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 48),
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
            ),
          ),
        ],
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: () => context.push(Routes.vendorDelivery),
            icon: const Icon(Icons.local_shipping_outlined),
            label: const Text('Delivery fees & location'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 48),
              padding: const EdgeInsets.symmetric(vertical: 12),
            ),
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: () => context.push(Routes.vendorReviews),
            icon: const Icon(Icons.star_outline_rounded),
            label: const Text('Reviews & ratings'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 48),
              padding: const EdgeInsets.symmetric(vertical: 12),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildRecentOrders(BuildContext context, dynamic stats) {
    final recent = stats.recentOrders;
    if (recent.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(AppSpacing.lg),
        decoration: BoxDecoration(
          color: SaloneMarketTheme.surface,
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Center(
          child: Text('No recent orders found.'),
        ),
      );
    }

    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: recent.length,
      separatorBuilder: (_, __) => const SizedBox(height: AppSpacing.sm),
      itemBuilder: (context, index) {
        final order = recent[index];
        return ListTile(
          tileColor: SaloneMarketTheme.surface,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          title: Text(
            'Order #${order.customerOrderId.substring(0, 8).toUpperCase()}',
            style: const TextStyle(fontWeight: FontWeight.bold),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            '${order.customerName} • ${order.itemCount} item(s)',
            style: const TextStyle(fontSize: 12),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                _currencyFormat.format(order.vendorPayout),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              _buildStatusPill(order.status),
            ],
          ),
          onTap: () => context.push('/vendor/orders/${order.id}'),
        );
      },
    );
  }

  Widget _buildStatusPill(String status) {
    Color bg;
    Color text;
    switch (status) {
      case 'confirmed':
        bg = Colors.blue.shade50;
        text = Colors.blue.shade800;
        break;
      case 'processing':
        bg = Colors.amber.shade50;
        text = Colors.amber.shade800;
        break;
      case 'shipped':
        bg = Colors.purple.shade50;
        text = Colors.purple.shade800;
        break;
      case 'delivered':
        bg = Colors.green.shade50;
        text = Colors.green.shade800;
        break;
      default:
        bg = Colors.grey.shade100;
        text = Colors.grey.shade700;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration:
          BoxDecoration(color: bg, borderRadius: BorderRadius.circular(4)),
      child: Text(
        status.toUpperCase(),
        style: TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: text),
      ),
    );
  }

  Widget _buildNoStorePrompt(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: SaloneMarketTheme.surface,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          const Icon(Icons.storefront,
              size: 48, color: SaloneMarketTheme.primary),
          const SizedBox(height: AppSpacing.md),
          const Text(
            'Your shop is not set up yet',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: AppSpacing.sm),
          const Text(
            'Add your shop name and details. SaloneMarket reviews new shops, usually within 24 hours.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: AppSpacing.md),
          ElevatedButton(
            onPressed: () => context.push(Routes.vendorApplication),
            style: ElevatedButton.styleFrom(
                backgroundColor: SaloneMarketTheme.primary),
            child: const Text('Set up my shop'),
          ),
        ],
      ),
    );
  }
}

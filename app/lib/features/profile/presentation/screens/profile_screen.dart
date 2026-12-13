import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../auth/presentation/controllers/auth_notifier.dart';
import '../../../notifications/presentation/controllers/notifications_notifier.dart';

/// Account hub: profile header, quick shortcuts, grouped settings and
/// role-based portals (vendor / admin).
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  Future<void> _confirmSignOut(BuildContext context, AuthNotifier auth) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sign out?'),
        content: const Text('Your cart stays saved on this device.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: SaloneColors.error,
              minimumSize: const Size(0, 44),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Sign Out'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await auth.signOut();
    if (context.mounted) context.go(Routes.login);
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthNotifier>();
    final profile = auth.profile;
    final isVendor = auth.isVendor;
    final isAdmin = auth.isAdmin;
    final unreadNotifications =
        context.watch<NotificationsNotifier>().unreadCount;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light
          .copyWith(statusBarColor: Colors.transparent),
      child: Scaffold(
        backgroundColor: SaloneColors.background,
        body: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(context, auth, profile?.avatarUrl, profile?.phone,
                  profile?.role ?? 'customer'),
              Transform.translate(
                offset: const Offset(0, -28),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                  child: _buildShortcuts(context, unreadNotifications,
                      isVendor: isVendor, isAdmin: isAdmin),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.xl),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!isVendor && !isAdmin) ...[
                      _sectionLabel('Shopping'),
                      _group([
                        _tile(
                            context,
                            Icons.receipt_long_outlined,
                            'My Orders',
                            'Track orders and view receipts',
                            () => context.go(Routes.orders)),
                        _tile(
                            context,
                            Icons.account_balance_wallet_outlined,
                            'My Wallet',
                            'Top up, history and withdrawals',
                            () => context.push(Routes.wallet)),
                        _tile(
                            context,
                            Icons.pin_outlined,
                            'My Delivery Codes',
                            'Show the rider once you have your items',
                            () => context.push(Routes.deliveryCodes)),
                        _tile(
                            context,
                            Icons.storefront_outlined,
                            'Browse Shops',
                            'Discover verified sellers',
                            () => context.push(Routes.vendorList)),
                        _tile(
                            context,
                            Icons.location_on_outlined,
                            'Delivery Addresses',
                            'Manage where we deliver',
                            () => context.push(Routes.addresses)),
                      ]),
                      const SizedBox(height: AppSpacing.lg),
                      _sectionLabel('Selling'),
                      _group([
                        _tile(
                            context,
                            Icons.add_business_outlined,
                            'Sell on SaloneMarket',
                            'Shops have their own account',
                            () => _explainShopAccount(context),
                            accent: SaloneColors.secondary),
                      ]),
                      const SizedBox(height: AppSpacing.lg),
                    ],
                    if (isVendor) ...[
                      _sectionLabel('My shop'),
                      _group([
                        _tile(
                            context,
                            Icons.storefront_outlined,
                            'Shop profile',
                            'Logo, cover photo and description',
                            () => context.push(Routes.vendorShopProfile),
                            accent: SaloneColors.secondary),
                        _tile(
                            context,
                            Icons.account_balance_wallet_outlined,
                            'Earnings & payouts',
                            'Balance, payout requests and receipts',
                            () => context.push(Routes.vendorPayouts)),
                        _tile(
                            context,
                            Icons.local_shipping_outlined,
                            'Delivery fees & location',
                            'Fees per area and contact number',
                            () => context.push(Routes.vendorDelivery)),
                        if (AppConstants.promoCodesEnabled)
                          _tile(
                              context,
                              Icons.local_offer_outlined,
                              'Promo codes',
                              'Discounts for your customers',
                              () => context.push(Routes.vendorPromotions)),
                        _tile(
                            context,
                            Icons.star_outline_rounded,
                            'Reviews & ratings',
                            'What customers say; reply publicly',
                            () => context.push(Routes.vendorReviews)),
                      ]),
                      const SizedBox(height: AppSpacing.lg),
                    ],
                    if (isAdmin) ...[
                      _sectionLabel('Administration'),
                      _group([
                        _tile(
                            context,
                            Icons.store_mall_directory_outlined,
                            'Shops',
                            'Approve and suspend sellers',
                            () => context.push(Routes.adminVendors),
                            accent: const Color(0xFF6366F1)),
                        _tile(
                            context,
                            Icons.inventory_2_outlined,
                            'Products',
                            'Moderate listings',
                            () => context.push(Routes.adminProducts)),
                        _tile(
                            context,
                            Icons.payments_outlined,
                            'Vendor payouts',
                            'Approve and send payouts',
                            () => context.push(Routes.adminPayouts)),
                        _tile(
                            context,
                            Icons.reviews_outlined,
                            'Reviews',
                            'Hide abusive reviews',
                            () => context.push(Routes.adminReviews)),
                        _tile(
                            context,
                            Icons.swap_horiz_rounded,
                            'Transactions',
                            'Every payment record',
                            () => context.push(Routes.adminTransactions)),
                      ]),
                      const SizedBox(height: AppSpacing.lg),
                    ],
                    _sectionLabel('Support & settings'),
                    _group([
                      _tile(
                          context,
                          Icons.support_agent_outlined,
                          'Help & Support',
                          'FAQ, disputes, refunds and your requests',
                          () => context.push(Routes.helpCenter)),
                      _tile(
                          context,
                          Icons.settings_outlined,
                          'Settings',
                          'Preferences, privacy and terms',
                          () => context.push(Routes.settings)),
                    ]),
                    const SizedBox(height: AppSpacing.xl),
                    OutlinedButton.icon(
                      onPressed: () => _confirmSignOut(context, auth),
                      icon: const Icon(Icons.logout_rounded,
                          color: SaloneColors.error),
                      label: Text(
                        'Sign Out',
                        style: GoogleFonts.inter(
                          color: SaloneColors.error,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(
                            color: SaloneColors.error.withValues(alpha: 0.4)),
                        backgroundColor: SaloneColors.surface,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Text(
                      '${AppConstants.appName} v${AppConstants.appVersion}',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.inter(
                          fontSize: 11.5, color: SaloneColors.textSecondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    AuthNotifier auth,
    String? avatarUrl,
    String? phone,
    String role,
  ) {
    final topInset = MediaQuery.paddingOf(context).top;
    final name = auth.userDisplayName;
    final hasAvatar = avatarUrl != null && avatarUrl.isNotEmpty;
    final roleLabel = switch (role) {
      'admin' => 'Administrator',
      'vendor' => 'Seller',
      _ => 'Customer',
    };

    return Container(
      padding:
          EdgeInsets.fromLTRB(AppSpacing.lg, topInset + 16, AppSpacing.lg, 52),
      decoration: const BoxDecoration(
        gradient: SaloneColors.brandGradient,
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'My Account',
                style: GoogleFonts.manrope(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
              const Spacer(),
              IconButton(
                tooltip: 'Settings',
                onPressed: () => context.push(Routes.settings),
                icon: const Icon(Icons.settings_outlined, color: Colors.white),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                      color: Colors.white.withValues(alpha: 0.6), width: 2),
                ),
                child: CircleAvatar(
                  radius: 32,
                  backgroundColor: Colors.white,
                  backgroundImage:
                      hasAvatar ? CachedNetworkImageProvider(avatarUrl) : null,
                  child: hasAvatar
                      ? null
                      : Text(
                          name.isNotEmpty ? name[0].toUpperCase() : 'U',
                          style: GoogleFonts.manrope(
                            fontSize: 26,
                            fontWeight: FontWeight.w800,
                            color: SaloneColors.primary,
                          ),
                        ),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.manrope(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    if (phone != null && phone.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        phone,
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          color: Colors.white.withValues(alpha: 0.8),
                        ),
                      ),
                    ],
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                      ),
                      child: Text(
                        roleLabel,
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Material(
                color: Colors.white.withValues(alpha: 0.16),
                shape: const CircleBorder(),
                child: IconButton(
                  tooltip: 'Edit Profile',
                  icon: const Icon(Icons.edit_outlined,
                      color: Colors.white, size: 20),
                  onPressed: () => context.push(Routes.profileEdit),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildShortcuts(BuildContext context, int unread,
      {bool isVendor = false, bool isAdmin = false}) {
    Widget item(IconData icon, String label, VoidCallback onTap,
        {int badge = 0}) {
      return Expanded(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.large),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(
              children: [
                Badge(
                  isLabelVisible: badge > 0,
                  label: Text(badge > 99 ? '99+' : '$badge'),
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: SaloneColors.primaryTint,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(icon, color: SaloneColors.primary, size: 22),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  label,
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: SaloneColors.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: SaloneColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        boxShadow: AppShadows.elevated,
      ),
      child: Row(
        children: [
          if (isVendor) ...[
            item(Icons.receipt_long_rounded, 'Orders',
                () => context.go(Routes.vendorOrders)),
            item(Icons.inventory_2_rounded, 'Products',
                () => context.go(Routes.vendorProducts)),
            item(Icons.notifications_rounded, 'Alerts',
                () => context.push(Routes.notifications),
                badge: unread),
            item(Icons.account_balance_wallet_rounded, 'Payouts',
                () => context.push(Routes.vendorPayouts)),
          ] else if (isAdmin) ...[
            item(Icons.space_dashboard_rounded, 'Dashboard',
                () => context.go(Routes.adminDashboard)),
            item(Icons.account_balance_rounded, 'Money',
                () => context.go(Routes.adminMoney)),
            item(Icons.notifications_rounded, 'Alerts',
                () => context.push(Routes.notifications),
                badge: unread),
            item(Icons.people_rounded, 'Users',
                () => context.push(Routes.adminUsers)),
          ] else ...[
            item(Icons.receipt_long_rounded, 'Orders',
                () => context.go(Routes.orders)),
            item(Icons.favorite_rounded, 'Wishlist',
                () => context.push(Routes.wishlist)),
            item(Icons.notifications_rounded, 'Alerts',
                () => context.push(Routes.notifications),
                badge: unread),
            item(Icons.shopping_bag_rounded, 'Cart',
                () => context.go(Routes.cart)),
          ],
        ],
      ),
    );
  }

  Widget _sectionLabel(String title) => Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 8),
        child: Text(
          title.toUpperCase(),
          style: GoogleFonts.inter(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.6,
            color: SaloneColors.textSecondary,
          ),
        ),
      );

  Widget _group(List<Widget> tiles) {
    final children = <Widget>[];
    for (var i = 0; i < tiles.length; i++) {
      children.add(tiles[i]);
      if (i < tiles.length - 1) {
        children.add(const Divider(height: 1, indent: 64));
      }
    }
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: SaloneColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: Border.all(color: SaloneColors.border.withValues(alpha: 0.7)),
        boxShadow: AppShadows.card,
      ),
      child: Column(children: children),
    );
  }

  /// Shops have their own account (chosen when signing up), so a customer
  /// opens a shop by creating a shop account with another email.
  Future<void> _explainShopAccount(BuildContext context) async {
    final router = GoRouter.of(context);
    final auth = context.read<AuthNotifier>();
    final go = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Open a shop'),
        content: const Text(
          'Shops use their own SaloneMarket account. Sign out, tap Create Account and choose '
          '"I want to sell". Use a different email from this customer account.',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d, false),
              child: const Text('Not now')),
          FilledButton(
              onPressed: () => Navigator.pop(d, true),
              child: const Text('Sign out & open a shop')),
        ],
      ),
    );
    if (go != true) return;
    await auth.signOut();
    router.go('${Routes.register}?as=shop');
  }

  Widget _tile(
    BuildContext context,
    IconData icon,
    String title,
    String subtitle,
    VoidCallback onTap, {
    Color accent = SaloneColors.primary,
  }) {
    return ListTile(
      onTap: onTap,
      shape: const RoundedRectangleBorder(),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      leading: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(icon, color: accent, size: 20),
      ),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right_rounded,
          color: SaloneColors.textSecondary),
    );
  }
}

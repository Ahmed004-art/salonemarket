import '../../../wallet/presentation/wallet_balance_notifier.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/salone_cards.dart';
import '../../../../core/widgets/salone_logo.dart';
import '../../../../core/widgets/salone_motion.dart';
import '../../../../core/widgets/salone_states.dart';
import '../../../auth/presentation/controllers/auth_notifier.dart';
import '../../data/models/product_model.dart';
import '../controllers/marketplace_notifier.dart';
import '../widgets/category_visuals.dart';
import '../widgets/product_card.dart';
import '../widgets/promotional_carousel.dart';
import '../widgets/shop_card.dart';
import '../../../../core/widgets/notification_bell.dart';

/// Customer home: greeting header with search, promo carousel, trust strip,
/// category shortcuts, featured products, top shops and trending items.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<MarketplaceNotifier>().loadHome();
    });
  }

  String _timeGreeting() {
    final h = DateTime.now().hour;
    if (h < 12) return 'Good morning';
    if (h < 17) return 'Good afternoon';
    return 'Good evening';
  }

  @override
  Widget build(BuildContext context) {
    final marketplace = context.watch<MarketplaceNotifier>();
    final auth = context.watch<AuthNotifier>();
    final isLoading = marketplace.isHomeLoading;
    final categories = marketplace.categories;
    final featured = marketplace.featuredProducts;
    final popular = marketplace.popularProducts;
    final shops = marketplace.topShops;

    final firstName = auth.userDisplayName.split(' ').first;
    final greeting = auth.isAuthenticated && firstName.isNotEmpty
        ? '${_timeGreeting()}, $firstName'
        : 'Welcome to SaloneMarket';

    final scrollBody = CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverToBoxAdapter(child: _buildHeader(greeting)),
        const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.lg)),
        const SliverToBoxAdapter(child: PromotionalCarousel()),
        const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.lg)),
        SliverToBoxAdapter(child: _buildTrustStrip()),
        const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.xl)),

        // Categories
        if (categories.isNotEmpty) ...[
          SliverToBoxAdapter(
            child: SaloneSectionHeader(
              title: 'Shop by Category',
              actionLabel: 'See All',
              onAction: () => context.push(Routes.categories),
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            ),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.md)),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 104,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                itemCount: categories.length,
                separatorBuilder: (_, __) => const SizedBox(width: 4),
                itemBuilder: (context, i) => CategoryTile(
                  category: categories[i],
                  onTap: () => context.push('/categories/${categories[i].id}'),
                ),
              ),
            ),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.lg)),
        ],

        // Featured products
        if (isLoading && featured.isEmpty) ...[
          const SliverToBoxAdapter(
            child: SaloneSectionHeader(
              title: 'Featured Products',
              padding: EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            ),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.md)),
          const SliverToBoxAdapter(child: SaloneProductGridSkeleton(itemCount: 4)),
        ] else if (featured.isNotEmpty) ...[
          SliverToBoxAdapter(
            child: SaloneSectionHeader(
              title: 'Featured Products',
              subtitle: 'Handpicked from verified local stores',
              actionLabel: 'Browse All',
              onAction: () => context.push(Routes.categories),
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            ),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.md)),
          _productGrid(featured.take(4).toList()),
        ],

        // Top shops
        if (shops.isNotEmpty) ...[
          const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.xl)),
          SliverToBoxAdapter(
            child: SaloneSectionHeader(
              title: 'Top Shops',
              subtitle: 'Approved sellers on SaloneMarket',
              actionLabel: 'View all',
              onAction: () => context.push(Routes.vendorList),
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            ),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.md)),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 150,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                itemCount: shops.length,
                separatorBuilder: (_, __) => const SizedBox(width: AppSpacing.md),
                itemBuilder: (context, i) => ShopCard(
                  vendor: shops[i],
                  onTap: () => context.push('/vendors/${shops[i].id}'),
                ),
              ),
            ),
          ),
        ],

        // Trending
        if (popular.isNotEmpty) ...[
          const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.xl)),
          SliverToBoxAdapter(
            child: SaloneSectionHeader(
              title: 'Trending in Sierra Leone',
              actionLabel: 'See More',
              onAction: () {
                // Open the full catalogue ranked by popularity — the same
                // order Trending uses — so users can scroll through everything.
                context.read<MarketplaceNotifier>().showAllTrending();
                context.push(Routes.categories);
              },
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            ),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.md)),
          _productGrid(popular.take(2).toList()),
        ],

        if (!isLoading && featured.isEmpty && popular.isEmpty)
          SliverToBoxAdapter(
            child: marketplace.homeError != null
                ? SaloneErrorState(
                    title: 'Could not load the marketplace',
                    error: 'Check your internet connection and try again.',
                    onRetry: () => marketplace.loadHome(forceRefresh: true),
                  )
                : SaloneEmptyState(
                    icon: Icons.storefront_outlined,
                    title: 'Explore SaloneMarket',
                    message:
                        'Connect with verified Sierra Leonean merchants, artisans, and grocers across the country.',
                    actionLabel: 'Explore Categories',
                    onAction: () => context.push(Routes.categories),
                  ),
          ),

        const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.xxl)),
      ],
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(statusBarColor: Colors.transparent),
      child: Scaffold(
        backgroundColor: SaloneColors.background,
        body: kIsWeb
            ? scrollBody
            : RefreshIndicator(
                color: SaloneColors.primary,
                backgroundColor: SaloneColors.surface,
                onRefresh: () => marketplace.loadHome(forceRefresh: true),
                child: scrollBody,
              ),
      ),
    );
  }

  Widget _buildHeader(String greeting) {
    final topInset = MediaQuery.paddingOf(context).top;
    return Container(
      padding: EdgeInsets.fromLTRB(AppSpacing.lg, topInset + 12, AppSpacing.lg, 22),
      decoration: const BoxDecoration(
        gradient: SaloneColors.brandGradient,
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const SaloneLogo(
                variant: SaloneLogoVariant.iconOnly,
                tone: SaloneLogoTone.darkBackground,
                markSize: 40,
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      greeting,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.manrope(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Icon(
                          Icons.location_on_rounded,
                          size: 13,
                          color: Colors.white.withValues(alpha: 0.8),
                        ),
                        const SizedBox(width: 3),
                        Flexible(
                          child: Text(
                            'Delivering across Freetown & Sierra Leone',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              color: Colors.white.withValues(alpha: 0.8),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              // Customers: wallet balance and wishlist. Shops/admins: neither.
              if (context.watch<AuthNotifier>().isCustomer) ...[
                const WalletBalanceChip(onDark: true),
                const SizedBox(width: 8),
                _headerIcon(
                  Icons.favorite_border_rounded,
                  'Wishlist',
                  () => context.push(Routes.wishlist),
                ),
                const SizedBox(width: 8),
              ],
              Builder(builder: (context) {
                final unread = unreadNotifications(context);
                return UnreadBadge(
                  count: unread,
                  child: _headerIcon(
                    unread > 0 ? Icons.notifications_active_rounded : Icons.notifications_none_rounded,
                    unread > 0 ? '$unread unread notifications' : 'Notifications',
                    () => context.push(Routes.notifications),
                  ),
                );
              }),
            ],
          ),
          const SizedBox(height: 18),
          Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => context.push('${Routes.search}?q='),
              child: Container(
                height: 50,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    const Icon(Icons.search_rounded, color: SaloneColors.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Search electronics, fashion, groceries...',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 14,
                          color: SaloneColors.textSecondary,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: SaloneColors.primaryTint,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        Icons.tune_rounded,
                        size: 16,
                        color: SaloneColors.primary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _headerIcon(IconData icon, String tooltip, VoidCallback onTap) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.white.withValues(alpha: 0.14),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(9),
            child: Icon(icon, color: Colors.white, size: 21),
          ),
        ),
      ),
    );
  }

  Widget _buildTrustStrip() {
    Widget item(IconData icon, String title, String sub) => Expanded(
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: SaloneColors.primaryTint,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 18, color: SaloneColors.primary),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: SaloneColors.textPrimary,
                      ),
                    ),
                    Text(
                      sub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 10.5,
                        color: SaloneColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
      child: SaloneCard(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        child: Row(
          children: [
            item(Icons.lock_rounded, 'Secure pay', 'Mobile Money'),
            item(Icons.verified_rounded, 'Verified', 'Sellers only'),
            item(Icons.local_shipping_rounded, 'Tracked', 'Every order'),
          ],
        ),
      ),
    );
  }

  Widget _productGrid(List<Product> products) {
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
      sliver: SliverGrid(
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          childAspectRatio: 0.64,
          crossAxisSpacing: AppSpacing.md,
          mainAxisSpacing: AppSpacing.md,
        ),
        delegate: SliverChildBuilderDelegate(
          (context, index) => SaloneFadeIn(
            delayMs: index * 40,
            child: ProductCard(product: products[index]),
          ),
          childCount: products.length,
        ),
      ),
    );
  }
}

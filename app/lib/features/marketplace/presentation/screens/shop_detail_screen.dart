import '../../../auth/presentation/controllers/auth_notifier.dart';
import '../../../chat/presentation/open_chat.dart';
import '../widgets/rate_order_sheet.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/salone_motion.dart';
import '../../../../core/widgets/salone_states.dart';
import '../../data/models/product_model.dart';
import '../../data/models/vendor_model.dart';
import '../../data/repositories/marketplace_repository.dart';
import '../controllers/marketplace_notifier.dart';
import '../widgets/product_card.dart';
import '../widgets/shop_card.dart';

/// Public storefront for one verified shop: profile, contact and products.
class ShopDetailScreen extends StatefulWidget {
  const ShopDetailScreen({super.key, required this.vendorId, this.repository});

  final String vendorId;
  final MarketplaceRepository? repository;

  @override
  State<ShopDetailScreen> createState() => _ShopDetailScreenState();
}

class _ShopDetailScreenState extends State<ShopDetailScreen> {
  late final MarketplaceRepository _repo;
  Vendor? _vendor;
  List<Product> _products = const [];
  bool _loading = true;
  String? _error;
  String _sort = 'newest';

  @override
  void initState() {
    super.initState();
    MarketplaceRepository? fromProvider;
    try {
      fromProvider = context.read<MarketplaceNotifier>().repository;
    } catch (_) {}
    _repo = widget.repository ?? fromProvider ?? MarketplaceRepository();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final results = await Future.wait([
      _repo.getVendorById(widget.vendorId),
      _repo.getProducts(vendorId: widget.vendorId, sortBy: _sort, limit: 60),
    ]);
    if (!mounted) return;
    final vendorResult = results[0] as MarketplaceResult<Vendor>;
    final productResult = results[1] as MarketplaceResult<List<Product>>;
    setState(() {
      _loading = false;
      if (vendorResult case MarketplaceSuccess(:final value)) {
        _vendor = value;
      } else if (vendorResult case MarketplaceFailure(:final message)) {
        _error = message;
      }
      if (productResult case MarketplaceSuccess(:final value)) {
        _products = value;
      }
    });
  }

  Future<void> _call(String phone) async {
    final ok = await launchUrl(Uri(scheme: 'tel', path: phone));
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Call $phone from your phone dialer.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _vendor == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const SaloneListSkeleton(itemCount: 5),
      );
    }
    if (_vendor == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Shop')),
        body: SaloneErrorState(
          title: 'Shop unavailable',
          error: _error ?? 'This shop could not be found.',
          onRetry: _load,
        ),
      );
    }
    final v = _vendor!;
    final isCustomer = context.watch<AuthNotifier>().isCustomer;

    return Scaffold(
      floatingActionButton: isCustomer
          ? FloatingActionButton.extended(
              onPressed: () => openShopChat(context, v.id),
              icon: const Icon(Icons.forum_rounded),
              label: const Text('Message shop'),
            )
          : null,
      body: RefreshIndicator(
        onRefresh: _load,
        child: CustomScrollView(
          slivers: [
            SliverAppBar(
              pinned: true,
              expandedHeight: 170,
              backgroundColor: SaloneColors.primary,
              foregroundColor: Colors.white,
              iconTheme: const IconThemeData(color: Colors.white),
              title: Text(
                v.shopName,
                style: GoogleFonts.manrope(
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                  fontSize: 17,
                ),
              ),
              actions: [
                IconButton(
                  tooltip: 'Share shop',
                  icon: const Icon(Icons.share_outlined, color: Colors.white),
                  onPressed: () => Share.share(
                    'Check out ${v.shopName} on SaloneMarket — verified seller in ${v.location ?? 'Sierra Leone'}.',
                  ),
                ),
              ],
              flexibleSpace: FlexibleSpaceBar(
                background: Stack(
                  fit: StackFit.expand,
                  children: [
                    const DecoratedBox(
                      decoration: BoxDecoration(gradient: SaloneColors.brandGradient),
                    ),
                    if ((v.coverImageUrl ?? '').isNotEmpty)
                      Opacity(
                        opacity: 0.35,
                        child: CachedNetworkImage(
                          imageUrl: v.coverImageUrl!,
                          fit: BoxFit.cover,
                          errorWidget: (_, __, ___) => const SizedBox.shrink(),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(child: _buildProfileCard(v)),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.lg, AppSpacing.lg, 0),
                child: ShopRatingsSection(vendorId: v.id, average: v.ratingAvg, count: v.ratingCount),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg, AppSpacing.lg, AppSpacing.sm, AppSpacing.sm),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Products (${_products.length})',
                        style: GoogleFonts.manrope(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: SaloneColors.textPrimary,
                        ),
                      ),
                    ),
                    PopupMenuButton<String>(
                      tooltip: 'Sort products',
                      initialValue: _sort,
                      onSelected: (value) {
                        setState(() => _sort = value);
                        _load();
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'newest', child: Text('Newest')),
                        PopupMenuItem(value: 'price_asc', child: Text('Price: low to high')),
                        PopupMenuItem(value: 'price_desc', child: Text('Price: high to low')),
                        PopupMenuItem(value: 'rating', child: Text('Top rated')),
                      ],
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Row(
                          children: [
                            const Icon(Icons.swap_vert_rounded, size: 18, color: SaloneColors.primary),
                            const SizedBox(width: 4),
                            Text(
                              'Sort',
                              style: GoogleFonts.inter(
                                fontWeight: FontWeight.w700,
                                color: SaloneColors.primary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (_products.isEmpty)
              const SliverToBoxAdapter(
                child: SaloneEmptyState(
                  icon: Icons.inventory_2_outlined,
                  title: 'No products yet',
                  message: 'This shop has not listed any products. Check back soon.',
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.xxl),
                sliver: SliverGrid(
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    childAspectRatio: 0.64,
                    crossAxisSpacing: AppSpacing.md,
                    mainAxisSpacing: AppSpacing.md,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (context, i) => SaloneFadeIn(
                      delayMs: (i * 30).clamp(0, 300),
                      child: ProductCard(product: _products[i]),
                    ),
                    childCount: _products.length,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildProfileCard(Vendor v) {
    Widget stat(String value, String label) => Expanded(
          child: Column(
            children: [
              Text(
                value,
                style: GoogleFonts.manrope(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: SaloneColors.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                style: GoogleFonts.inter(fontSize: 11.5, color: SaloneColors.textSecondary),
              ),
            ],
          ),
        );

    return Container(
      margin: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.lg, AppSpacing.lg, 0),
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: SaloneColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: Border.all(color: SaloneColors.border),
        boxShadow: AppShadows.card,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ShopAvatar(vendor: v, size: 60),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            v.shopName,
                            style: GoogleFonts.manrope(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: SaloneColors.textPrimary,
                            ),
                          ),
                        ),
                        if (v.isVerified) ...[
                          const SizedBox(width: 4),
                          const Icon(Icons.verified_rounded, size: 18, color: SaloneColors.secondary),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        const Icon(Icons.location_on_outlined, size: 14, color: SaloneColors.textSecondary),
                        const SizedBox(width: 2),
                        Flexible(
                          child: Text(
                            v.location ?? 'Sierra Leone',
                            style: GoogleFonts.inter(fontSize: 12.5, color: SaloneColors.textSecondary),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          if ((v.description ?? '').isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            Text(
              v.description!,
              style: GoogleFonts.inter(
                fontSize: 13.5,
                height: 1.5,
                color: SaloneColors.textSecondary,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          const Divider(),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              stat(
                v.ratingCount > 0 ? v.ratingAvg.toStringAsFixed(1) : '—',
                v.ratingCount > 0 ? '${v.ratingCount} ratings' : 'No ratings yet',
              ),
              stat('${_products.length}', 'Products'),
              stat(v.isVerified ? 'Yes' : 'No', 'Verified'),
            ],
          ),
          if ((v.phone ?? '').isNotEmpty) ...[
            const SizedBox(height: AppSpacing.lg),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => _call(v.phone!),
                icon: const Icon(Icons.call_outlined, size: 19),
                label: const Text('Call shop'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

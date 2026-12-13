import '../../../chat/presentation/open_chat.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/salone_states.dart';
import '../../../auth/presentation/controllers/auth_notifier.dart';
import '../../../cart/presentation/controllers/cart_notifier.dart';
import '../../../wishlist/presentation/controllers/wishlist_notifier.dart';
import '../../data/models/product_model.dart';
import '../../data/models/vendor_model.dart';
import '../../data/repositories/marketplace_repository.dart';
import '../widgets/product_image_gallery.dart';
import '../widgets/product_review_dialog.dart';
import '../widgets/product_reviews_list.dart';
import '../widgets/quantity_selector.dart';
import '../widgets/shop_card.dart';

/// Product page: image gallery, price, stock, seller, trust info, reviews,
/// and a sticky bar with quantity, Add to Cart and Buy Now.
class ProductDetailsScreen extends StatefulWidget {
  const ProductDetailsScreen({
    super.key,
    required this.productId,
  });

  final String productId;

  @override
  State<ProductDetailsScreen> createState() => _ProductDetailsScreenState();
}

class _ProductDetailsScreenState extends State<ProductDetailsScreen> {
  final _repository = MarketplaceRepository();
  Product? _product;
  bool _isLoading = true;
  String? _errorMessage;
  int _selectedQuantity = 1;
  bool _descriptionExpanded = false;
  final _reviewsKey = GlobalKey<ProductReviewsListState>();

  @override
  void initState() {
    super.initState();
    _loadProduct();
  }

  Future<void> _loadProduct() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final result = await _repository.getProductById(widget.productId);
    if (!mounted) return;

    setState(() {
      _isLoading = false;
      switch (result) {
        case MarketplaceSuccess(:final value):
          _product = value;
        case MarketplaceFailure(:final message):
          _errorMessage = message;
      }
    });
  }

  /// Remaining units the customer can still add, given what is already in cart.
  int _remainingStock(Product product) {
    if (!product.trackInventory) return 99;
    final inCart = context.read<CartNotifier>().getQuantity(product.id);
    return (product.stockQuantity - inCart).clamp(0, 99);
  }

  bool _addToCart(Product product, {bool silent = false}) {
    if (!product.isInStock) {
      SaloneToast.show(context, 'This product is currently out of stock.',
          isError: true);
      return false;
    }

    final added = context
        .read<CartNotifier>()
        .addItem(product, quantity: _selectedQuantity);
    if (!added) {
      SaloneToast.show(
        context,
        'You already have the maximum available quantity in your cart.',
        isError: true,
      );
      return false;
    }

    HapticFeedback.lightImpact();
    if (!silent) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('Added $_selectedQuantity × ${product.name} to cart'),
            duration: const Duration(seconds: 3),
            // Auto-dismiss even though it has an action button.
            persist: false,
            action: SnackBarAction(
              label: 'View Cart',
              onPressed: () => context.go(Routes.cart),
            ),
          ),
        );
    }
    setState(() => _selectedQuantity = 1);
    return true;
  }

  void _buyNow(Product product) {
    final inCart = context.read<CartNotifier>().getQuantity(product.id);
    // If the item is already in the cart, go straight to checkout.
    if (inCart > 0 || _addToCart(product, silent: true)) {
      context.push(Routes.checkout);
    }
  }

  Future<void> _toggleWishlist(Product product) async {
    final isLoggedIn = context.read<AuthNotifier>().isAuthenticated;
    if (!isLoggedIn) {
      SaloneToast.show(context, 'Sign in to save items to your wishlist.');
      return;
    }
    HapticFeedback.selectionClick();
    final added =
        await context.read<WishlistNotifier>().toggleWishlist(product.id);
    if (!mounted) return;
    SaloneToast.show(
        context, added ? 'Saved to wishlist' : 'Removed from wishlist');
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return Scaffold(
        appBar: AppBar(),
        body: const SingleChildScrollView(
          child: Column(
            children: [
              SaloneShimmerBox(height: 340, radius: 0),
              Padding(
                padding: EdgeInsets.all(AppSpacing.lg),
                child: Column(
                  children: [
                    SaloneShimmerBox(height: 22),
                    SizedBox(height: 12),
                    SaloneShimmerBox(height: 28, width: 140),
                    SizedBox(height: 24),
                    SaloneShimmerBox(height: 80),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_errorMessage != null || _product == null) {
      return Scaffold(
        appBar: AppBar(),
        body: SaloneEmptyState(
          icon: Icons.inventory_2_outlined,
          title: 'Product unavailable',
          message: 'This product could not be found or is no longer for sale.',
          actionLabel: 'Browse products',
          onAction: () => context.push(Routes.categories),
        ),
      );
    }

    final product = _product!;
    final totalPrice = product.price * _selectedQuantity;
    final formattedTotal = totalPrice == totalPrice.roundToDouble()
        ? 'SLE ${totalPrice.toInt()}'
        : 'SLE ${totalPrice.toStringAsFixed(2)}';
    final remaining = _remainingStock(product);
    final canAdd = product.isInStock && remaining > 0;

    return Scaffold(
      backgroundColor: SaloneColors.surface,
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            pinned: true,
            expandedHeight: 380,
            backgroundColor: SaloneColors.surface,
            leading: Padding(
              padding: const EdgeInsets.all(6),
              child: _circleButton(
                Icons.arrow_back_ios_new_rounded,
                'Back',
                () =>
                    context.canPop() ? context.pop() : context.go(Routes.home),
              ),
            ),
            actions: [
              _circleButton(
                Icons.share_outlined,
                'Share',
                () => Share.share(
                  '${product.name} — ${product.formattedPrice} on SaloneMarket'
                  '${product.vendor != null ? ' from ${product.vendor!.shopName}' : ''}.',
                ),
              ),
              const SizedBox(width: 8),
              Consumer<WishlistNotifier>(
                builder: (context, wishlist, _) {
                  final isFav = wishlist.isProductWishlisted(product.id);
                  return _circleButton(
                    isFav
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    isFav ? 'Remove from wishlist' : 'Add to wishlist',
                    () => _toggleWishlist(product),
                    color: isFav ? SaloneColors.error : null,
                  );
                },
              ),
              if (_canBuy(context)) const SizedBox(width: 8),
              if (_canBuy(context))
                Consumer<CartNotifier>(
                  builder: (context, cart, _) => Badge(
                    isLabelVisible: cart.itemCount > 0,
                    label: Text('${cart.itemCount}'),
                    offset: const Offset(-2, 2),
                    child: _circleButton(
                      Icons.shopping_bag_outlined,
                      'Cart',
                      () => context.go(Routes.cart),
                    ),
                  ),
                ),
              const SizedBox(width: 12),
            ],
            flexibleSpace: FlexibleSpaceBar(
              background: Hero(
                tag: 'product-${product.id}',
                child: ProductImageGallery(images: product.images),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg, AppSpacing.lg, AppSpacing.lg, AppSpacing.xxl),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      _buildStockBadge(product),
                      const SizedBox(width: AppSpacing.sm),
                      if (product.categoryName != null)
                        Flexible(
                          child: Text(
                            product.categoryName!,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: SaloneColors.textSecondary,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    product.name,
                    style: GoogleFonts.manrope(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: SaloneColors.textPrimary,
                      height: 1.25,
                      letterSpacing: -0.3,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  _buildRatingRow(product),
                  const SizedBox(height: AppSpacing.md),
                  _buildPriceRow(product),
                  const SizedBox(height: AppSpacing.lg),
                  _buildTrustInfo(),
                  if (product.vendor != null) ...[
                    const SizedBox(height: AppSpacing.lg),
                    _buildVendorCard(product.vendor!),
                  ],
                  const SizedBox(height: AppSpacing.xl),
                  _sectionTitle('About this product'),
                  const SizedBox(height: AppSpacing.sm),
                  _buildDescription(product),
                  const SizedBox(height: AppSpacing.xl),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _sectionTitle('Verified Reviews'),
                      TextButton.icon(
                        icon: const Icon(Icons.rate_review_outlined, size: 16),
                        label: const Text('Write Review'),
                        onPressed: () async {
                          final submitted = await showDialog<bool>(
                            context: context,
                            builder: (_) => ProductReviewDialog(
                              productId: product.id,
                              productName: product.name,
                            ),
                          );
                          if (submitted == true) {
                            _reviewsKey.currentState?.reload();
                          }
                        },
                      ),
                    ],
                  ),
                  _buildReviewSummary(product),
                  ProductReviewsList(key: _reviewsKey, productId: product.id),
                ],
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: !_canBuy(context)
          ? Container(
              padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.md),
              decoration: const BoxDecoration(
                color: SaloneColors.surface,
                border: Border(top: BorderSide(color: SaloneColors.border)),
              ),
              child: Row(children: [
                const Icon(Icons.storefront_outlined,
                    color: SaloneColors.textSecondary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    context.read<AuthNotifier>().isAdmin
                        ? "You are viewing as an admin. Admin accounts don't buy."
                        : 'You are viewing as a shop. Use a customer account to buy.',
                    style: GoogleFonts.inter(
                        fontSize: 13, color: SaloneColors.textSecondary),
                  ),
                ),
              ]),
            )
          : Container(
              padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.md),
              decoration: const BoxDecoration(
                color: SaloneColors.surface,
                border: Border(top: BorderSide(color: SaloneColors.border)),
                boxShadow: AppShadows.elevated,
              ),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (canAdd)
                      Padding(
                        padding: const EdgeInsets.only(bottom: AppSpacing.md),
                        child: Row(
                          children: [
                            Text(
                              'Quantity',
                              style: GoogleFonts.inter(
                                fontWeight: FontWeight.w600,
                                color: SaloneColors.textSecondary,
                              ),
                            ),
                            const Spacer(),
                            QuantitySelector(
                              quantity: _selectedQuantity.clamp(1, remaining),
                              maxQuantity: remaining,
                              onChanged: (qty) =>
                                  setState(() => _selectedQuantity = qty),
                            ),
                          ],
                        ),
                      ),
                    Row(
                      children: [
                        // Ask the shop about this product in the chat.
                        SizedBox(
                          width: 52,
                          height: 52,
                          child: Tooltip(
                            message: 'Ask the shop',
                            child: OutlinedButton(
                              onPressed: () =>
                                  context.read<AuthNotifier>().currentUserId ==
                                          null
                                      ? context.push(Routes.login)
                                      : openShopChat(context, product.vendorId,
                                          productId: product.id),
                              style: OutlinedButton.styleFrom(
                                padding: EdgeInsets.zero,
                                side: const BorderSide(
                                    color: SaloneColors.primary, width: 1.4),
                              ),
                              child: const Icon(Icons.forum_rounded, size: 22),
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: SizedBox(
                            height: 52,
                            child: OutlinedButton.icon(
                              onPressed:
                                  canAdd ? () => _addToCart(product) : null,
                              style: OutlinedButton.styleFrom(
                                side: BorderSide(
                                  color: canAdd
                                      ? SaloneColors.primary
                                      : SaloneColors.border,
                                  width: 1.4,
                                ),
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 10),
                              ),
                              icon: const Icon(Icons.add_shopping_cart_rounded,
                                  size: 19),
                              label: const Text('Add to Cart',
                                  overflow: TextOverflow.ellipsis),
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(
                          child: SizedBox(
                            height: 52,
                            child: ElevatedButton(
                              onPressed: product.isInStock
                                  ? () => _buyNow(product)
                                  : null,
                              style: ElevatedButton.styleFrom(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 10),
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  product.isInStock
                                      ? 'Buy Now • $formattedTotal'
                                      : 'Out of Stock',
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _circleButton(IconData icon, String tooltip, VoidCallback onTap,
      {Color? color}) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.white.withValues(alpha: 0.95),
        shape: const CircleBorder(),
        elevation: 1,
        shadowColor: const Color(0x330B2A6F),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(9),
            child:
                Icon(icon, size: 19, color: color ?? SaloneColors.textPrimary),
          ),
        ),
      ),
    );
  }

  Widget _sectionTitle(String text) => Text(
        text,
        style: GoogleFonts.manrope(
          fontSize: 16.5,
          fontWeight: FontWeight.w800,
          color: SaloneColors.textPrimary,
        ),
      );

  Widget _buildRatingRow(Product product) {
    if (product.ratingCount == 0) {
      return Text(
        'No ratings yet — be the first to review',
        style: GoogleFonts.inter(
            fontSize: 12.5, color: SaloneColors.textSecondary),
      );
    }
    return Row(
      children: [
        ...List.generate(5, (i) {
          final filled = product.ratingAvg >= i + 0.75;
          final half = !filled && product.ratingAvg >= i + 0.25;
          return Icon(
            filled
                ? Icons.star_rounded
                : (half ? Icons.star_half_rounded : Icons.star_outline_rounded),
            size: 18,
            color: SaloneColors.gold,
          );
        }),
        const SizedBox(width: 6),
        Text(
          '${product.ratingAvg.toStringAsFixed(1)} · ${product.ratingCount} ratings',
          style: GoogleFonts.inter(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: SaloneColors.textSecondary,
          ),
        ),
      ],
    );
  }

  Widget _buildPriceRow(Product product) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          product.formattedPrice,
          style: GoogleFonts.manrope(
            fontSize: 26,
            fontWeight: FontWeight.w800,
            color: SaloneColors.primary,
            letterSpacing: -0.5,
          ),
        ),
        if (product.compareAtPrice != null) ...[
          const SizedBox(width: AppSpacing.sm),
          Text(
            product.formattedCompareAtPrice!,
            style: GoogleFonts.inter(
              fontSize: 15,
              color: SaloneColors.textSecondary,
              decoration: TextDecoration.lineThrough,
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: SaloneColors.error.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(AppRadius.pill),
            ),
            child: Text(
              '-${product.discountPercentage}% OFF',
              style: GoogleFonts.inter(
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                color: SaloneColors.error,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildTrustInfo() {
    Widget row(IconData icon, String title, String subtitle) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: SaloneColors.surface,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 19, color: SaloneColors.primary),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: SaloneColors.textPrimary,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: GoogleFonts.inter(
                          fontSize: 12, color: SaloneColors.textSecondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
    return Container(
      padding:
          const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 6),
      decoration: BoxDecoration(
        color: SaloneColors.primaryTint,
        borderRadius: BorderRadius.circular(AppRadius.xl),
      ),
      child: Column(
        children: [
          row(
              Icons.account_balance_wallet_outlined,
              'Pay from your SaloneMarket wallet',
              'Top up with Orange Money or Africell Money; delivery is paid in cash'),
          row(Icons.verified_user_outlined, 'Money protected until delivery',
              'The shop is paid only after you give the rider your delivery code'),
          row(Icons.local_shipping_outlined, 'Order tracking',
              'Follow your order from confirmation to delivery'),
          row(Icons.verified_user_outlined, 'Help if something goes wrong',
              'Report problems or request refunds from your order'),
        ],
      ),
    );
  }

  Widget _buildDescription(Product product) {
    final text = product.description != null && product.description!.isNotEmpty
        ? product.description!
        : 'No description provided by the seller for this product.';
    final isLong = text.length > 220;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          alignment: Alignment.topCenter,
          child: Text(
            text,
            maxLines: _descriptionExpanded || !isLong ? null : 4,
            overflow:
                _descriptionExpanded || !isLong ? null : TextOverflow.ellipsis,
            style: GoogleFonts.inter(
              fontSize: 14,
              color: SaloneColors.textSecondary,
              height: 1.6,
            ),
          ),
        ),
        if (isLong)
          TextButton(
            style: TextButton.styleFrom(padding: EdgeInsets.zero),
            onPressed: () =>
                setState(() => _descriptionExpanded = !_descriptionExpanded),
            child: Text(_descriptionExpanded ? 'Show less' : 'Read more'),
          ),
      ],
    );
  }

  Widget _buildReviewSummary(Product product) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: Border.all(color: SaloneColors.border),
      ),
      child: Row(
        children: [
          Text(
            product.ratingAvg > 0 ? product.ratingAvg.toStringAsFixed(1) : '—',
            style: GoogleFonts.manrope(
              fontSize: 34,
              fontWeight: FontWeight.w800,
              color: SaloneColors.textPrimary,
            ),
          ),
          const SizedBox(width: AppSpacing.lg),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: List.generate(
                    5,
                    (i) => Icon(
                      product.ratingAvg >= i + 0.75
                          ? Icons.star_rounded
                          : Icons.star_outline_rounded,
                      size: 18,
                      color: SaloneColors.gold,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  product.ratingCount > 0
                      ? 'Based on ${product.ratingCount} verified ratings'
                      : 'No ratings yet',
                  style: GoogleFonts.inter(
                      fontSize: 12.5, color: SaloneColors.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStockBadge(Product product) {
    final Color color;
    final String label;
    if (!product.isInStock) {
      color = SaloneColors.error;
      label = 'Out of Stock';
    } else if (product.isLowStock) {
      color = SaloneColors.warning;
      label = 'Only ${product.stockQuantity} left';
    } else {
      color = SaloneColors.success;
      label = 'In Stock';
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: GoogleFonts.inter(
                fontSize: 11.5, fontWeight: FontWeight.w700, color: color),
          ),
        ],
      ),
    );
  }

  Widget _buildVendorCard(Vendor vendor) {
    return Material(
      color: SaloneColors.surface,
      borderRadius: BorderRadius.circular(AppRadius.xl),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.xl),
        onTap: () => context.push('/vendors/${vendor.id}'),
        child: Container(
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.xl),
            border: Border.all(color: SaloneColors.border),
          ),
          child: Row(
            children: [
              ShopAvatar(vendor: vendor, size: 46),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Sold by',
                      style: GoogleFonts.inter(
                          fontSize: 11, color: SaloneColors.textSecondary),
                    ),
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            vendor.shopName,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.manrope(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w800,
                              color: SaloneColors.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        const Icon(Icons.verified_rounded,
                            size: 15, color: SaloneColors.secondary),
                      ],
                    ),
                    Text(
                      vendor.location ?? 'Freetown, Sierra Leone',
                      style: GoogleFonts.inter(
                          fontSize: 12, color: SaloneColors.textSecondary),
                    ),
                  ],
                ),
              ),
              Text(
                'Visit shop',
                style: GoogleFonts.inter(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: SaloneColors.primary,
                ),
              ),
              const Icon(Icons.chevron_right_rounded,
                  color: SaloneColors.primary),
            ],
          ),
        ),
      ),
    );
  }

  /// Guests can add to cart (they sign in at checkout); shops and admins can't.
  bool _canBuy(BuildContext context) {
    final auth = context.watch<AuthNotifier>();
    return auth.currentUserId == null || auth.isCustomer;
  }
}

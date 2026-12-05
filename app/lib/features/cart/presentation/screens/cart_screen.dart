import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/salone_states.dart';
import '../../data/models/cart_item_model.dart';
import '../controllers/cart_notifier.dart';

/// Shopping cart: review items, adjust quantities (swipe to remove with undo),
/// and continue to checkout.
class CartScreen extends StatelessWidget {
  const CartScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final cartNotifier = context.watch<CartNotifier>();
    final items = cartNotifier.items.values.toList();

    return Scaffold(
      backgroundColor: SaloneColors.background,
      appBar: AppBar(
        title: Text('Shopping Cart (${cartNotifier.itemCount})'),
        actions: [
          if (items.isNotEmpty)
            TextButton.icon(
              onPressed: () => _confirmClearCart(context),
              icon: const Icon(Icons.delete_sweep_outlined, size: 18, color: SaloneColors.error),
              label: Text(
                'Clear',
                style: GoogleFonts.inter(
                  color: SaloneColors.error,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: items.isEmpty
          ? SaloneEmptyState(
              icon: Icons.shopping_bag_outlined,
              title: 'Your cart is empty',
              message:
                  'Discover authentic Sierra Leonean food, fashion, crafts, and electronics.',
              actionLabel: 'Explore Marketplace',
              onAction: () => context.go(Routes.home),
            )
          : Column(
              children: [
                if (cartNotifier.hasUnavailableItems)
                  Container(
                    margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: SaloneColors.error.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(AppRadius.large),
                      border: Border.all(color: SaloneColors.error.withValues(alpha: 0.25)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.warning_amber_rounded, color: SaloneColors.error, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Some items exceed available stock. Please adjust quantities before checkout.',
                            style: GoogleFonts.inter(
                              fontSize: 12.5,
                              color: SaloneColors.error,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                Expanded(
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                    itemCount: items.length + 1,
                    separatorBuilder: (_, __) => const SizedBox(height: 12),
                    itemBuilder: (context, index) {
                      if (index == items.length) {
                        return Text(
                          'Tip: swipe an item left to remove it.',
                          textAlign: TextAlign.center,
                          style: GoogleFonts.inter(fontSize: 11.5, color: SaloneColors.textSecondary),
                        );
                      }
                      return _CartItemCard(item: items[index]);
                    },
                  ),
                ),
                _CartSummaryBar(cartNotifier: cartNotifier),
              ],
            ),
    );
  }

  void _confirmClearCart(BuildContext context) {
    showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear cart?'),
        content: const Text('All items will be removed from your shopping cart.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: SaloneColors.error,
              foregroundColor: Colors.white,
              minimumSize: const Size(0, 44),
            ),
            onPressed: () {
              Navigator.of(ctx).pop(true);
              context.read<CartNotifier>().clear();
            },
            child: const Text('Clear All'),
          ),
        ],
      ),
    );
  }
}

class _CartItemCard extends StatelessWidget {
  const _CartItemCard({required this.item});

  final CartItem item;

  void _remove(BuildContext context) {
    final cart = context.read<CartNotifier>();
    final product = item.product;
    final qty = item.quantity;
    cart.removeItem(product.id);
    HapticFeedback.lightImpact();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Removed ${product.name}'),
          // Auto-dismiss even though it has an action button.
          persist: false,
          action: SnackBarAction(
            label: 'UNDO',
            onPressed: () => cart.addItem(product, quantity: qty),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final product = item.product;
    final maxStock = product.trackInventory ? product.stockQuantity : 99;

    return Dismissible(
      key: ValueKey('cart-${product.id}'),
      direction: DismissDirection.endToStart,
      onDismissed: (_) => _remove(context),
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 24),
        decoration: BoxDecoration(
          color: SaloneColors.error,
          borderRadius: BorderRadius.circular(AppRadius.xl),
        ),
        child: const Icon(Icons.delete_outline_rounded, color: Colors.white),
      ),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: SaloneColors.surface,
          borderRadius: BorderRadius.circular(AppRadius.xl),
          border: Border.all(color: SaloneColors.border.withValues(alpha: 0.7)),
          boxShadow: AppShadows.card,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GestureDetector(
              onTap: () => context.push('/products/${product.id}'),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.large),
                child: SizedBox(
                  width: 84,
                  height: 84,
                  child: product.primaryImageUrl != null
                      ? CachedNetworkImage(
                          imageUrl: product.primaryImageUrl!,
                          fit: BoxFit.cover,
                          errorWidget: (_, __, ___) => _buildFallback(),
                        )
                      : _buildFallback(),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: GestureDetector(
                          onTap: () => context.push('/products/${product.id}'),
                          child: Text(
                            product.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.manrope(
                              fontWeight: FontWeight.w700,
                              fontSize: 14,
                              color: SaloneColors.textPrimary,
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Remove',
                        icon: const Icon(Icons.delete_outline, size: 20, color: SaloneColors.textSecondary),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                        onPressed: () => _remove(context),
                      ),
                    ],
                  ),
                  if (product.vendor != null)
                    Row(
                      children: [
                        const Icon(Icons.storefront_outlined, size: 13, color: SaloneColors.textSecondary),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            product.vendor!.shopName,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(fontSize: 12, color: SaloneColors.textSecondary),
                          ),
                        ),
                      ],
                    ),
                  if (product.trackInventory && item.quantity > maxStock)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        'Only $maxStock available in stock',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          color: SaloneColors.error,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Text(
                          item.formattedTotalPrice,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.manrope(
                            fontWeight: FontWeight.w800,
                            fontSize: 15.5,
                            color: SaloneColors.primary,
                          ),
                        ),
                      ),
                      Container(
                        decoration: BoxDecoration(
                          color: SaloneColors.background,
                          borderRadius: BorderRadius.circular(AppRadius.pill),
                          border: Border.all(color: SaloneColors.border),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _stepButton(
                              icon: Icons.remove,
                              tooltip: 'Decrease',
                              onTap: () {
                                if (item.quantity > 1) {
                                  context.read<CartNotifier>().updateQuantity(product.id, item.quantity - 1);
                                } else {
                                  _remove(context);
                                }
                              },
                            ),
                            ConstrainedBox(
                              constraints: const BoxConstraints(minWidth: 26),
                              child: Text(
                                '${item.quantity}',
                                textAlign: TextAlign.center,
                                style: GoogleFonts.inter(fontWeight: FontWeight.w700, fontSize: 14),
                              ),
                            ),
                            _stepButton(
                              icon: Icons.add,
                              tooltip: 'Increase',
                              onTap: item.quantity < maxStock
                                  ? () => context
                                      .read<CartNotifier>()
                                      .updateQuantity(product.id, item.quantity + 1)
                                  : null,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stepButton({required IconData icon, required String tooltip, VoidCallback? onTap}) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Icon(
            icon,
            size: 17,
            color: onTap != null ? SaloneColors.primary : SaloneColors.border,
          ),
        ),
      ),
    );
  }

  Widget _buildFallback() {
    return const ColoredBox(
      color: SaloneColors.primaryTint,
      child: Center(
        child: Icon(Icons.image_outlined, size: 26, color: SaloneColors.textSecondary),
      ),
    );
  }
}

class _CartSummaryBar extends StatelessWidget {
  const _CartSummaryBar({required this.cartNotifier});

  final CartNotifier cartNotifier;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      decoration: const BoxDecoration(
        color: SaloneColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        boxShadow: AppShadows.elevated,
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    'Subtotal (${cartNotifier.itemCount} items)',
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(fontSize: 14, color: SaloneColors.textSecondary),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  cartNotifier.formattedSubtotal,
                  style: GoogleFonts.manrope(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: SaloneColors.textPrimary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Delivery',
                  style: GoogleFonts.inter(fontSize: 13, color: SaloneColors.textSecondary),
                ),
                Text(
                  'Free',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: SaloneColors.success,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              height: 54,
              child: ElevatedButton(
                onPressed: () {
                  if (cartNotifier.hasUnavailableItems) {
                    SaloneToast.show(
                      context,
                      'Please adjust items that exceed stock before proceeding to checkout.',
                      isError: true,
                    );
                    return;
                  }
                  context.push(Routes.checkout);
                },
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Flexible(
                      child: Text('Proceed to Checkout', overflow: TextOverflow.ellipsis),
                    ),
                    SizedBox(width: 8),
                    Icon(Icons.arrow_forward_rounded, size: 20),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.lock_outline_rounded, size: 13, color: SaloneColors.textSecondary),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    'Pay securely with Orange Money or AfriMoney',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.inter(fontSize: 11.5, color: SaloneColors.textSecondary),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

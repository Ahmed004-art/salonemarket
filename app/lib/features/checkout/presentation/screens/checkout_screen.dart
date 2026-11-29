import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/checkout_steps.dart';
import '../../../../core/widgets/salone_states.dart';
import '../../../address/data/models/address_model.dart';
import '../../../address/presentation/controllers/address_notifier.dart';
import '../../../address/presentation/screens/saved_addresses_screen.dart';
import '../../../cart/data/models/cart_item_model.dart';
import '../../../cart/presentation/controllers/cart_notifier.dart';
import '../controllers/checkout_notifier.dart';

/// Promo codes are only shown once `create_checkout_order` applies the discount
/// to the server-side order total. Until then the customer would be charged the
/// undiscounted amount, so the UI must not advertise a discount.
const bool kPromoCodesEnforcedServerSide = false;

/// Checkout preparation screen for reviewing addresses, vendor items, and confirming orders.
class CheckoutScreen extends StatefulWidget {
  const CheckoutScreen({super.key});

  @override
  State<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends State<CheckoutScreen> {
  final TextEditingController _notesController = TextEditingController();
  final TextEditingController _promoController = TextEditingController();
  String? _appliedPromoCode;
  double _promoDiscount = 0.0;
  bool _isApplyingPromo = false;
  String? _promoMessage;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<AddressNotifier>().loadAddresses();
    });
  }

  @override
  void dispose() {
    _notesController.dispose();
    _promoController.dispose();
    super.dispose();
  }

  Future<void> _handleApplyPromo(double subtotal) async {
    final code = _promoController.text.trim();
    if (code.isEmpty) return;

    setState(() {
      _isApplyingPromo = true;
      _promoMessage = null;
    });

    try {
      if (AppConstants.isSupabaseConfigured) {
        final res = await Supabase.instance.client.rpc(
          'apply_promo_code',
          params: {
            'p_code': code,
            'p_subtotal': subtotal,
          },
        );

        final data = res as Map<String, dynamic>;
        if (data['valid'] == true) {
          final discount = (data['discount_amount'] as num?)?.toDouble() ?? 0.0;
          setState(() {
            _appliedPromoCode = data['code']?.toString() ?? code;
            _promoDiscount = discount;
            _promoMessage = data['message']?.toString() ?? 'Promo applied!';
            _isApplyingPromo = false;
          });
        } else {
          setState(() {
            _appliedPromoCode = null;
            _promoDiscount = 0.0;
            _promoMessage = data['message']?.toString() ?? 'Invalid promo code';
            _isApplyingPromo = false;
          });
        }
      } else {
        setState(() {
          _promoMessage = 'Promo codes are unavailable offline.';
          _isApplyingPromo = false;
        });
      }
    } catch (e) {
      setState(() {
        _promoMessage = 'Could not validate promo code';
        _isApplyingPromo = false;
      });
    }
  }

  Future<void> _handleChangeAddress() async {
    final selected = await Navigator.of(context).push<Address>(
      MaterialPageRoute(
        builder: (_) => const SavedAddressesScreen(isSelectionMode: true),
      ),
    );
    if (!mounted || selected == null) return;
    context.read<AddressNotifier>().selectAddress(selected);
  }

  Future<void> _handlePlaceOrder() async {
    final addressNotifier = context.read<AddressNotifier>();
    final cartNotifier = context.read<CartNotifier>();
    final checkoutNotifier = context.read<CheckoutNotifier>();

    final address = addressNotifier.selectedAddress;
    if (address == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Please add or select a delivery address.',
            style: GoogleFonts.dmSans(),
          ),
          backgroundColor: SaloneMarketTheme.error,
        ),
      );
      return;
    }

    if (cartNotifier.hasUnavailableItems) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Some items in your cart are out of stock or exceed inventory.',
            style: GoogleFonts.dmSans(),
          ),
          backgroundColor: SaloneMarketTheme.error,
        ),
      );
      return;
    }

    final success = await checkoutNotifier.processCheckout(
      items: cartNotifier.items.values.toList(),
      addressId: address.id,
      notes: _notesController.text,
    );

    if (mounted) {
      if (success) {
        final orderId =
            checkoutNotifier.lastResult?.customerOrderId ?? 'unknown';
        cartNotifier.clear();
        context.go(
          Routes.orderConfirmation.replaceFirst(':orderId', orderId),
          extra: checkoutNotifier.lastResult,
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              checkoutNotifier.errorMessage ?? 'Checkout preparation failed.',
              style: GoogleFonts.dmSans(),
            ),
            backgroundColor: SaloneMarketTheme.error,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final addressNotifier = context.watch<AddressNotifier>();
    final cartNotifier = context.watch<CartNotifier>();
    final checkoutNotifier = context.watch<CheckoutNotifier>();

    final selectedAddress = addressNotifier.selectedAddress;
    final itemsByVendor = cartNotifier.itemsByVendor;
    final hasUnavailable = cartNotifier.hasUnavailableItems;

    return Scaffold(
      backgroundColor: SaloneColors.background,
      appBar: AppBar(
        title: const Text('Checkout'),
        bottom: cartNotifier.items.isEmpty
            ? null
            : const PreferredSize(
                preferredSize: Size.fromHeight(52),
                child: CheckoutSteps(current: 1),
              ),
      ),
      bottomNavigationBar: cartNotifier.items.isEmpty
          ? null
          : _buildPlaceOrderBar(
              cartNotifier: cartNotifier,
              checkoutNotifier: checkoutNotifier,
              hasUnavailable: hasUnavailable,
              hasAddress: selectedAddress != null,
            ),
      body: cartNotifier.items.isEmpty
          ? SaloneEmptyState(
              icon: Icons.shopping_bag_outlined,
              title: 'Your cart is empty',
              message: 'Add items to your cart to check out.',
              actionLabel: 'Continue shopping',
              onAction: () => context.go(Routes.home),
            )
          : SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Stock / Availability Warning Banner
                  if (hasUnavailable) ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: SaloneMarketTheme.error.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: SaloneMarketTheme.error.withValues(alpha: 0.3),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.warning_amber_rounded,
                            color: SaloneMarketTheme.error,
                            size: 24,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Some items in your cart exceed available inventory. Adjust quantities in your cart before placing order.',
                              style: GoogleFonts.dmSans(
                                color: SaloneMarketTheme.error,
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],

                  // ── Section 1: Delivery Address ────────────────────────────
                  _buildSectionHeader(
                    title: '1. Delivery Address',
                    actionLabel: selectedAddress != null ? 'Change' : 'Add',
                    onAction: _handleChangeAddress,
                  ),
                  const SizedBox(height: 8),
                  _buildAddressCard(context, selectedAddress),
                  const SizedBox(height: 24),

                  // ── Section 2: Order Items (Grouped by Vendor) ─────────────
                  _buildSectionHeader(
                    title: '2. Review Items (${cartNotifier.itemCount})',
                  ),
                  const SizedBox(height: 8),
                  ...itemsByVendor.entries.map((entry) {
                    final vendorItems = entry.value;
                    final vendorName = vendorItems.first.product.vendor?.shopName ??
                        'Salone Merchant';
                    return _buildVendorGroupCard(vendorName, vendorItems);
                  }),
                  const SizedBox(height: 24),

                  // ── Section 3: Delivery Notes ──────────────────────────────
                  _buildSectionHeader(title: '3. Delivery Notes (Optional)'),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _notesController,
                    maxLines: 2,
                    decoration: InputDecoration(
                      hintText:
                          'Special delivery instructions or landmark (e.g. Opposite Wilberforce Secondary School)',
                      hintStyle: GoogleFonts.dmSans(fontSize: 13),
                    ),
                  ),
                  const SizedBox(height: 24),

                  // ── Section 4: Promotion Code ──────────────────────────────
                  // Hidden until the server-side checkout RPC applies promo
                  // discounts to the charged total. Showing a client-only
                  // discount would tell the customer one price and charge another.
                  if (kPromoCodesEnforcedServerSide) ...[
                  _buildSectionHeader(title: '4. Promotion Code'),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _promoController,
                          textCapitalization: TextCapitalization.characters,
                          decoration: InputDecoration(
                            hintText: 'Enter code (e.g. WELCOME10, SALONE50)',
                            hintStyle: GoogleFonts.dmSans(fontSize: 13),
                            prefixIcon: const Icon(Icons.discount_outlined),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        onPressed: _isApplyingPromo
                            ? null
                            : () => _handleApplyPromo(cartNotifier.subtotal),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: SaloneMarketTheme.primary,
                          foregroundColor: Colors.white,
                        ),
                        child: _isApplyingPromo
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Text('Apply'),
                      ),
                    ],
                  ),
                  if (_promoMessage != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      _promoMessage!,
                      style: GoogleFonts.dmSans(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: _appliedPromoCode != null
                            ? Colors.green.shade700
                            : SaloneMarketTheme.error,
                      ),
                    ),
                  ],
                  const SizedBox(height: 24),
                  ],

                  // ── Payment method preview ─────────────────────────────────
                  _buildPaymentPreview(),
                  const SizedBox(height: 24),

                  // ── Order Summary ──────────────────────────────────────────
                  _buildSectionHeader(
                    title: kPromoCodesEnforcedServerSide
                        ? '5. Order Summary'
                        : '4. Order Summary',
                  ),
                  const SizedBox(height: 8),
                  Builder(
                    builder: (context) {
                      final subtotal = cartNotifier.subtotal;
                      final effectiveTotal =
                          (subtotal - _promoDiscount).clamp(0.0, double.infinity);
                      final formattedTotal =
                          effectiveTotal == effectiveTotal.roundToDouble()
                              ? 'SLE ${effectiveTotal.toInt()}'
                              : 'SLE ${effectiveTotal.toStringAsFixed(2)}';

                      return Container(
                        padding: const EdgeInsets.all(16),
                        decoration: _cardDecoration,
                        child: Column(
                          children: [
                            _buildSummaryRow(
                              'Items Subtotal',
                              cartNotifier.formattedSubtotal,
                            ),
                            if (_appliedPromoCode != null && _promoDiscount > 0) ...[
                              const SizedBox(height: 10),
                              _buildSummaryRow(
                                'Promo Discount ($_appliedPromoCode)',
                                '-SLE ${_promoDiscount.toStringAsFixed(2)}',
                                isPositive: true,
                              ),
                            ],
                            const SizedBox(height: 10),
                            _buildSummaryRow(
                              'Delivery Fee',
                              'Free',
                              isPositive: true,
                            ),
                            const Divider(height: 24),
                            _buildSummaryRow(
                              'Estimated Total',
                              formattedTotal,
                              isBold: true,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Final prices and stock are confirmed when your order is placed. You will pay with Orange Money or AfriMoney on the next screen.',
                              style: GoogleFonts.dmSans(
                                fontSize: 11,
                                color: SaloneMarketTheme.muted,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 32),

                  const SizedBox(height: 24),
                ],
              ),
            ),
    );
  }

  Widget _buildSectionHeader({
    required String title,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          title,
          style: GoogleFonts.manrope(
            fontWeight: FontWeight.w800,
            fontSize: 16,
            color: SaloneColors.textPrimary,
          ),
        ),
        if (actionLabel != null && onAction != null)
          TextButton(
            onPressed: onAction,
            style: TextButton.styleFrom(
              padding: EdgeInsets.zero,
              minimumSize: const Size(50, 30),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(
              actionLabel,
              style: GoogleFonts.dmSans(
                fontWeight: FontWeight.w700,
                color: SaloneMarketTheme.primary,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildAddressCard(BuildContext context, Address? address) {
    if (address == null) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: _cardDecoration,
        child: Column(
          children: [
            const Icon(
              Icons.location_off_outlined,
              size: 32,
              color: SaloneMarketTheme.muted,
            ),
            const SizedBox(height: 8),
            Text(
              'No delivery address selected',
              style: GoogleFonts.plusJakartaSans(
                fontWeight: FontWeight.w600,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: _handleChangeAddress,
              child: const Text('Add or Choose Address'),
            ),
          ],
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: _cardDecoration,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.location_on_rounded, color: SaloneColors.primary, size: 20),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: SaloneMarketTheme.primary.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  address.label,
                  style: GoogleFonts.plusJakartaSans(
                    fontWeight: FontWeight.w700,
                    fontSize: 11,
                    color: SaloneMarketTheme.primary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                address.recipientName,
                style: GoogleFonts.plusJakartaSans(
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                  color: SaloneMarketTheme.primary,
                ),
              ),
              if (address.phone != null) ...[
                const SizedBox(width: 8),
                Text(
                  '(${address.phone!})',
                  style: GoogleFonts.dmSans(
                    fontSize: 12,
                    color: SaloneMarketTheme.muted,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          Text(
            address.formattedAddress,
            style: GoogleFonts.dmSans(
              fontSize: 13,
              color: SaloneMarketTheme.primary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVendorGroupCard(String vendorName, List<CartItem> items) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      decoration: _cardDecoration,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Vendor Header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: const BoxDecoration(
              color: SaloneColors.primaryTint,
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.storefront_outlined,
                  size: 18,
                  color: SaloneMarketTheme.primary,
                ),
                const SizedBox(width: 8),
                Text(
                  vendorName,
                  style: GoogleFonts.plusJakartaSans(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    color: SaloneMarketTheme.primary,
                  ),
                ),
              ],
            ),
          ),

          // Items in this vendor group
          ...items.map((item) {
            final product = item.product;
            final isUnavailable = !product.isInStock ||
                (product.trackInventory && item.quantity > product.stockQuantity);

            return Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: SizedBox(
                      width: 48,
                      height: 48,
                      child: product.primaryImageUrl != null
                          ? CachedNetworkImage(
                              imageUrl: product.primaryImageUrl!,
                              fit: BoxFit.cover,
                              errorWidget: (_, __, ___) => const ColoredBox(
                                color: SaloneMarketTheme.surface,
                                child: Icon(Icons.image_outlined, size: 20),
                              ),
                            )
                          : const ColoredBox(
                              color: SaloneMarketTheme.surface,
                              child: Icon(Icons.image_outlined, size: 20),
                            ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          product.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.plusJakartaSans(
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${item.quantity} x ${product.formattedPrice}',
                          style: GoogleFonts.dmSans(
                            fontSize: 12,
                            color: SaloneMarketTheme.muted,
                          ),
                        ),
                        if (isUnavailable)
                          Text(
                            'Exceeds inventory',
                            style: GoogleFonts.dmSans(
                              fontSize: 11,
                              color: SaloneMarketTheme.error,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                      ],
                    ),
                  ),
                  Text(
                    item.formattedTotalPrice,
                    style: GoogleFonts.plusJakartaSans(
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  BoxDecoration get _cardDecoration => BoxDecoration(
        color: SaloneColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: Border.all(color: SaloneColors.border.withValues(alpha: 0.7)),
        boxShadow: AppShadows.card,
      );

  Widget _buildPaymentPreview() {
    Widget wallet(String name, Color color) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(AppRadius.pill),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 6),
              Text(
                name,
                style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700, color: color),
              ),
            ],
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader(title: 'Payment Method'),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: _cardDecoration,
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  gradient: SaloneColors.skyGradient,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(Icons.phone_iphone_rounded, color: Colors.white),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Mobile Money',
                      style: GoogleFonts.manrope(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: SaloneColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        wallet('Orange Money', const Color(0xFFEA6A00)),
                        wallet('AfriMoney', const Color(0xFF7B2D8E)),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'You will choose your wallet and approve with your PIN after placing the order.',
          style: GoogleFonts.inter(fontSize: 11.5, color: SaloneColors.textSecondary),
        ),
      ],
    );
  }

  Widget _buildPlaceOrderBar({
    required CartNotifier cartNotifier,
    required CheckoutNotifier checkoutNotifier,
    required bool hasUnavailable,
    required bool hasAddress,
  }) {
    final effectiveTotal = (cartNotifier.subtotal - _promoDiscount).clamp(0.0, double.infinity);
    final formattedTotal = effectiveTotal == effectiveTotal.roundToDouble()
        ? 'SLE ${effectiveTotal.toInt()}'
        : 'SLE ${effectiveTotal.toStringAsFixed(2)}';
    final String? blocker = hasUnavailable
        ? 'Adjust items that exceed stock to continue.'
        : (!hasAddress ? 'Add a delivery address to continue.' : null);

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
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
            if (blocker != null) ...[
              Row(
                children: [
                  const Icon(Icons.info_outline_rounded, size: 15, color: SaloneColors.warning),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      blocker,
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: SaloneColors.warning,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
            ],
            SizedBox(
              width: double.infinity,
              height: 54,
              child: ElevatedButton(
                onPressed: (blocker != null || checkoutNotifier.isProcessing)
                    ? null
                    : _handlePlaceOrder,
                child: checkoutNotifier.isProcessing
                    ? const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(
                          color: Colors.white,
                          strokeWidth: 2.4,
                        ),
                      )
                    : FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('Confirm & Place Order ($formattedTotal)'),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSummaryRow(
    String label,
    String value, {
    bool isBold = false,
    bool isPositive = false,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: isBold
              ? GoogleFonts.plusJakartaSans(
                  fontWeight: FontWeight.w700,
                  fontSize: 15,
                  color: SaloneColors.textPrimary,
                )
              : GoogleFonts.dmSans(
                  fontSize: 14,
                  color: SaloneMarketTheme.muted,
                ),
        ),
        Text(
          value,
          style: isBold
              ? GoogleFonts.plusJakartaSans(
                  fontWeight: FontWeight.w700,
                  fontSize: 18,
                  color: SaloneMarketTheme.primary,
                )
              : GoogleFonts.dmSans(
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                  color: isPositive
                      ? SaloneColors.success
                      : SaloneColors.textPrimary,
                ),
        ),
      ],
    );
  }
}

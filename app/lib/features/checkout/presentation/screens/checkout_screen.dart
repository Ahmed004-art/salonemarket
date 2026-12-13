import '../../../wallet/presentation/wallet_balance_notifier.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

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
import '../../../delivery/data/delivery_repository.dart';
import '../../../wallet/data/wallet_repository.dart';
import '../../../wallet/presentation/wallet_widgets.dart';
import '../../data/repositories/checkout_repository.dart';
import '../controllers/checkout_notifier.dart';

/// Promo codes are applied by `wallet_checkout` on the server, so the total
/// shown here is the total charged. Hidden while promo codes are off.
const bool kPromoCodesEnforcedServerSide = AppConstants.promoCodesEnabled;

/// Checkout preparation screen for reviewing addresses, vendor items, and confirming orders.
class CheckoutScreen extends StatefulWidget {
  const CheckoutScreen({super.key});

  @override
  State<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends State<CheckoutScreen> {
  final TextEditingController _notesController = TextEditingController();
  final TextEditingController _promoController = TextEditingController();
  bool _isApplyingPromo = false;
  String? _promoMessage;
  bool _promoMessageIsError = false;

  /// Accepted promo codes, one per shop (vendor id -> preview).
  final Map<String, PromoPreview> _promos = {};
  final _walletRepo = WalletRepository();
  double? _walletBalance;

  /// One key per checkout screen: retries and double taps reuse it, so the
  /// customer can never be charged twice for the same cart.
  final String _checkoutKey = const Uuid().v4();

  /// Delivery fee per shop for the selected address (vendor id -> quote).
  Map<String, ShopDeliveryQuote> _quotes = {};
  String? _quotedAreaId;
  bool _quoting = false;

  Future<void> _refreshQuotes(String? areaId) async {
    if (!AppConstants.isSupabaseConfigured || _quoting) return;
    _quoting = true;
    _quotedAreaId = areaId;
    try {
      final synced = await CheckoutRepository().syncCartToSupabase(
          context.read<CartNotifier>().items.values.toList());
      if (synced) {
        final q = await DeliveryRepository().quoteForCart(areaId);
        if (mounted)
          setState(() => _quotes = {for (final s in q) s.vendorId: s});
      }
    } catch (_) {/* fees shown as "agree with the shop" */}
    _quoting = false;
  }

  bool get _hasUndeliverableShop => _quotes.values.any((q) => q.unavailable);

  double get _promoDiscount =>
      _promos.values.fold(0.0, (s, p) => s + p.discount);
  String? get _appliedPromoCode =>
      _promos.isEmpty ? null : _promos.values.map((p) => p.code).join(', ');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<AddressNotifier>().loadAddresses();
    });
    _loadBalance();
  }

  Future<void> _loadBalance() async {
    if (!AppConstants.isSupabaseConfigured) return;
    try {
      final w = await _walletRepo.getWallet();
      if (mounted) setState(() => _walletBalance = w.balance);
    } catch (_) {/* shown as unknown */}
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
      // The preview reads the cart from the server, so save it first.
      final synced = await CheckoutRepository().syncCartToSupabase(
          context.read<CartNotifier>().items.values.toList());
      if (!synced) throw StateError('offline');
      final preview = await _walletRepo.previewPromo(code);
      if (!mounted) return;
      setState(() {
        if (preview.valid && preview.perShop.isNotEmpty) {
          // One code per order: a new code replaces the previous one, and it
          // applies to every shop in the cart that offers it (as checkout does).
          _promos
            ..clear()
            ..addEntries(preview.perShop.map((p) => MapEntry(p.vendorId!, p)));
          _promoController.clear();
        }
        _promoMessage = preview.message;
        _promoMessageIsError = !preview.valid;
        _isApplyingPromo = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _promoMessage = e is StateError
            ? 'Check your connection and try again.'
            : friendlyError(e);
        _promoMessageIsError = true;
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

    final total =
        (cartNotifier.subtotal - _promoDiscount).clamp(0.0, double.infinity);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Pay from your wallet?'),
        content: Text(
            '${sle(total)} will be taken from your SaloneMarket wallet and held safely until you '
            'receive your items. Delivery fees are paid to the rider in cash.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel')),
          ElevatedButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Pay now')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final success = await checkoutNotifier.processWalletCheckout(
      items: cartNotifier.items.values.toList(),
      addressId: address.id,
      idempotencyKey: _checkoutKey,
      notes: _notesController.text,
      promoCodes: _promos.values.map((p) => p.code!).toSet().toList(),
    );
    if (!mounted) return;

    if (success) {
      final order = checkoutNotifier.lastWalletOrder ?? const {};
      final orderId = order['customer_order_id']?.toString() ?? '';
      cartNotifier.clear();
      WalletBalanceNotifier.current?.refresh();
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (c) => AlertDialog(
          icon: const Icon(Icons.check_circle_rounded,
              color: SaloneColors.success, size: 48),
          title: const Text('Order placed'),
          content: Text(
              '${sle((order['total'] as num?) ?? total)} paid from your wallet and held safely.\n\n'
              'Your delivery code is in My delivery codes. Only give it to the rider once you have your items.\n\n'
              'Wallet balance: ${sle((order['wallet_balance'] as num?) ?? 0)}'),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(c);
                context.go(Routes.home);
                context.push(Routes.deliveryCodes);
              },
              child: const Text('My delivery codes'),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(c);
                context
                    .go(Routes.orderDetail.replaceFirst(':orderId', orderId));
              },
              child: const Text('View order'),
            ),
          ],
        ),
      );
      return;
    }

    if (checkoutNotifier.lastFailureWasBalance) {
      final shortfall = total - (_walletBalance ?? 0);
      final topped = await showTopupSheet(context,
          suggestedAmount: shortfall > 0 ? shortfall : null);
      await _loadBalance();
      if (topped == true && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Wallet topped up. Tap Pay to place your order.')),
        );
      }
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
            checkoutNotifier.errorMessage ?? 'Could not place the order.',
            style: GoogleFonts.dmSans()),
        backgroundColor: SaloneMarketTheme.error,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final addressNotifier = context.watch<AddressNotifier>();
    final cartNotifier = context.watch<CartNotifier>();
    final checkoutNotifier = context.watch<CheckoutNotifier>();

    final selectedAddress = addressNotifier.selectedAddress;
    final itemsByVendor = cartNotifier.itemsByVendor;
    if (selectedAddress != null &&
        selectedAddress.areaId != _quotedAreaId &&
        !_quoting) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _refreshQuotes(selectedAddress.areaId));
    }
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
                    final vendorName =
                        vendorItems.first.product.vendor?.shopName ??
                            'Salone Merchant';
                    return _buildVendorGroupCard(vendorName, vendorItems,
                        quote: _quotes[vendorItems.first.product.vendorId],
                        hasArea: selectedAddress?.areaId != null);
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
                          color: _promoMessageIsError
                              ? SaloneMarketTheme.error
                              : Colors.green.shade700,
                        ),
                      ),
                    ],
                    for (final p in _promos.values)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: InputChip(
                          avatar:
                              const Icon(Icons.local_offer_rounded, size: 16),
                          label: Text(
                              '${p.code} · ${p.shopName}: −${sle(p.discount)}'),
                          // The code is sent once for the whole order, so
                          // removing it removes it from every shop.
                          onDeleted: () => setState(() {
                            _promos.clear();
                            _promoMessage = null;
                          }),
                        ),
                      ),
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
                      final effectiveTotal = (subtotal - _promoDiscount)
                          .clamp(0.0, double.infinity);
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
                            if (_appliedPromoCode != null &&
                                _promoDiscount > 0) ...[
                              const SizedBox(height: 10),
                              _buildSummaryRow(
                                'Promo Discount ($_appliedPromoCode)',
                                '-SLE ${_promoDiscount.toStringAsFixed(2)}',
                                isPositive: true,
                              ),
                            ],
                            const SizedBox(height: 10),
                            _buildSummaryRow(
                              'Delivery fee',
                              'Pay rider in cash',
                            ),
                            const Divider(height: 24),
                            _buildSummaryRow(
                              'Estimated Total',
                              formattedTotal,
                              isBold: true,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Prices, stock and promo codes are confirmed when you pay. You pay for the products from your wallet; the delivery fee is paid to the rider when your order arrives.',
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
              const Icon(Icons.location_on_rounded,
                  color: SaloneColors.primary, size: 20),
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

  Widget _deliveryFeeLine(ShopDeliveryQuote? quote, bool hasArea) {
    final (IconData icon, String text, Color color) = !hasArea
        ? (
            Icons.info_outline,
            "Pin your address location to see this shop's delivery fee",
            SaloneColors.warning
          )
        : quote == null
            ? (
                Icons.local_shipping_outlined,
                'Checking delivery fee…',
                SaloneColors.textSecondary
              )
            : quote.unavailable
                ? (
                    Icons.block,
                    "This shop doesn't deliver to your area",
                    SaloneColors.error
                  )
                : quote.fee != null
                    ? (
                        Icons.local_shipping_outlined,
                        quote.fee == 0
                            ? 'Free delivery to your area'
                            : 'Delivery ${sle(quote.fee!)}, paid to the rider in cash',
                        SaloneColors.success
                      )
                    : (
                        Icons.chat_outlined,
                        'Delivery fee agreed with the shop (paid in cash)',
                        SaloneColors.textSecondary
                      );
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 6),
        Expanded(
            child: Text(text,
                style: GoogleFonts.inter(
                    fontSize: 12, fontWeight: FontWeight.w600, color: color))),
      ]),
    );
  }

  Widget _buildVendorGroupCard(String vendorName, List<CartItem> items,
      {ShopDeliveryQuote? quote, bool hasArea = false}) {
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
                (product.trackInventory &&
                    item.quantity > product.stockQuantity);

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
          _deliveryFeeLine(quote, hasArea),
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
    final total = (context.read<CartNotifier>().subtotal - _promoDiscount)
        .clamp(0.0, double.infinity);
    final balance = _walletBalance;
    final short = balance != null && balance < total;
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
                child: const Icon(Icons.account_balance_wallet_rounded,
                    color: Colors.white),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'SaloneMarket wallet',
                      style: GoogleFonts.manrope(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: SaloneColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      balance == null
                          ? 'Balance unavailable'
                          : 'Balance: ${sle(balance)}',
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: short
                            ? SaloneColors.error
                            : SaloneColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: () async {
                  await showTopupSheet(context,
                      suggestedAmount: short ? total - balance : null);
                  _loadBalance();
                },
                child: const Text('Top up'),
              ),
            ],
          ),
        ),
        if (short) ...[
          const SizedBox(height: 6),
          Text(
            'You need ${sle(total - balance)} more. Top up with Orange Money or Africell Money.',
            style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: SaloneColors.error),
          ),
        ],
        const SizedBox(height: 10),
        const MoneyProtectedNote(),
      ],
    );
  }

  Widget _buildPlaceOrderBar({
    required CartNotifier cartNotifier,
    required CheckoutNotifier checkoutNotifier,
    required bool hasUnavailable,
    required bool hasAddress,
  }) {
    final effectiveTotal =
        (cartNotifier.subtotal - _promoDiscount).clamp(0.0, double.infinity);
    final formattedTotal = effectiveTotal == effectiveTotal.roundToDouble()
        ? 'SLE ${effectiveTotal.toInt()}'
        : 'SLE ${effectiveTotal.toStringAsFixed(2)}';
    final String? blocker = hasUnavailable
        ? 'Adjust items that exceed stock to continue.'
        : (!hasAddress
            ? 'Add a delivery address to continue.'
            : (_hasUndeliverableShop
                ? "Remove items from shops that don't deliver to your area."
                : null));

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
                  const Icon(Icons.info_outline_rounded,
                      size: 15, color: SaloneColors.warning),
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
                        child: Text('Pay $formattedTotal from wallet'),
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

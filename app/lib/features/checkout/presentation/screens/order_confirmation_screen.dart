import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/validators.dart';
import '../../../../core/widgets/checkout_steps.dart';
import '../../../auth/presentation/controllers/auth_notifier.dart';
import '../../../orders/data/models/customer_order_model.dart';
import '../../../orders/data/repositories/customer_orders_repository.dart';
import '../../../payment/presentation/controllers/payment_notifier.dart';
import '../../data/models/checkout_result_model.dart';

const Color _orangeBrand = Color(0xFFFF7900);
const Color _afriBrand = Color(0xFF7B2D8E);

/// Payment screen shown after an order is registered.
///
/// Live flow (Monime → Orange Money / AfriMoney):
/// 1. Customer enters their mobile money number (provider auto-detected).
/// 2. Server creates a Monime USSD payment code.
/// 3. Customer taps **Dial** (opens the phone dialer pre-filled) and approves
///    with their PIN.
/// 4. The screen polls with backoff, re-checks immediately when the customer
///    returns to the app, and shows a countdown until the code expires.
class OrderConfirmationScreen extends StatefulWidget {
  const OrderConfirmationScreen({
    super.key,
    required this.orderId,
    this.checkoutResult,
    this.paymentNotifier,
  });

  final String orderId;
  final CheckoutResult? checkoutResult;
  final PaymentNotifier? paymentNotifier;

  @override
  State<OrderConfirmationScreen> createState() =>
      _OrderConfirmationScreenState();
}

class _OrderConfirmationScreenState extends State<OrderConfirmationScreen>
    with WidgetsBindingObserver {
  late final PaymentNotifier _notifier;
  bool _internalNotifier = false;

  final TextEditingController _phoneController = TextEditingController();
  String _selectedProvider = 'orange_money';
  String? _validationError;
  late String _idempotencyKey;
  CustomerOrder? _hydratedOrder;

  // Polling / countdown state
  Timer? _ticker;
  DateTime? _pendingSince;
  DateTime _nextPollAt = DateTime.now();
  bool _pollInFlight = false;
  bool _isCheckingStatus = false;
  bool _celebrated = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _idempotencyKey = _generateIdempotencyKey();
    if (widget.paymentNotifier != null) {
      _notifier = widget.paymentNotifier!;
    } else {
      _notifier = PaymentNotifier();
      _internalNotifier = true;
    }
    _notifier.addListener(_onNotifierChanged);
    _phoneController.addListener(_onPhoneChanged);

    // Pre-fill saved profile phone when available (AuthNotifier may be absent in tests).
    try {
      final savedPhone = context.read<AuthNotifier>().profile?.phone;
      if (savedPhone != null && savedPhone.trim().isNotEmpty) {
        _phoneController.text = savedPhone.trim();
        final detected = Validators.detectMobileMoneyProvider(savedPhone);
        if (detected != null) _selectedProvider = detected;
      }
    } catch (_) {}

    // Opened from My Orders (no CheckoutResult): hydrate totals + payment state.
    if (widget.checkoutResult == null && widget.orderId.isNotEmpty) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _hydrateExistingOrder());
    }
  }

  Future<void> _hydrateExistingOrder() async {
    final repo = CustomerOrdersRepository();
    if (!repo.isReady) return;
    final order = await repo.getOrderById(widget.orderId);
    if (!mounted) return;
    if (order != null) setState(() => _hydratedOrder = order);
    await _notifier.syncFromExistingOrder(widget.orderId);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Customer usually leaves the app to dial the USSD code. Check right away
    // when they come back instead of waiting for the next poll.
    if (state == AppLifecycleState.resumed && _notifier.isPendingOrTimeout) {
      _pollNow();
    }
  }

  void _onPhoneChanged() {
    final detected =
        Validators.detectMobileMoneyProvider(_phoneController.text);
    if (detected != null && detected != _selectedProvider && mounted) {
      setState(() => _selectedProvider = detected);
    }
    if (_validationError != null && mounted) {
      setState(() => _validationError = null);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    _notifier.removeListener(_onNotifierChanged);
    _phoneController.removeListener(_onPhoneChanged);
    _phoneController.dispose();
    if (_internalNotifier) _notifier.dispose();
    super.dispose();
  }

  String _generateIdempotencyKey() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  // ── Polling ────────────────────────────────────────────────────────────────

  void _onNotifierChanged() {
    if (!mounted) return;
    if (_notifier.isPendingOrTimeout) {
      _startTicker();
    } else {
      _stopTicker();
    }
    if (_notifier.isSucceeded && !_celebrated) {
      _celebrated = true;
      HapticFeedback.mediumImpact();
    }
  }

  void _startTicker() {
    if (_ticker?.isActive ?? false) return;
    _pendingSince ??= DateTime.now();
    _nextPollAt = DateTime.now().add(const Duration(seconds: 5));
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
  }

  void _stopTicker() {
    _ticker?.cancel();
    _ticker = null;
    _pendingSince = null;
  }

  /// Back off from 5s → 10s → 20s so a long-pending payment doesn't hammer
  /// the server or Monime, while still feeling instant at the start.
  Duration get _pollInterval {
    final elapsed = DateTime.now().difference(_pendingSince ?? DateTime.now());
    if (elapsed < const Duration(minutes: 1)) return const Duration(seconds: 5);
    if (elapsed < const Duration(minutes: 3))
      return const Duration(seconds: 10);
    return const Duration(seconds: 20);
  }

  void _onTick() {
    if (!mounted || !_notifier.isPendingOrTimeout) {
      _stopTicker();
      return;
    }
    // Rebuild for the expiry countdown.
    setState(() {});
    if (!_pollInFlight && DateTime.now().isAfter(_nextPollAt)) {
      _pollNow();
    }
  }

  Future<void> _pollNow() async {
    if (_pollInFlight) return;
    _pollInFlight = true;
    try {
      await _notifier.refreshOrderStatus(widget.orderId);
    } finally {
      _pollInFlight = false;
      _nextPollAt = DateTime.now().add(_pollInterval);
    }
  }

  Future<void> _handleManualStatusCheck() async {
    setState(() => _isCheckingStatus = true);
    await _pollNow();
    if (!mounted) return;
    setState(() => _isCheckingStatus = false);
    if (_notifier.isPendingOrTimeout) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Not confirmed yet. If you approved with your PIN, it can take a minute.',
          ),
        ),
      );
    }
  }

  // ── Actions ────────────────────────────────────────────────────────────────

  double? get _effectiveTotal {
    final result = widget.checkoutResult;
    if (result != null && result.total > 0) return result.total;
    if (_hydratedOrder != null && _hydratedOrder!.total > 0) {
      return _hydratedOrder!.total;
    }
    return null;
  }

  Future<void> _handlePayment() async {
    FocusScope.of(context).unfocus();
    final phone = _phoneController.text.trim();
    if (Validators.validatePhone(phone, required: true) != null) {
      setState(() {
        _validationError =
            'Enter a valid Sierra Leone mobile money number (e.g. 076 123 456).';
      });
      return;
    }
    setState(() => _validationError = null);

    // Only a payment the server definitively recorded as failed gets a fresh
    // idempotency key. After a dropped connection we replay the same key so a
    // payment that did reach Monime can never be charged twice.
    if (_notifier.serverDeclined) {
      _idempotencyKey = _generateIdempotencyKey();
    }

    await _notifier.processPayment(
      customerOrderId: widget.orderId,
      method: PaymentMethod.mobileMoney,
      provider: _selectedProvider,
      phoneNumber: phone,
      idempotencyKey: _idempotencyKey,
      expectedAmount: _effectiveTotal,
    );
  }

  Future<void> _dialUssd(String code) async {
    final uri = Uri.parse('tel:${code.replaceAll('#', '%23')}');
    final launched = await launchUrl(uri);
    if (!launched && mounted) {
      await _copyCode(code,
          message:
              'Could not open the dialer. Code copied — dial it manually.');
    }
  }

  Future<void> _copyCode(String code, {String? message}) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message ?? 'USSD code copied')),
    );
  }

  String get _shortOrderNumber {
    final id = widget.orderId;
    return '#${(id.length > 8 ? id.substring(0, 8) : id).toUpperCase()}';
  }

  String _providerLabel(String id) =>
      id == 'afrimoney' ? 'AfriMoney' : 'Orange Money';

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final result = widget.checkoutResult;
    final totalText = (result != null && result.total > 0)
        ? result.formattedTotal
        : (_hydratedOrder != null && _hydratedOrder!.total > 0
            ? _hydratedOrder!.formattedTotal
            : null);
    final vendorOrderCount = (result?.vendorOrderIds.isNotEmpty ?? false)
        ? result!.vendorOrderIds.length
        : (_hydratedOrder?.vendorOrders.length ?? 0);

    return ListenableBuilder(
      listenable: _notifier,
      builder: (context, _) {
        final isPaid = _notifier.isSucceeded;
        final isProcessing = _notifier.isProcessing;
        final isFailed = _notifier.isFailed;
        final isPending = _notifier.isPendingOrTimeout;

        return Scaffold(
          backgroundColor: SaloneMarketTheme.surface,
          appBar: AppBar(
            title: Text(
              isPaid ? 'Payment Successful' : 'Order Placed',
              style: GoogleFonts.plusJakartaSans(
                fontWeight: FontWeight.w700,
                fontSize: 18,
              ),
            ),
            automaticallyImplyLeading: false,
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(52),
              child: CheckoutSteps(current: 2, completed: isPaid),
            ),
          ),
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildHeader(
                    isPaid: isPaid,
                    isFailed: isFailed,
                    isPending: isPending,
                  ),
                  const SizedBox(height: 20),
                  _buildOrderCard(totalText, vendorOrderCount),
                  const SizedBox(height: 16),
                  if (!isPaid && !isPending) ...[
                    _buildPaymentForm(
                        isProcessing: isProcessing, isFailed: isFailed),
                    const SizedBox(height: 16),
                  ],
                  if (isPending) ...[
                    _buildPendingCard(),
                    const SizedBox(height: 16),
                  ],
                  if (isFailed && _notifier.errorMessage != null) ...[
                    _buildNotice(
                      icon: Icons.error_outline,
                      color: Colors.red,
                      text: _notifier.errorMessage!,
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (isPaid) ...[
                    _buildNotice(
                      icon: Icons.verified_outlined,
                      color: Colors.green,
                      text: _notifier.lastResult?.isSimulated == true
                          ? 'Test-mode payment confirmed. No real money was moved.'
                          : 'Payment received. Your order has been sent to the seller(s) for processing.',
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (!isPaid && !isPending) ...[
                    _primaryButton(
                      label: isFailed
                          ? 'Retry Payment'
                          : (totalText != null ? 'Pay $totalText' : 'Pay Now'),
                      color: SaloneMarketTheme.primary,
                      loading: isProcessing,
                      onPressed: isProcessing ? null : _handlePayment,
                    ),
                    const SizedBox(height: 10),
                    _buildTrustLine(),
                    const SizedBox(height: 12),
                  ],
                  if (isPending) ...[
                    _primaryButton(
                      label: _isCheckingStatus
                          ? 'Checking Payment Status...'
                          : "I've Paid — Check Status",
                      icon: Icons.refresh_rounded,
                      color: SaloneMarketTheme.primary,
                      loading: _isCheckingStatus,
                      onPressed:
                          _isCheckingStatus ? null : _handleManualStatusCheck,
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (isPaid) ...[
                    _primaryButton(
                      label: 'View Order Receipt',
                      icon: Icons.receipt_long,
                      color: SaloneMarketTheme.primary,
                      onPressed: () => context.push(
                        Routes.receipt.replaceAll(':orderId', widget.orderId),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 50,
                      child: OutlinedButton.icon(
                        style: _outlinedStyle,
                        onPressed: () => context.push(
                          Routes.orderTracking
                              .replaceAll(':orderId', widget.orderId),
                        ),
                        icon:
                            const Icon(Icons.local_shipping_outlined, size: 20),
                        label: Text('Track Order', style: _buttonText),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (!isPaid && !isPending)
                    TextButton(
                      onPressed: () => context.go(Routes.orders),
                      child: Text(
                        'Pay later from My Orders',
                        style: GoogleFonts.dmSans(
                          fontWeight: FontWeight.w600,
                          color: SaloneMarketTheme.muted,
                        ),
                      ),
                    ),
                  SizedBox(
                    height: 50,
                    child: OutlinedButton(
                      style: _outlinedStyle,
                      onPressed: () => context.go(Routes.home),
                      child: Text('Continue Shopping', style: _buttonText),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  TextStyle get _buttonText =>
      GoogleFonts.plusJakartaSans(fontSize: 15, fontWeight: FontWeight.w700);

  ButtonStyle get _outlinedStyle => OutlinedButton.styleFrom(
        foregroundColor: SaloneMarketTheme.primary,
        side: const BorderSide(color: SaloneMarketTheme.border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      );

  Widget _primaryButton({
    required String label,
    required Color color,
    required VoidCallback? onPressed,
    IconData? icon,
    bool loading = false,
  }) {
    final child = loading
        ? const SizedBox(
            height: 22,
            width: 22,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
            ),
          )
        : Text(label, style: _buttonText);
    final style = ElevatedButton.styleFrom(
      backgroundColor: color,
      foregroundColor: Colors.white,
      disabledBackgroundColor: color.withValues(alpha: 0.6),
      disabledForegroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    );
    return SizedBox(
      height: 52,
      child: icon == null || loading
          ? ElevatedButton(style: style, onPressed: onPressed, child: child)
          : ElevatedButton.icon(
              style: style,
              onPressed: onPressed,
              icon: Icon(icon, size: 20),
              label: child,
            ),
    );
  }

  Widget _buildHeader({
    required bool isPaid,
    required bool isFailed,
    required bool isPending,
  }) {
    final MaterialColor tint;
    final IconData icon;
    final String title;
    final String statusText;
    if (isPaid) {
      tint = Colors.green;
      icon = Icons.check_circle_rounded;
      title = 'Payment Confirmed!';
      statusText = 'Status: Confirmed & Paid';
    } else if (isFailed) {
      tint = Colors.red;
      icon = Icons.error_outline_rounded;
      title = 'Order Registered!';
      statusText = 'Status: Payment Failed';
    } else if (isPending) {
      tint = Colors.amber;
      icon = Icons.hourglass_top_rounded;
      title = 'Waiting for your approval';
      statusText = 'Status: Payment Processing';
    } else {
      tint = Colors.blue;
      icon = Icons.shopping_bag_rounded;
      title = 'Order Registered!';
      statusText = 'Status: Pending Payment';
    }

    return Column(
      children: [
        TweenAnimationBuilder<double>(
          key: ValueKey(icon),
          tween: Tween(begin: 0.6, end: 1),
          duration: const Duration(milliseconds: 420),
          curve: Curves.easeOutBack,
          builder: (context, scale, child) =>
              Transform.scale(scale: scale, child: child),
          child: Container(
            width: 88,
            height: 88,
            decoration:
                BoxDecoration(color: tint.shade50, shape: BoxShape.circle),
            alignment: Alignment.center,
            child: Container(
              width: 64,
              height: 64,
              decoration:
                  BoxDecoration(color: tint.shade100, shape: BoxShape.circle),
              child: Icon(icon, size: 38, color: tint.shade700),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          title,
          textAlign: TextAlign.center,
          style: GoogleFonts.plusJakartaSans(
            fontWeight: FontWeight.w700,
            fontSize: 22,
            color: SaloneMarketTheme.primary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          statusText,
          textAlign: TextAlign.center,
          style: GoogleFonts.dmSans(
            fontWeight: FontWeight.w600,
            fontSize: 14,
            color: tint.shade800,
          ),
        ),
      ],
    );
  }

  Widget _buildOrderCard(String? totalText, int vendorOrderCount) {
    final txRef = _notifier.lastResult?.transactionReference;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: SaloneMarketTheme.background,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: SaloneMarketTheme.border),
      ),
      child: Column(
        children: [
          _kv(
            'Order number',
            _shortOrderNumber,
            onTap: () => _copyCode(widget.orderId, message: 'Order ID copied'),
          ),
          if (vendorOrderCount > 0) ...[
            const SizedBox(height: 8),
            _kv(
              'Sellers',
              vendorOrderCount == 1 ? '1 shop' : '$vendorOrderCount shops',
            ),
          ],
          if (totalText != null) ...[
            const Divider(height: 22),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    _notifier.isSucceeded ? 'Amount paid' : 'Amount to pay',
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.dmSans(
                        fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  flex: 2,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Text(
                      totalText,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: SaloneMarketTheme.primary,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (txRef != null) ...[
            const Divider(height: 22),
            _kv('Transaction ref', txRef,
                onTap: () => _copyCode(txRef, message: 'Reference copied')),
          ],
        ],
      ),
    );
  }

  Widget _kv(String label, String value, {VoidCallback? onTap}) {
    final valueWidget = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            value,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.plusJakartaSans(
              fontWeight: FontWeight.w700,
              fontSize: 13,
              color: SaloneMarketTheme.primary,
            ),
          ),
        ),
        if (onTap != null) ...[
          const SizedBox(width: 4),
          const Icon(Icons.copy_rounded,
              size: 14, color: SaloneMarketTheme.muted),
        ],
      ],
    );
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label,
            style: GoogleFonts.dmSans(
                fontSize: 13, color: SaloneMarketTheme.muted)),
        const SizedBox(width: 12),
        Flexible(
          child: onTap == null
              ? valueWidget
              : InkWell(
                  onTap: onTap,
                  borderRadius: BorderRadius.circular(6),
                  child: valueWidget),
        ),
      ],
    );
  }

  Widget _buildPaymentForm(
      {required bool isProcessing, required bool isFailed}) {
    final detected =
        Validators.detectMobileMoneyProvider(_phoneController.text);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: SaloneMarketTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            isFailed ? 'Try again with Mobile Money' : 'Pay with Mobile Money',
            style: GoogleFonts.plusJakartaSans(
              fontWeight: FontWeight.w700,
              fontSize: 15,
              color: SaloneMarketTheme.primary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Choose your wallet and enter the number you will pay from.',
            style: GoogleFonts.dmSans(
                fontSize: 12, color: SaloneMarketTheme.muted),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _buildProviderChip(
                  id: 'orange_money',
                  label: 'Orange Money',
                  brand: _orangeBrand,
                  enabled: !isProcessing,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildProviderChip(
                  id: 'afrimoney',
                  label: 'AfriMoney',
                  brand: _afriBrand,
                  enabled: !isProcessing,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _phoneController,
            keyboardType: TextInputType.phone,
            enabled: !isProcessing,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]')),
              LengthLimitingTextInputFormatter(16),
            ],
            decoration: InputDecoration(
              labelText: 'Mobile Money Phone Number',
              hintText: 'e.g. 076 123 456',
              prefixIcon: const Icon(Icons.dialpad),
              errorText: _validationError,
              helperText: detected != null
                  ? '${_providerLabel(detected)} number detected'
                  : null,
              border:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProviderChip({
    required String id,
    required String label,
    required Color brand,
    required bool enabled,
  }) {
    final isSelected = _selectedProvider == id;
    return Semantics(
      selected: isSelected,
      button: true,
      label: label,
      child: InkWell(
        onTap: enabled ? () => setState(() => _selectedProvider = id) : null,
        borderRadius: BorderRadius.circular(12),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
          decoration: BoxDecoration(
            color: isSelected
                ? brand.withValues(alpha: 0.08)
                : SaloneMarketTheme.background,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isSelected ? brand : SaloneMarketTheme.border,
              width: isSelected ? 1.6 : 1,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(color: brand, shape: BoxShape.circle),
                child: const Icon(Icons.account_balance_wallet,
                    size: 12, color: Colors.white),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.dmSans(
                    fontSize: 13,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                    color: isSelected
                        ? SaloneMarketTheme.textPrimary
                        : SaloneMarketTheme.textSecondary,
                  ),
                ),
              ),
              if (isSelected) ...[
                const SizedBox(width: 4),
                Icon(Icons.check_circle, size: 16, color: brand),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTrustLine() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        const Icon(Icons.lock_outline,
            size: 14, color: SaloneMarketTheme.muted),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            'Secured by Monime. You approve with your PIN on your phone — we never see it.',
            textAlign: TextAlign.center,
            style: GoogleFonts.dmSans(
                fontSize: 11, color: SaloneMarketTheme.muted),
          ),
        ),
      ],
    );
  }

  Widget _buildPendingCard() {
    final code = _notifier.ussdCode;
    final expiresAt = _notifier.expiresAt;
    final remaining = expiresAt?.difference(DateTime.now());
    final expired = remaining != null && remaining.isNegative;

    if (code == null) {
      return _buildNotice(
        icon: Icons.sync,
        color: Colors.amber,
        text: _notifier.errorMessage ??
            'We are confirming your payment request with your mobile money provider. This usually takes a few seconds.',
        trailing: const SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.amber.shade50,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.amber.shade300),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Approve via USSD on your phone',
            style: GoogleFonts.plusJakartaSans(
              fontWeight: FontWeight.w700,
              fontSize: 15,
              color: Colors.amber.shade900,
            ),
          ),
          const SizedBox(height: 12),
          _step(1, 'Dial this code from the phone with your wallet'),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.amber.shade200),
            ),
            child: SelectableText(
              code,
              textAlign: TextAlign.center,
              style: GoogleFonts.plusJakartaSans(
                fontWeight: FontWeight.w800,
                fontSize: 22,
                letterSpacing: 1.5,
                color: SaloneMarketTheme.primary,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.green.shade700,
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(46),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: expired ? null : () => _dialUssd(code),
                  icon: const Icon(Icons.call, size: 18),
                  label: Text('Dial Now',
                      style: _buttonText.copyWith(fontSize: 14)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: SaloneMarketTheme.primary,
                    minimumSize: const Size.fromHeight(46),
                    side: BorderSide(color: Colors.amber.shade400),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: () => _copyCode(code),
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  label:
                      Text('Copy', style: _buttonText.copyWith(fontSize: 14)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _step(2, 'Enter your Mobile Money PIN to approve the payment'),
          const SizedBox(height: 8),
          _step(3, 'Come back here — we confirm automatically'),
          const SizedBox(height: 14),
          Row(
            children: [
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.amber.shade900,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Waiting for confirmation…',
                  style: GoogleFonts.dmSans(
                      fontSize: 12, color: Colors.amber.shade900),
                ),
              ),
              if (remaining != null)
                Text(
                  expired
                      ? 'Code expired'
                      : 'Expires in ${_formatDuration(remaining)}',
                  style: GoogleFonts.dmSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color:
                        expired ? Colors.red.shade700 : Colors.amber.shade900,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  String _formatDuration(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Widget _step(int n, String text) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 22,
          height: 22,
          alignment: Alignment.center,
          decoration: BoxDecoration(
              color: Colors.amber.shade700, shape: BoxShape.circle),
          child: Text(
            '$n',
            style: GoogleFonts.dmSans(
                fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              text,
              style: GoogleFonts.dmSans(
                  fontSize: 13, color: Colors.amber.shade900),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildNotice({
    required IconData icon,
    required MaterialColor color,
    required String text,
    Widget? trailing,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.shade50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.shade200),
      ),
      child: Row(
        children: [
          Icon(icon, size: 20, color: color.shade800),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text,
                style: GoogleFonts.dmSans(fontSize: 13, color: color.shade900)),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing],
        ],
      ),
    );
  }
}

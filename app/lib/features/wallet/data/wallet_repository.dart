import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/constants/app_constants.dart';

double _num(dynamic v) =>
    v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0.0;
DateTime _date(dynamic v) =>
    DateTime.tryParse('${v ?? ''}')?.toLocal() ?? DateTime.now();

/// Friendly text from a database or function error. Database functions raise
/// customer-readable messages, so those are shown as they are.
String friendlyError(Object e) {
  if (e is PostgrestException) return e.message;
  if (e is FunctionException) {
    final d = e.details;
    if (d is Map && d['error'] != null) return d['error'].toString();
    if (d is Map && d['message'] != null) return d['message'].toString();
    return 'Something went wrong (${e.status}). Please try again.';
  }
  final s = e.toString();
  if (s.contains('SocketException') || s.contains('Failed host lookup')) {
    return 'No internet connection. Check your data or Wi-Fi.';
  }
  return 'Something went wrong. Please try again.';
}

class WalletSummary {
  const WalletSummary({required this.balance, required this.isFrozen});
  final double balance;
  final bool isFrozen;
}

class WalletTransaction {
  WalletTransaction.fromMap(Map<String, dynamic> m)
      : id = '${m['id']}',
        type = '${m['type']}',
        amount = _num(m['amount']),
        balanceAfter = _num(m['balance_after']),
        description = '${m['description'] ?? ''}',
        reference = '${m['reference'] ?? ''}',
        createdAt = _date(m['created_at']);
  final String id, type, description, reference;
  final double amount, balanceAfter;
  final DateTime createdAt;
}

class TopupState {
  TopupState.fromMap(Map<String, dynamic> m)
      : id = '${m['topup_id'] ?? m['id']}',
        status = '${m['status']}',
        amount = _num(m['amount']),
        ussdCode = m['ussd_code']?.toString(),
        message = m['message']?.toString(),
        failureReason = m['failure_reason']?.toString(),
        expiresAt = m['expires_at'] == null ? null : _date(m['expires_at']);
  final String id, status;
  final double amount;
  final String? ussdCode, message, failureReason;
  final DateTime? expiresAt;
  bool get isDone =>
      status == 'succeeded' || status == 'failed' || status == 'expired';
}

class Withdrawal {
  Withdrawal.fromMap(Map<String, dynamic> m)
      : id = '${m['id']}',
        reference = '${m['reference']}',
        userId = '${m['user_id']}',
        amount = _num(m['amount']),
        provider = '${m['provider']}',
        phone = '${m['phone_number']}',
        status = '${m['status']}',
        failureReason = m['failure_reason']?.toString(),
        customerName = (m['profiles'] is Map)
            ? m['profiles']['full_name']?.toString()
            : null,
        createdAt = _date(m['created_at']);
  final String id, reference, userId, provider, phone, status;
  final double amount;
  final String? failureReason, customerName;
  final DateTime createdAt;
}

class DeliveryCode {
  DeliveryCode.fromMap(Map<String, dynamic> m)
      : vendorOrderId = '${m['vendor_order_id']}',
        code = '${m['code']}',
        createdAt = _date(m['created_at']),
        shopName =
            (m['vendor_orders'] is Map && m['vendor_orders']['vendors'] is Map)
                ? '${m['vendor_orders']['vendors']['shop_name']}'
                : 'Shop',
        orderStatus = (m['vendor_orders'] is Map)
            ? '${m['vendor_orders']['status']}'
            : '',
        amount = (m['vendor_orders'] is Map)
            ? _num(m['vendor_orders']['subtotal'])
            : 0,
        customerOrderId = (m['vendor_orders'] is Map)
            ? '${m['vendor_orders']['customer_order_id']}'
            : '';
  final String vendorOrderId, code, shopName, orderStatus, customerOrderId;
  final double amount;
  final DateTime createdAt;
}

class PromoPreview {
  PromoPreview.fromMap(Map<String, dynamic> m)
      : valid = m['valid'] == true,
        code = m['code']?.toString(),
        vendorId = m['vendor_id']?.toString(),
        shopName = m['shop_name']?.toString(),
        discount = _num(m['discount_amount']),
        message = '${m['message'] ?? ''}',
        // Every shop in the cart this code applies to (checkout applies it
        // to all of them). Older servers send a single shop only.
        shops = m['shops'] is List
            ? [
                for (final s in m['shops'] as List)
                  if (s is Map)
                    PromoPreview._shop(
                        Map<String, dynamic>.from(s), m['message'])
              ]
            : const [];

  PromoPreview._shop(Map<String, dynamic> s, Object? msg)
      : valid = true,
        code = s['code']?.toString(),
        vendorId = s['vendor_id']?.toString(),
        shopName = s['shop_name']?.toString(),
        discount = _num(s['discount_amount']),
        message = '${msg ?? ''}',
        shops = const [];

  final bool valid;
  final String? code, vendorId, shopName;
  final double discount;
  final String message;
  final List<PromoPreview> shops;

  /// One entry per shop the code applies to.
  List<PromoPreview> get perShop =>
      shops.isNotEmpty ? shops : [if (vendorId != null) this];
}

class Promotion {
  Promotion.fromMap(Map<String, dynamic> m)
      : id = '${m['id']}',
        code = '${m['code']}',
        description = m['description']?.toString(),
        discountType = '${m['discount_type']}',
        discountValue = _num(m['discount_value']),
        minOrder = _num(m['min_order_amount']),
        maxDiscount = m['max_discount_amount'] == null
            ? null
            : _num(m['max_discount_amount']),
        startsAt = _date(m['starts_at']),
        expiresAt = m['expires_at'] == null ? null : _date(m['expires_at']),
        usageLimit = m['usage_limit'] as int?,
        perCustomerLimit = (m['per_customer_limit'] as int?) ?? 1,
        usedCount = (m['used_count'] as int?) ?? 0,
        isActive = m['is_active'] == true;
  final String id, code, discountType;
  final String? description;
  final double discountValue, minOrder;
  final double? maxDiscount;
  final DateTime startsAt;
  final DateTime? expiresAt;
  final int? usageLimit;
  final int perCustomerLimit, usedCount;
  final bool isActive;

  bool get isExpired =>
      expiresAt != null && expiresAt!.isBefore(DateTime.now());
  bool get isUsedUp => usageLimit != null && usedCount >= usageLimit!;
  bool get isScheduled => startsAt.isAfter(DateTime.now());
  String get label => discountType == 'percentage'
      ? '${discountValue % 1 == 0 ? discountValue.toInt() : discountValue}% off'
      : 'SLE ${discountValue.toStringAsFixed(2)} off';
}

class RefundCase {
  RefundCase.fromMap(Map<String, dynamic> m)
      : id = '${m['id']}',
        vendorOrderId = '${m['vendor_order_id']}',
        kind = '${m['kind']}',
        openedBy = '${m['opened_by']}',
        reason = '${m['reason']}',
        status = '${m['status']}',
        vendorResponse = m['vendor_response']?.toString(),
        adminNotes = m['admin_notes']?.toString(),
        amount = (m['vendor_orders'] is Map)
            ? _num(m['vendor_orders']['subtotal'])
            : 0,
        orderStatus = (m['vendor_orders'] is Map)
            ? '${m['vendor_orders']['status']}'
            : '',
        shopName =
            (m['vendor_orders'] is Map && m['vendor_orders']['vendors'] is Map)
                ? '${m['vendor_orders']['vendors']['shop_name']}'
                : '',
        createdAt = _date(m['created_at']);
  final String id,
      vendorOrderId,
      kind,
      openedBy,
      reason,
      status,
      orderStatus,
      shopName;
  final String? vendorResponse, adminNotes;
  final double amount;
  final DateTime createdAt;
  bool get isOpen => status == 'pending' || status == 'escalated';
}

/// All wallet, protected-payment and promo calls. Every money change happens
/// in a database function; this class never writes balances.
class WalletRepository {
  SupabaseClient get _db {
    if (!AppConstants.isSupabaseConfigured)
      throw StateError('Supabase is not configured.');
    return Supabase.instance.client;
  }

  String? get _uid => _db.auth.currentUser?.id;

  // ── Wallet ──────────────────────────────────────────────────────────────
  Future<WalletSummary> getWallet() async {
    final row = await _db
        .from('wallets')
        .select('balance, is_frozen')
        .eq('user_id', _uid!)
        .maybeSingle();
    return WalletSummary(
        balance: _num(row?['balance']), isFrozen: row?['is_frozen'] == true);
  }

  Future<List<WalletTransaction>> getTransactions({int limit = 50}) async {
    final rows = await _db
        .from('wallet_transactions')
        .select()
        .eq('user_id', _uid!)
        .order('created_at', ascending: false)
        .limit(limit);
    return (rows as List)
        .map((r) => WalletTransaction.fromMap(r as Map<String, dynamic>))
        .toList();
  }

  Future<TopupState> startTopup({
    required double amount,
    required String provider,
    String? phone,
    required String idempotencyKey,
  }) async {
    final res = await _db.functions.invoke('wallet-topup', body: {
      'action': 'create',
      'amount': amount,
      'provider': provider,
      if (phone != null && phone.trim().isNotEmpty)
        'phone_number': phone.trim(),
      'idempotency_key': idempotencyKey,
    });
    return TopupState.fromMap(Map<String, dynamic>.from(res.data as Map));
  }

  Future<TopupState> checkTopup(String topupId) async {
    final res = await _db.functions.invoke('wallet-topup',
        body: {'action': 'status', 'topup_id': topupId});
    return TopupState.fromMap(Map<String, dynamic>.from(res.data as Map));
  }

  Future<List<Withdrawal>> getMyWithdrawals() async {
    final rows = await _db
        .from('wallet_withdrawals')
        .select()
        .eq('user_id', _uid!)
        .order('created_at', ascending: false)
        .limit(20);
    return (rows as List)
        .map((r) => Withdrawal.fromMap(r as Map<String, dynamic>))
        .toList();
  }

  Future<Map<String, dynamic>> requestWithdrawal({
    required double amount,
    required String provider,
    required String phone,
  }) async {
    final res = await _db.rpc('request_wallet_withdrawal',
        params: {'p_amount': amount, 'p_provider': provider, 'p_phone': phone});
    return Map<String, dynamic>.from(res as Map);
  }

  // ── Checkout ────────────────────────────────────────────────────────────
  Future<PromoPreview> previewPromo(String code) async {
    final res = await _db.rpc('preview_promo_code', params: {'p_code': code});
    return PromoPreview.fromMap(Map<String, dynamic>.from(res as Map));
  }

  Future<Map<String, dynamic>> walletCheckout({
    required String idempotencyKey,
    String? addressId,
    String? notes,
    List<String> promoCodes = const [],
    Map<String, dynamic>? delivery,
  }) async {
    final res = await _db.rpc('wallet_checkout', params: {
      'p_idempotency_key': idempotencyKey,
      'p_shipping_address_id': addressId,
      'p_notes': (notes == null || notes.trim().isEmpty) ? null : notes.trim(),
      'p_promo_codes': promoCodes.isEmpty ? null : promoCodes,
      'p_delivery': delivery,
    });
    return Map<String, dynamic>.from(res as Map);
  }

  // ── Delivery codes & refunds (customer) ─────────────────────────────────
  Future<List<DeliveryCode>> getDeliveryCodes() async {
    final rows = await _db
        .from('delivery_codes')
        .select(
            'vendor_order_id, code, created_at, vendor_orders(status, subtotal, customer_order_id, vendors(shop_name))')
        .eq('customer_id', _uid!)
        .order('created_at', ascending: false);
    return (rows as List)
        .map((r) => DeliveryCode.fromMap(r as Map<String, dynamic>))
        .toList();
  }

  Future<String?> getDeliveryCode(String vendorOrderId) async {
    final row = await _db
        .from('delivery_codes')
        .select('code')
        .eq('vendor_order_id', vendorOrderId)
        .maybeSingle();
    return row?['code']?.toString();
  }

  Future<Map<String, dynamic>> cancelVendorOrder(
      String vendorOrderId, String reason) async {
    final res = await _db.rpc('customer_cancel_vendor_order',
        params: {'p_vendor_order_id': vendorOrderId, 'p_reason': reason});
    return Map<String, dynamic>.from(res as Map);
  }

  Future<List<RefundCase>> getRefundCases(
      {String? vendorOrderId, bool openOnly = false}) async {
    var q = _db
        .from('refund_requests')
        .select('*, vendor_orders(status, subtotal, vendors(shop_name))');
    if (vendorOrderId != null) q = q.eq('vendor_order_id', vendorOrderId);
    if (openOnly) q = q.inFilter('status', ['pending', 'escalated']);
    final rows = await q.order('created_at', ascending: false).limit(100);
    return (rows as List)
        .map((r) => RefundCase.fromMap(r as Map<String, dynamic>))
        .toList();
  }

  // ── Vendor ──────────────────────────────────────────────────────────────
  Future<Map<String, dynamic>> confirmDelivery(
      String vendorOrderId, String code) async {
    final res = await _db.rpc('vendor_confirm_delivery',
        params: {'p_vendor_order_id': vendorOrderId, 'p_code': code});
    return Map<String, dynamic>.from(res as Map);
  }

  Future<Map<String, dynamic>> vendorCancel(
      String vendorOrderId, String reason) async {
    final res = await _db.rpc('vendor_cancel_order',
        params: {'p_vendor_order_id': vendorOrderId, 'p_reason': reason});
    return Map<String, dynamic>.from(res as Map);
  }

  Future<Map<String, dynamic>> respondRefund(
      String requestId, bool accept, String? note) async {
    final res = await _db.rpc('vendor_respond_refund_request', params: {
      'p_request_id': requestId,
      'p_accept': accept,
      'p_note': note
    });
    return Map<String, dynamic>.from(res as Map);
  }

  Future<Map<String, dynamic>> openDispute(
      String vendorOrderId, String reason) async {
    final res = await _db.rpc('vendor_open_dispute',
        params: {'p_vendor_order_id': vendorOrderId, 'p_reason': reason});
    return Map<String, dynamic>.from(res as Map);
  }

  Future<List<Promotion>> getMyPromotions() async {
    final rows = await _db
        .from('promotions')
        .select()
        .isFilter('deleted_at', null)
        .not('vendor_id', 'is', null)
        .order('created_at', ascending: false);
    return (rows as List)
        .map((r) => Promotion.fromMap(r as Map<String, dynamic>))
        .toList();
  }

  Future<void> savePromotion({
    String? id,
    required String code,
    String? description,
    required String discountType,
    required double discountValue,
    double minOrder = 0,
    double? maxDiscount,
    DateTime? startsAt,
    DateTime? expiresAt,
    int? usageLimit,
    int perCustomerLimit = 1,
    bool isActive = true,
  }) async {
    await _db.rpc('vendor_save_promotion', params: {
      'p_promotion_id': id,
      'p_code': code,
      'p_description': description,
      'p_discount_type': discountType,
      'p_discount_value': discountValue,
      'p_min_order_amount': minOrder,
      'p_max_discount_amount': maxDiscount,
      'p_starts_at': startsAt?.toUtc().toIso8601String(),
      'p_expires_at': expiresAt?.toUtc().toIso8601String(),
      'p_usage_limit': usageLimit,
      'p_per_customer_limit': perCustomerLimit,
      'p_is_active': isActive,
    });
  }

  Future<void> deletePromotion(String id) =>
      _db.rpc('vendor_delete_promotion', params: {'p_promotion_id': id});

  // ── Admin ───────────────────────────────────────────────────────────────
  Future<Map<String, dynamic>> financeOverview() async {
    final res = await _db.rpc('admin_get_finance_overview');
    return Map<String, dynamic>.from(res as Map);
  }

  Future<List<Withdrawal>> adminWithdrawals({String? status}) async {
    var q =
        _db.from('wallet_withdrawals').select('*, profiles:user_id(full_name)');
    if (status != null) q = q.eq('status', status);
    final rows = await q.order('created_at', ascending: false).limit(100);
    return (rows as List)
        .map((r) => Withdrawal.fromMap(r as Map<String, dynamic>))
        .toList();
  }

  Future<Map<String, dynamic>> adminSendWithdrawal(String id,
      {String action = 'approve'}) async {
    final res = await _db.functions.invoke('process-withdrawal',
        body: {'action': action, 'withdrawal_id': id});
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<void> adminRejectWithdrawal(String id, String reason) =>
      _db.rpc('admin_reject_wallet_withdrawal',
          params: {'p_withdrawal_id': id, 'p_reason': reason});

  Future<Map<String, dynamic>> adminResolveCase(
      String id, String outcome, String notes) async {
    final res = await _db.rpc('admin_resolve_refund_request',
        params: {'p_request_id': id, 'p_outcome': outcome, 'p_notes': notes});
    return Map<String, dynamic>.from(res as Map);
  }
}

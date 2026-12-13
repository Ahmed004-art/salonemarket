import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/services/supabase_service.dart';
import '../models/customer_order_model.dart';

/// Repository for customer order history, details, and fulfillment tracking.
class CustomerOrdersRepository {
  CustomerOrdersRepository({SupabaseClient? client}) : _client = client;

  final SupabaseClient? _client;

  SupabaseClient get _effectiveClient {
    if (_client != null) return _client;
    if (AppConstants.isSupabaseConfigured) {
      return Supabase.instance.client;
    }
    throw StateError('Supabase is not configured.');
  }

  bool get isReady => _client != null || AppConstants.isSupabaseConfigured;

  String? get currentUserId =>
      _client?.auth.currentUser?.id ?? SupabaseService.instance.currentUserId;

  /// Fetches orders for the currently authenticated customer.
  Future<List<CustomerOrder>> getOrders({String? statusFilter}) async {
    if (!isReady) return [];
    final userId = currentUserId;
    if (userId == null) return [];

    try {
      var query = _effectiveClient
          .from('customer_orders')
          .select('''
            *,
            order_items (*),
            vendor_orders (*, vendors (shop_name, phone, whatsapp_number, profile_id)),
            payment_attempts (id, status, failure_reason, metadata, initiated_at),
            shipping_address:addresses (*)
          ''')
          .eq('customer_id', userId);

      if (statusFilter != null && statusFilter != 'all') {
        if (statusFilter == 'active') {
          // Orders still in progress. Never-paid orders count as cancelled.
          query = query.not('status', 'in', ['fulfilled', 'cancelled', 'refunded', 'payment_failed']);
        } else if (statusFilter == 'completed') {
          query = query.eq('status', 'fulfilled');
        } else if (statusFilter == 'cancelled') {
          query = query.inFilter('status', ['cancelled', 'refunded', 'payment_failed']);
        }
      }

      final response = await query.order('created_at', ascending: false);

      final List<dynamic> data = response as List<dynamic>;
      return data
          .map((item) => CustomerOrder.fromMap(item as Map<String, dynamic>))
          .where((order) => order.customerHiddenAt == null)
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Fetches full details for a single customer order.
  Future<CustomerOrder?> getOrderById(String orderId) async {
    if (!isReady) return null;
    final userId = currentUserId;
    if (userId == null) return null;

    try {
      final response = await _effectiveClient
          .from('customer_orders')
          .select('''
            *,
            order_items (*),
            vendor_orders (*, vendors (shop_name, phone, whatsapp_number, profile_id)),
            payment_attempts (id, status, failure_reason, metadata, initiated_at),
            shipping_address:addresses (*)
          ''')
          .eq('id', orderId)
          .eq('customer_id', userId)
          .maybeSingle();

      if (response == null) return null;
      return CustomerOrder.fromMap(response);
    } catch (_) {
      return null;
    }
  }

  /// Safely cancels an unpaid order (`pending` or `failed`), releasing stock atomically.
  Future<Map<String, dynamic>> cancelUnpaidOrder(
    String orderId, {
    String? reason,
  }) async {
    if (!isReady) {
      return {'success': false, 'error': 'Backend database is not configured.'};
    }
    try {
      final res = await _effectiveClient.rpc(
        'customer_cancel_unpaid_order',
        params: {
          'p_customer_order_id': orderId,
          if (reason != null && reason.trim().isNotEmpty) 'p_reason': reason.trim(),
        },
      );
      return Map<String, dynamic>.from(res as Map);
    } on PostgrestException catch (e) {
      return {'success': false, 'error': e.message};
    } catch (e) {
      return {'success': false, 'error': 'Could not cancel order: $e'};
    }
  }

  /// Removes every cancelled or never-paid order from the customer's list
  /// (records are kept). Returns how many were cleared.
  Future<int> clearCancelledOrders() async {
    final res = await _effectiveClient.rpc('customer_clear_cancelled_orders');
    return ((res as Map?)?['cleared'] as num?)?.toInt() ?? 0;
  }

  /// Soft-hides a closed (cancelled, refunded, or fulfilled) order from the customer's list.
  Future<bool> archiveOrder(String orderId) async {
    if (!isReady) return false;
    try {
      final res = await _effectiveClient.rpc(
        'customer_archive_order',
        params: {'p_customer_order_id': orderId},
      );
      return (res as Map?)?['success'] == true;
    } catch (_) {
      return false;
    }
  }
}

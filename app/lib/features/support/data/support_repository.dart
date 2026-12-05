import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/constants/app_constants.dart';

/// A customer support request stored in `public.customer_feedback`.
class SupportTicket {
  const SupportTicket({
    required this.id,
    required this.customerId,
    required this.type,
    required this.subject,
    required this.message,
    required this.status,
    required this.createdAt,
    this.customerOrderId,
    this.adminResponse,
    this.updatedAt,
    this.customerName,
    this.customerPhone,
    this.customerAvatarUrl,
  });

  factory SupportTicket.fromMap(Map<String, dynamic> map) {
    final profile = map['profiles'] as Map<String, dynamic>?;
    return SupportTicket(
      id: map['id'].toString(),
      customerId: map['customer_id'].toString(),
      customerOrderId: map['customer_order_id']?.toString(),
      type: map['type']?.toString() ?? 'general_feedback',
      subject: map['subject']?.toString() ?? '',
      message: map['message']?.toString() ?? '',
      status: map['status']?.toString() ?? 'open',
      adminResponse: map['admin_response']?.toString(),
      createdAt: DateTime.tryParse(map['created_at']?.toString() ?? '')?.toLocal() ?? DateTime.now(),
      updatedAt: DateTime.tryParse(map['updated_at']?.toString() ?? '')?.toLocal(),
      customerName: profile?['full_name']?.toString(),
      customerPhone: profile?['phone']?.toString(),
      customerAvatarUrl: profile?['avatar_url']?.toString(),
    );
  }

  final String id;
  final String customerId;
  final String? customerOrderId;
  final String type;
  final String subject;
  final String message;
  final String status;
  final String? adminResponse;
  final DateTime createdAt;
  final DateTime? updatedAt;
  final String? customerName;
  final String? customerPhone;
  final String? customerAvatarUrl;

  String get shortOrderNumber => customerOrderId == null
      ? ''
      : '#${customerOrderId!.substring(0, customerOrderId!.length >= 8 ? 8 : customerOrderId!.length).toUpperCase()}';

  static const typeLabels = {
    'general_feedback': 'General feedback',
    'product_issue': 'Product problem',
    'delivery_complaint': 'Delivery problem',
    'refund_request': 'Payment or refund',
  };

  static const statusLabels = {
    'open': 'Open',
    'under_review': 'In review',
    'resolved': 'Resolved',
    'closed': 'Closed',
  };

  String get typeLabel => typeLabels[type] ?? type;
  String get statusLabel => statusLabels[status] ?? status;
}

/// Minimal order reference for attaching an order to a support request.
class OrderReference {
  const OrderReference({required this.id, required this.total, required this.createdAt});

  final String id;
  final double total;
  final DateTime createdAt;

  String get label =>
      '#${id.substring(0, 8).toUpperCase()} · SLE ${total.toStringAsFixed(2)} · '
      '${createdAt.day}/${createdAt.month}/${createdAt.year}';
}

/// Reads and writes support requests. Row-level security ensures customers only
/// see their own requests and only admins can respond.
class SupportRepository {
  SupportRepository({SupabaseClient? client}) : _client = client;

  final SupabaseClient? _client;

  SupabaseClient get _db {
    if (_client != null) return _client;
    if (AppConstants.isSupabaseConfigured) return Supabase.instance.client;
    throw StateError('Support is unavailable: backend not configured.');
  }

  String? get _userId => _db.auth.currentUser?.id;

  /// Creates a request for the signed-in customer. Throws on failure so the UI
  /// never reports success for a request that was not saved.
  Future<SupportTicket> createTicket({
    required String type,
    required String subject,
    required String message,
    String? customerOrderId,
  }) async {
    final uid = _userId;
    if (uid == null) {
      throw StateError('Please sign in again to contact support.');
    }
    final row = await _db
        .from('customer_feedback')
        .insert({
          'customer_id': uid,
          'customer_order_id': customerOrderId,
          'type': type,
          'subject': subject,
          'message': message,
        })
        .select()
        .single();
    return SupportTicket.fromMap(row);
  }

  Future<List<SupportTicket>> myTickets() async {
    final uid = _userId;
    if (uid == null) return const [];
    final rows = await _db
        .from('customer_feedback')
        .select()
        .eq('customer_id', uid)
        .order('created_at', ascending: false);
    return (rows as List).cast<Map<String, dynamic>>().map(SupportTicket.fromMap).toList();
  }

  /// Recent orders the customer can attach to a request.
  Future<List<OrderReference>> myRecentOrders({int limit = 20}) async {
    final uid = _userId;
    if (uid == null) return const [];
    final rows = await _db
        .from('customer_orders')
        .select('id, total, created_at')
        .eq('customer_id', uid)
        .order('created_at', ascending: false)
        .limit(limit);
    return (rows as List).cast<Map<String, dynamic>>().map((r) {
      return OrderReference(
        id: r['id'].toString(),
        total: (r['total'] as num?)?.toDouble() ?? 0,
        createdAt: DateTime.tryParse(r['created_at']?.toString() ?? '')?.toLocal() ?? DateTime.now(),
      );
    }).toList();
  }

  /// Admin: all requests, optionally filtered by status.
  Future<List<SupportTicket>> allTickets({String? status}) async {
    var query = _db
        .from('customer_feedback')
        .select('*, profiles:customer_id (full_name, phone, avatar_url)');
    if (status != null && status != 'all') {
      query = query.eq('status', status);
    }
    final rows = await query.order('created_at', ascending: false).limit(200);
    return (rows as List).cast<Map<String, dynamic>>().map(SupportTicket.fromMap).toList();
  }

  /// Admin: reply and/or change status.
  Future<void> respond({
    required String ticketId,
    required String status,
    String? response,
  }) async {
    await _db.from('customer_feedback').update({
      'status': status,
      if (response != null) 'admin_response': response,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }).eq('id', ticketId);
  }
}

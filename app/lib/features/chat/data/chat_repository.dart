import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import 'chat_models.dart';

/// Everything the chat needs from the server. All writes go through
/// database functions that check who may do what.
class ChatRepository {
  ChatRepository({SupabaseClient? client}) : _client = client;

  final SupabaseClient? _client;
  SupabaseClient get _db => _client ?? Supabase.instance.client;
  String? get currentUserId => _db.auth.currentUser?.id;

  static const _bucket = 'chat-media';
  static final Map<String, (String, DateTime)> _signed = {};

  // ── Conversations ─────────────────────────────────────────────────────
  Future<List<ChatConversation>> myConversations() async {
    final res = await _db.rpc('my_conversations');
    return [
      for (final r in (res as List? ?? const []))
        if (r is Map) ChatConversation.fromMap(Map<String, dynamic>.from(r))
    ];
  }

  Future<ChatInfo> info(String conversationId) async {
    final res = await _db.rpc('conversation_info',
        params: {'p_conversation_id': conversationId});
    return ChatInfo.fromMap(Map<String, dynamic>.from(res as Map));
  }

  Future<String> startShopConversation(String vendorId) async =>
      '${await _db.rpc('start_shop_conversation', params: {
            'p_vendor_id': vendorId
          })}';

  Future<String> orderConversation(String vendorOrderId) async =>
      '${await _db.rpc('order_conversation', params: {
            'p_vendor_order_id': vendorOrderId
          })}';

  Future<String> startSupportConversation() async =>
      '${await _db.rpc('start_support_conversation')}';

  // ── Messages ──────────────────────────────────────────────────────────
  /// Newest first. Pass [before] to load older messages.
  Future<List<ChatMessage>> messages(String conversationId,
      {DateTime? before, int limit = 40}) async {
    var q = _db.from('messages').select().eq('conversation_id', conversationId);
    if (before != null)
      q = q.lt('created_at', before.toUtc().toIso8601String());
    final rows = await q.order('created_at', ascending: false).limit(limit);
    return [for (final r in rows) ChatMessage.fromMap(r)];
  }

  Future<ChatMessage> send({
    required String conversationId,
    required String kind,
    required String clientId,
    String? body,
    Map<String, dynamic> meta = const {},
    String? attachmentPath,
  }) async {
    final res = await _db.rpc('send_message', params: {
      'p_conversation_id': conversationId,
      'p_kind': kind,
      'p_body': body,
      'p_meta': meta,
      'p_attachment_path': attachmentPath,
      'p_client_id': clientId,
    });
    return ChatMessage.fromMap(Map<String, dynamic>.from(res as Map));
  }

  Future<void> markRead(String conversationId) =>
      _db.rpc('mark_conversation_read',
          params: {'p_conversation_id': conversationId});

  /// Uploads a (already compressed) photo; returns its storage path.
  Future<String> uploadPhoto(String conversationId, Uint8List bytes) async {
    final path = '$conversationId/${const Uuid().v4()}.jpg';
    await _db.storage.from(_bucket).uploadBinary(path, bytes,
        fileOptions:
            const FileOptions(contentType: 'image/jpeg', upsert: false));
    return path;
  }

  /// A short-lived link to a chat photo (photos are private).
  Future<String> photoUrl(String path) async {
    final cached = _signed[path];
    if (cached != null &&
        cached.$2.isAfter(DateTime.now().add(const Duration(minutes: 5))))
      return cached.$1;
    final url = await _db.storage.from(_bucket).createSignedUrl(path, 3600);
    _signed[path] = (url, DateTime.now().add(const Duration(hours: 1)));
    return url;
  }

  /// Name, price and photo of a product (for "Ask the shop about…").
  Future<ChatProductSummary?> productSummary(String productId) async {
    final row = await _db
        .from('products')
        .select('id, name, price, product_images(url, is_primary, sort_order)')
        .eq('id', productId)
        .maybeSingle();
    if (row == null) return null;
    final images = [
      for (final i in (row['product_images'] as List? ?? const []))
        Map<String, dynamic>.from(i as Map)
    ]..sort((a, b) {
        if ((a['is_primary'] == true) != (b['is_primary'] == true))
          return a['is_primary'] == true ? -1 : 1;
        return ((a['sort_order'] as num?) ?? 0)
            .compareTo((b['sort_order'] as num?) ?? 0);
      });
    return ChatProductSummary(
      id: '${row['id']}',
      name: '${row['name']}',
      price: (row['price'] as num?)?.toDouble() ?? 0,
      imageUrl: images.isEmpty ? null : images.first['url']?.toString(),
    );
  }

  // ── Orders and cases from the chat ────────────────────────────────────
  Future<String?> deliveryCode(String vendorOrderId) async {
    final row = await _db
        .from('delivery_codes')
        .select('code')
        .eq('vendor_order_id', vendorOrderId)
        .maybeSingle();
    return row?['code']?.toString();
  }

  Future<Map<String, dynamic>> customerCancel(
          String vendorOrderId, String reason) async =>
      Map<String, dynamic>.from(await _db.rpc('customer_cancel_vendor_order',
              params: {'p_vendor_order_id': vendorOrderId, 'p_reason': reason})
          as Map);

  Future<void> requestHelp(String vendorOrderId, String reason) =>
      _db.rpc('customer_request_help',
          params: {'p_vendor_order_id': vendorOrderId, 'p_reason': reason});

  Future<void> respondToCancellation(String requestId,
          {required bool accept, String? note}) =>
      _db.rpc('vendor_respond_refund_request', params: {
        'p_request_id': requestId,
        'p_accept': accept,
        'p_note': note
      });

  Future<void> resolveCase(String requestId,
          {required String outcome, required String notes}) =>
      _db.rpc('admin_resolve_refund_request', params: {
        'p_request_id': requestId,
        'p_outcome': outcome,
        'p_notes': notes
      });

  Future<Map<String, dynamic>> confirmDelivery(
          String vendorOrderId, String code) async =>
      Map<String, dynamic>.from(await _db.rpc('vendor_confirm_delivery',
          params: {'p_vendor_order_id': vendorOrderId, 'p_code': code}) as Map);

  Future<void> report(String conversationId, String reason) =>
      _db.rpc('report_conversation',
          params: {'p_conversation_id': conversationId, 'p_reason': reason});

  // ── Live updates ──────────────────────────────────────────────────────
  /// New messages the caller can see (all chats, or one).
  RealtimeChannel watchMessages(void Function(ChatMessage) onInsert,
      {String? conversationId}) {
    final channel = _db.channel(
        'chat-messages:${conversationId ?? 'all'}:${const Uuid().v4()}');
    channel.onPostgresChanges(
      event: PostgresChangeEvent.insert,
      schema: 'public',
      table: 'messages',
      filter: conversationId == null
          ? null
          : PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'conversation_id',
              value: conversationId),
      callback: (p) {
        if (p.newRecord.isNotEmpty)
          onInsert(ChatMessage.fromMap(Map<String, dynamic>.from(p.newRecord)));
      },
    );
    return channel..subscribe();
  }

  /// Read positions in one chat (for "read" ticks).
  RealtimeChannel watchReads(String conversationId,
      void Function(String userId, DateTime readAt) onRead) {
    final channel =
        _db.channel('chat-reads:$conversationId:${const Uuid().v4()}');
    channel.onPostgresChanges(
      event: PostgresChangeEvent.all,
      schema: 'public',
      table: 'conversation_reads',
      filter: PostgresChangeFilter(
          type: PostgresChangeFilterType.eq,
          column: 'conversation_id',
          value: conversationId),
      callback: (p) {
        final r = p.newRecord;
        final at = DateTime.tryParse('${r['last_read_at'] ?? ''}');
        if (r['user_id'] != null && at != null)
          onRead('${r['user_id']}', at.toLocal());
      },
    );
    return channel..subscribe();
  }

  Future<void> stop(RealtimeChannel channel) => _db.removeChannel(channel);
}

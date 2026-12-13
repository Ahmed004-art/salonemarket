import 'dart:typed_data';

double _num(dynamic v) =>
    v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0.0;
int _int(dynamic v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
DateTime _date(dynamic v) =>
    DateTime.tryParse('${v ?? ''}')?.toLocal() ?? DateTime.now();
String? _str(dynamic v) {
  final s = v?.toString();
  return (s == null || s.isEmpty || s == 'null') ? null : s;
}

/// The caller's role in a conversation.
enum ChatRole { customer, shop, admin }

ChatRole _role(dynamic v) => switch ('$v') {
      'shop' => ChatRole.shop,
      'admin' => ChatRole.admin,
      _ => ChatRole.customer,
    };

/// One row of the chats inbox.
class ChatConversation {
  const ChatConversation({
    required this.id,
    required this.isSupport,
    required this.myRole,
    required this.title,
    required this.lastMessageAt,
    this.vendorId,
    this.customerId,
    this.avatarUrl,
    this.callPhone,
    this.lastPreview,
    this.lastSenderId,
    this.unread = 0,
    this.activeOrders = 0,
    this.openCase = false,
    this.helpOpened = false,
  });

  factory ChatConversation.fromMap(Map<String, dynamic> m) => ChatConversation(
        id: '${m['id']}',
        isSupport: m['kind'] == 'support',
        myRole: _role(m['my_role']),
        title: _str(m['title']) ?? 'Chat',
        vendorId: _str(m['vendor_id']),
        customerId: _str(m['customer_id']),
        avatarUrl: _str(m['avatar_url']),
        callPhone: _str(m['call_phone']),
        lastMessageAt: _date(m['last_message_at']),
        lastPreview: _str(m['last_message_preview']),
        lastSenderId: _str(m['last_sender_id']),
        unread: _int(m['unread']),
        activeOrders: _int(m['active_orders']),
        openCase: m['open_case'] == true,
        helpOpened: m['help_opened'] == true,
      );

  final String id;
  final bool isSupport;
  final ChatRole myRole;
  final String title;
  final String? vendorId,
      customerId,
      avatarUrl,
      callPhone,
      lastPreview,
      lastSenderId;
  final DateTime lastMessageAt;
  final int unread;
  final int activeOrders;
  final bool openCase;
  final bool helpOpened;

  ChatConversation copyWith({int? unread}) => ChatConversation(
        id: id,
        isSupport: isSupport,
        myRole: myRole,
        title: title,
        vendorId: vendorId,
        customerId: customerId,
        avatarUrl: avatarUrl,
        callPhone: callPhone,
        lastMessageAt: lastMessageAt,
        lastPreview: lastPreview,
        lastSenderId: lastSenderId,
        unread: unread ?? this.unread,
        activeOrders: activeOrders,
        openCase: openCase,
        helpOpened: helpOpened,
      );
}

/// An open order between the two people in a chat.
class ChatOrderRef {
  ChatOrderRef.fromMap(Map<String, dynamic> m)
      : vendorOrderId = '${m['vendor_order_id']}',
        customerOrderId = '${m['customer_order_id']}',
        status = '${m['status']}',
        amount = _num(m['amount']),
        openCase = m['open_case'] == true;

  final String vendorOrderId, customerOrderId, status;
  final double amount;
  final bool openCase;

  String get shortId => vendorOrderId.length >= 8
      ? vendorOrderId.substring(0, 8).toUpperCase()
      : vendorOrderId;

  String get statusLabel => switch (status) {
        'confirmed' => 'Paid',
        'processing' => 'Preparing',
        'ready_for_pickup' => 'Ready',
        'shipped' => 'On the way',
        'delivered' => 'Delivered',
        'cancelled' => 'Cancelled',
        _ => status,
      };

  bool get isOnTheWay => status == 'shipped';
}

/// Header details for one conversation.
class ChatInfo {
  ChatInfo.fromMap(Map<String, dynamic> m)
      : id = '${m['id']}',
        isSupport = m['kind'] == 'support',
        myRole = _role(m['my_role']),
        title = _str(m['title']) ?? 'Chat',
        vendorId = _str(m['vendor_id']),
        customerId = _str(m['customer_id']),
        avatarUrl = _str(m['avatar_url']),
        callPhone = _str(m['call_phone']),
        shopRating = m['shop_rating'] == null ? null : _num(m['shop_rating']),
        shopRatingCount = _int(m['shop_rating_count']),
        helpOpened = m['help_opened'] == true,
        activeOrders = [
          for (final o in (m['active_orders'] as List? ?? const []))
            if (o is Map) ChatOrderRef.fromMap(Map<String, dynamic>.from(o))
        ],
        othersReadAt =
            m['others_read_at'] == null ? null : _date(m['others_read_at']);

  final String id, title;
  final bool isSupport, helpOpened;
  final ChatRole myRole;
  final String? vendorId, customerId, avatarUrl, callPhone;
  final double? shopRating;
  final int shopRatingCount;
  final List<ChatOrderRef> activeOrders;
  DateTime? othersReadAt;
}

class ChatProductSummary {
  const ChatProductSummary(
      {required this.id,
      required this.name,
      required this.price,
      this.imageUrl});
  final String id, name;
  final double price;
  final String? imageUrl;
}

enum MessageState { sending, sent, failed }

/// A chat message. Messages being sent exist only on the phone until the
/// server confirms them ([state] sending/failed, [localBytes] for photos).
class ChatMessage {
  ChatMessage({
    required this.id,
    required this.conversationId,
    required this.senderRole,
    required this.kind,
    required this.createdAt,
    this.senderId,
    this.body,
    this.meta = const {},
    this.attachmentPath,
    this.clientId,
    this.state = MessageState.sent,
    this.localBytes,
  });

  factory ChatMessage.fromMap(Map<String, dynamic> m) => ChatMessage(
        id: '${m['id']}',
        conversationId: '${m['conversation_id']}',
        senderId: _str(m['sender_id']),
        senderRole: '${m['sender_role']}',
        kind: '${m['kind']}',
        body: _str(m['body']),
        meta: m['meta'] is Map
            ? Map<String, dynamic>.from(m['meta'] as Map)
            : const {},
        attachmentPath: _str(m['attachment_path']),
        clientId: _str(m['client_id']),
        createdAt: _date(m['created_at']),
      );

  final String id;
  final String conversationId;
  final String? senderId;
  final String senderRole; // customer | shop | admin | system
  final String
      kind; // text | image | location | product | order | case | system
  final String? body;
  final Map<String, dynamic> meta;
  final String? attachmentPath;
  final String? clientId;
  final DateTime createdAt;
  MessageState state;
  final Uint8List? localBytes;

  bool get isSystem => senderRole == 'system';
  bool get warn => meta['warn'] == true;
  String? get vendorOrderId => _str(meta['vendor_order_id']);
  String? get customerOrderId => _str(meta['customer_order_id']);
  String? get event => _str(meta['event']);
  String? get refundRequestId => _str(meta['refund_request_id']);
  String? get caseStatus => _str(meta['status']);
  String? get caseKind => _str(meta['case_kind']);
}

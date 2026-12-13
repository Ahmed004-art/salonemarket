import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:salonemarket/features/auth/presentation/controllers/auth_notifier.dart';
import 'package:salonemarket/features/chat/data/chat_models.dart';
import 'package:salonemarket/features/chat/data/chat_repository.dart';
import 'package:salonemarket/features/chat/presentation/chat_inbox_notifier.dart';
import 'package:salonemarket/features/chat/presentation/chat_screen.dart';
import 'package:salonemarket/features/chat/presentation/chats_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show RealtimeChannel;

const me = 'user-me';
const other = 'user-other';

Map<String, dynamic> msg(String id, String kind, {String? sender, String role = 'customer', String? body,
        Map<String, dynamic> meta = const {}, int minutesAgo = 0, String? clientId}) =>
    {
      'id': id,
      'conversation_id': 'c1',
      'sender_id': sender,
      'sender_role': role,
      'kind': kind,
      'body': body,
      'meta': meta,
      'client_id': clientId,
      'created_at': DateTime.now().subtract(Duration(minutes: minutesAgo)).toUtc().toIso8601String(),
    };

class FakeChatRepository extends ChatRepository {
  FakeChatRepository({required this.role, this.history = const [], this.failSends = 0});

  final String role;
  final List<Map<String, dynamic>> history;
  int failSends;
  final sent = <Map<String, dynamic>>[];
  final sentClientIds = <String>[];

  @override
  String? get currentUserId => me;

  @override
  Future<ChatInfo> info(String conversationId) async => ChatInfo.fromMap({
        'id': conversationId,
        'kind': 'shop',
        'my_role': role,
        'title': role == 'customer' ? 'Chat Shop' : 'Aminata',
        'call_phone': '076000111',
        'shop_rating': 4.5,
        'shop_rating_count': 12,
        'active_orders': [
          {'vendor_order_id': 'abcdef12-0000', 'customer_order_id': 'co-1', 'status': 'shipped', 'amount': 120, 'open_case': false},
        ],
      });

  @override
  Future<List<ChatMessage>> messages(String conversationId, {DateTime? before, int limit = 40}) async =>
      before != null ? [] : [for (final m in history) ChatMessage.fromMap(m)];

  @override
  Future<ChatMessage> send({
    required String conversationId,
    required String kind,
    required String clientId,
    String? body,
    Map<String, dynamic> meta = const {},
    String? attachmentPath,
  }) async {
    sentClientIds.add(clientId);
    if (failSends > 0) {
      failSends--;
      throw Exception('SocketException: offline');
    }
    sent.add({'kind': kind, 'body': body, 'meta': meta});
    return ChatMessage.fromMap(msg('srv-${sent.length}', kind, sender: me, role: role, body: body, meta: meta, clientId: clientId));
  }

  @override
  Future<void> markRead(String conversationId) async {}

  @override
  Future<ChatProductSummary?> productSummary(String productId) async =>
      const ChatProductSummary(id: 'p1', name: 'Blue Radio', price: 80);

  @override
  Future<String> uploadPhoto(String conversationId, Uint8List bytes) async => 'c1/x.jpg';

  @override
  RealtimeChannel watchMessages(void Function(ChatMessage) onInsert, {String? conversationId}) =>
      throw UnimplementedError('no realtime in tests');

  @override
  Future<List<ChatConversation>> myConversations() async => [
        ChatConversation.fromMap({
          'id': 'c1', 'kind': 'shop', 'my_role': 'customer', 'title': 'Chat Shop',
          'last_message_at': DateTime.now().toIso8601String(), 'last_message_preview': 'Yes, it\'s available',
          'last_sender_id': other, 'unread': 3, 'active_orders': 1,
        }),
        ChatConversation.fromMap({
          'id': 'c2', 'kind': 'support', 'my_role': 'customer', 'title': 'SaloneMarket Support',
          'last_message_at': DateTime.now().subtract(const Duration(days: 1)).toIso8601String(),
          'last_message_preview': 'How do I withdraw?', 'last_sender_id': me, 'unread': 0,
        }),
      ];
}

Future<void> pumpChat(WidgetTester tester, FakeChatRepository repo, {String? productId}) async {
  tester.view.physicalSize = const Size(400, 860);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(home: ChatScreen(key: UniqueKey(), conversationId: 'c1', repository: repo, productId: productId)));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Shows messages, order updates and the safety warning', (tester) async {
    final repo = FakeChatRepository(role: 'customer', history: [
      msg('m3', 'text', sender: other, role: 'shop', body: 'Send money on Orange Money to 076 123 456', meta: {'warn': true}),
      msg('m2', 'system', role: 'system', body: 'Order #ABCDEF12 is on its way',
          meta: {'event': 'shipped', 'vendor_order_id': 'abcdef12-0000'}, minutesAgo: 1),
      msg('m1', 'text', sender: me, body: 'Is it available in blue?', minutesAgo: 2),
    ]);
    await pumpChat(tester, repo);

    expect(find.text('Chat Shop'), findsOneWidget);
    expect(find.text('Is it available in blue?'), findsOneWidget);
    expect(find.text('Order #ABCDEF12 is on its way'), findsOneWidget);
    expect(find.text('Track live'), findsOneWidget); // customer, order on its way
    expect(find.textContaining('Pay only in SaloneMarket'), findsOneWidget);
    expect(find.byTooltip('Call'), findsOneWidget);
    expect(find.textContaining('#ABCDEF12 · On the way · code'), findsOneWidget); // pinned order
    expect(tester.takeException(), isNull);
  });

  testWidgets('Only the shop sees Accept/Decline, and only on the newest card', (tester) async {
    final history = [
      msg('k2', 'case', role: 'system', body: 'Cancellation requested for order #ABCDEF12: "changed my mind"',
          meta: {'refund_request_id': 'r1', 'status': 'pending', 'case_kind': 'cancellation'}),
      msg('k1', 'case', role: 'system', body: 'Older card for the same case',
          meta: {'refund_request_id': 'r1', 'status': 'pending', 'case_kind': 'cancellation'}, minutesAgo: 5),
    ];
    await pumpChat(tester, FakeChatRepository(role: 'shop', history: history));
    expect(find.text('Accept & refund'), findsOneWidget);
    expect(find.text('Decline'), findsOneWidget);

    await pumpChat(tester, FakeChatRepository(role: 'customer', history: history));
    expect(find.text('Accept & refund'), findsNothing);
  });

  testWidgets('A failed message can be retried without a duplicate', (tester) async {
    final repo = FakeChatRepository(role: 'customer', failSends: 1);
    await pumpChat(tester, repo);

    await tester.enterText(find.byType(TextField), 'Hello');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Not sent'), findsOneWidget);

    await tester.tap(find.text('Hello'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Not sent'), findsNothing);
    expect(find.text('Hello'), findsOneWidget);
    expect(repo.sent.length, 1);
    // The retry reused the same id, so the server can't save it twice.
    expect(repo.sentClientIds.toSet().length, 1);
    await tester.pump(const Duration(seconds: 5)); // let the snackbar go
  });

  testWidgets('"Ask the shop" sends the product card with the first message', (tester) async {
    final repo = FakeChatRepository(role: 'customer');
    await pumpChat(tester, repo, productId: 'p1');
    expect(find.textContaining('Asking about: Blue Radio'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Do you deliver to Lumley?');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();

    expect(repo.sent.map((m) => m['kind']), ['product', 'text']);
    expect(repo.sent.first['meta'], {'product_id': 'p1'});
    expect(find.textContaining('Asking about'), findsNothing);
  });

  testWidgets('Quick replies send with one tap', (tester) async {
    final repo = FakeChatRepository(role: 'shop');
    await pumpChat(tester, repo);
    await tester.tap(find.text('I\'m on my way'));
    await tester.pumpAndSettle();
    expect(repo.sent.single['body'], 'I\'m on my way');
  });

  testWidgets('Inbox lists chats with unread counts', (tester) async {
    final inbox = ChatInboxNotifier(repository: FakeChatRepository(role: 'customer'), autoStart: false);
    await inbox.load();
    expect(inbox.totalUnread, 3);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthNotifier>(create: (_) => AuthNotifier()),
        ChangeNotifierProvider<ChatInboxNotifier>.value(value: inbox),
      ],
      child: const MaterialApp(home: ChatsScreen()),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Chat Shop'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(find.text('SaloneMarket Support'), findsOneWidget);
    expect(find.textContaining('How do I withdraw?'), findsOneWidget);
    expect(find.text('1 open order'), findsOneWidget);

    inbox.markLocallyRead('c1');
    await tester.pump();
    expect(inbox.totalUnread, 0);
  });

  testWidgets('No overflow on a small phone with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repo = FakeChatRepository(role: 'shop', failSends: 1, history: [
      msg('k1', 'case', role: 'system', body: 'Cancellation requested for order #ABCDEF12: "${'very long reason ' * 8}"',
          meta: {'refund_request_id': 'r1', 'status': 'pending', 'case_kind': 'cancellation'}),
      msg('m2', 'text', sender: other, body: 'word ' * 60, meta: {'warn': true}, minutesAgo: 1),
      msg('m1', 'order', role: 'system', body: 'Order #ABCDEF12 paid · SLE 1,250.00 held safely until delivery',
          meta: {'event': 'paid', 'vendor_order_id': 'abcdef12-0000'}, minutesAgo: 3),
    ]);
    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(size: Size(320, 640), textScaler: TextScaler.linear(1.3)),
        child: ChatScreen(key: UniqueKey(), conversationId: 'c1', repository: repo),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'ok');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Not sent'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('My messages sit on the right, theirs on the left', (tester) async {
    final repo = FakeChatRepository(role: 'customer', history: [
      msg('m2', 'text', sender: other, role: 'shop', body: 'Yes'),
      msg('m1', 'text', sender: me, body: 'Hi', minutesAgo: 1),
    ]);
    await pumpChat(tester, repo);
    final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;
    expect(tester.getTopRight(find.text('Hi')).dx, greaterThan(width * 0.75));
    expect(tester.getTopLeft(find.text('Yes')).dx, lessThan(width * 0.25));
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:salonemarket/core/router/app_router.dart';
import 'package:salonemarket/core/services/push_service.dart';
import 'package:salonemarket/core/widgets/notification_bell.dart';
import 'package:salonemarket/features/notifications/data/models/notification_model.dart';
import 'package:salonemarket/features/notifications/data/repositories/notifications_repository.dart';
import 'package:salonemarket/features/notifications/presentation/controllers/notifications_notifier.dart';

class _Repo implements NotificationsRepository {
  final items = <AppNotification>[
    AppNotification(id: 'a', userId: 'u', type: 'order_placed', title: 'New order', isRead: false, createdAt: DateTime(2026, 12, 12, 10)),
    AppNotification(id: 'b', userId: 'u', type: 'wallet', title: 'Top-up', isRead: false, createdAt: DateTime(2026, 12, 12, 9)),
    AppNotification(id: 'c', userId: 'u', type: 'system', title: 'Old', isRead: true, createdAt: DateTime(2026, 12, 1)),
  ];
  @override
  bool get isReady => true;
  @override
  String? get currentUserId => 'u';
  @override
  Future<List<AppNotification>> getNotifications() async => List.of(items);
  @override
  Future<void> markAsRead(String notificationId) async {}
  @override
  Future<void> markAllAsRead() async {}
  @override
  Future<bool> dismissNotification(String notificationId) async => true;
  @override
  Future<bool> clearReadNotifications() async => true;
}

void main() {
  testWidgets('Bell shows the unread count and clears when read', (tester) async {
    final notifier = NotificationsNotifier(repository: _Repo());
    await notifier.loadNotifications();
    await tester.pumpWidget(ChangeNotifierProvider<NotificationsNotifier>.value(
      value: notifier,
      child: MaterialApp(home: Scaffold(appBar: AppBar(actions: const [NotificationBell()]))),
    ));
    expect(find.text('2'), findsOneWidget);
    expect(find.byIcon(Icons.notifications_active_rounded), findsOneWidget);

    await notifier.markAsRead('a');
    await tester.pump();
    expect(find.text('1'), findsOneWidget);

    await notifier.markAllAsRead();
    await tester.pump();
    expect(find.text('1'), findsNothing);
    expect(find.byIcon(Icons.notifications_none_rounded), findsOneWidget);
  });

  test('Customer alerts open the screen they are about', () {
    // No signed-in role in tests: treated as a customer.
    expect(PushService.targetFor({'type': 'wallet', 'topup_id': 'x'}), Routes.wallet);
    expect(PushService.targetFor({'type': 'order_shipped', 'customer_order_id': 'o1', 'vendor_order_id': 'v1'}),
        Routes.orderDetail.replaceFirst(':orderId', 'o1'));
    // Database rows carry real booleans, pushes carry strings: both work.
    expect(PushService.targetFor({'type': 'delivery', 'track': true, 'vendor_order_id': 'v1'}),
        Routes.liveTracking.replaceFirst(':vendorOrderId', 'v1'));
    expect(PushService.targetFor({'type': 'delivery', 'track': 'true', 'vendor_order_id': 'v1'}),
        Routes.liveTracking.replaceFirst(':vendorOrderId', 'v1'));
    expect(PushService.targetFor({'type': 'system'}), isNull);
  });
}

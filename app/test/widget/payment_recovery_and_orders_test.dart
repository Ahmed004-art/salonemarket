import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:salonemarket/core/theme/app_theme.dart';
import 'package:salonemarket/features/notifications/data/models/notification_model.dart';
import 'package:salonemarket/features/notifications/data/repositories/notifications_repository.dart';
import 'package:salonemarket/features/notifications/presentation/controllers/notifications_notifier.dart';
import 'package:salonemarket/features/notifications/presentation/screens/notifications_screen.dart';
import 'package:salonemarket/features/orders/data/models/customer_order_model.dart';
import 'package:salonemarket/features/orders/data/repositories/customer_orders_repository.dart';
import 'package:salonemarket/features/orders/presentation/controllers/customer_orders_notifier.dart';
import 'package:salonemarket/features/orders/presentation/screens/customer_order_detail_screen.dart';
import 'package:salonemarket/features/orders/presentation/screens/customer_orders_screen.dart';
import 'package:salonemarket/features/payment/data/models/payment_settlement_result.dart';
import 'package:salonemarket/features/payment/data/repositories/payment_repository.dart';
import 'package:salonemarket/features/payment/presentation/controllers/payment_notifier.dart';

class _FakeOrdersRepo implements CustomerOrdersRepository {
  int clearedCalls = 0;

  @override
  Future<int> clearCancelledOrders() async {
    clearedCalls++;
    return 0;
  }

  final List<CustomerOrder> _orders = [
    CustomerOrder(
      id: 'f912ae56-1111-4111-8111-111111111111',
      customerId: 'cust-1',
      status: 'pending_payment',
      subtotal: 20000.0,
      deliveryFee: 0.0,
      platformFee: 0.0,
      total: 20000.0,
      paymentStatus: 'processing',
      createdAt: DateTime(2026, 11, 27),
      items: const [
        CustomerOrderItem(
          id: 'oi-1',
          customerOrderId: 'f912ae56-1111-4111-8111-111111111111',
          vendorOrderId: 'vo-1',
          vendorId: 'v-1',
          productName: 'Lexus',
          quantity: 1,
          unitPrice: 20000.0,
          lineTotal: 20000.0,
        ),
      ],
    ),
    CustomerOrder(
      id: 'a16210e8-2222-4222-8222-222222222222',
      customerId: 'cust-1',
      status: 'pending_payment',
      subtotal: 20000.0,
      deliveryFee: 0.0,
      platformFee: 0.0,
      total: 20000.0,
      paymentStatus: 'failed',
      latestFailureReason:
          'Insufficient mobile money balance. Please fund your wallet and retry payment.',
      createdAt: DateTime(2026, 11, 27),
      items: const [
        CustomerOrderItem(
          id: 'oi-2',
          customerOrderId: 'a16210e8-2222-4222-8222-222222222222',
          vendorOrderId: 'vo-2',
          vendorId: 'v-1',
          productName: 'Lexus',
          quantity: 1,
          unitPrice: 20000.0,
          lineTotal: 20000.0,
        ),
      ],
    ),
    CustomerOrder(
      id: 'c3333333-3333-4333-8333-333333333333',
      customerId: 'cust-1',
      status: 'cancelled',
      subtotal: 500.0,
      deliveryFee: 0.0,
      platformFee: 0.0,
      total: 500.0,
      paymentStatus: 'failed',
      cancellationReason: 'Cancelled by customer',
      createdAt: DateTime(2026, 11, 26),
    ),
    CustomerOrder(
      id: 'd4444444-4444-4444-8444-444444444444',
      customerId: 'cust-1',
      status: 'confirmed',
      subtotal: 1000.0,
      deliveryFee: 0.0,
      platformFee: 0.0,
      total: 1000.0,
      paymentStatus: 'paid',
      createdAt: DateTime(2026, 11, 25),
    ),
  ];

  final List<String> cancelledIds = [];
  final List<String> archivedIds = [];

  @override
  bool get isReady => true;

  @override
  String? get currentUserId => 'cust-1';

  @override
  Future<List<CustomerOrder>> getOrders({String? statusFilter}) async {
    return _orders
        .where((o) => !archivedIds.contains(o.id))
        .toList();
  }

  @override
  Future<CustomerOrder?> getOrderById(String orderId) async {
    for (final o in _orders) {
      if (o.id == orderId) return o;
    }
    return null;
  }

  @override
  Future<Map<String, dynamic>> cancelUnpaidOrder(
    String orderId, {
    String? reason,
  }) async {
    final order = await getOrderById(orderId);
    if (order == null || !order.canCancelUnpaid) {
      return {
        'success': false,
        'error': 'Cannot cancel while payment is processing or paid.',
      };
    }
    cancelledIds.add(orderId);
    return {'success': true, 'stock_restored': true};
  }

  @override
  Future<bool> archiveOrder(String orderId) async {
    final order = await getOrderById(orderId);
    if (order == null || !order.canHideFromHistory) return false;
    archivedIds.add(orderId);
    return true;
  }
}

class _FakePaymentRepo implements PaymentRepository {
  final List<String?> recordedKeys = [];
  final List<String> recordedOrderIds = [];
  PaymentSettlementResult? nextCheckResult;
  PaymentSettlementResult nextProcessResult = const PaymentSettlementResult(
    isSuccess: false,
    paymentStatus: 'failed',
    failureReason: 'Insufficient mobile money balance.',
  );

  @override
  bool get isReady => true;

  @override
  String? get currentUserId => 'cust-1';

  @override
  Future<PaymentSettlementResult?> checkOrderPaymentStatus({
    required String customerOrderId,
  }) async =>
      nextCheckResult;

  @override
  Future<Map<String, dynamic>?> getReceipt({required String customerOrderId}) async =>
      null;

  @override
  Future<PaymentSettlementResult> processPayment({
    required String customerOrderId,
    String method = 'mobile_money',
    String provider = 'monime',
    String? phoneNumber,
    String? idempotencyKey,
    double? expectedAmount,
  }) async {
    recordedOrderIds.add(customerOrderId);
    recordedKeys.add(idempotencyKey);
    return nextProcessResult;
  }
}

class _FakeNotificationsRepo implements NotificationsRepository {
  final List<AppNotification> items = [
    AppNotification(
      id: 'n-1',
      userId: 'cust-1',
      type: 'payment_failed',
      title: 'Payment Not Completed',
      body: 'Insufficient balance.',
      isRead: false,
      createdAt: DateTime(2026, 11, 27),
    ),
    AppNotification(
      id: 'n-2',
      userId: 'cust-1',
      type: 'order_placed',
      title: 'Order Placed',
      body: 'Order #1234',
      isRead: true,
      createdAt: DateTime(2026, 11, 26),
    ),
  ];

  @override
  bool get isReady => true;

  @override
  String? get currentUserId => 'cust-1';

  @override
  Future<List<AppNotification>> getNotifications() async => List.of(items);

  @override
  Future<void> markAsRead(String notificationId) async {}

  @override
  Future<void> markAllAsRead() async {}

  @override
  Future<bool> dismissNotification(String notificationId) async {
    items.removeWhere((n) => n.id == notificationId);
    return true;
  }

  @override
  Future<bool> clearReadNotifications() async {
    items.removeWhere((n) => n.isRead);
    return true;
  }
}

void main() {
  testWidgets('Cancelled tab offers "Clear all" and only after confirming', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repo = _FakeOrdersRepo();
    final notifier = CustomerOrdersNotifier(repository: repo);
    await tester.pumpWidget(ChangeNotifierProvider<CustomerOrdersNotifier>.value(
      value: notifier,
      child: MaterialApp(theme: SaloneMarketTheme.lightTheme, home: const CustomerOrdersScreen()),
    ));
    await tester.pumpAndSettle();
    expect(notifier.currentFilter, 'active'); // opens on orders in progress
    expect(find.text('Clear all'), findsNothing);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Cancelled'));
    await tester.pumpAndSettle();
    expect(find.text('Clear all'), findsOneWidget);

    await tester.tap(find.text('Clear all'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep'));
    await tester.pumpAndSettle();
    expect(repo.clearedCalls, 0);

    await tester.tap(find.text('Clear all'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Clear all'));
    await tester.pumpAndSettle();
    expect(repo.clearedCalls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'CustomerOrdersScreen shows Retry/Cancel for failed, Check Status for processing, and no overflow on 320px',
      (tester) async {
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final ordersNotifier = CustomerOrdersNotifier(repository: _FakeOrdersRepo());

    await tester.pumpWidget(
      ChangeNotifierProvider<CustomerOrdersNotifier>.value(
        value: ordersNotifier,
        child: MaterialApp(
          theme: SaloneMarketTheme.lightTheme,
          home: const CustomerOrdersScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Payment Processing'), findsOneWidget);
    expect(find.text('Awaiting Confirmation'), findsOneWidget);
    expect(find.text('Check Status'), findsOneWidget);

    expect(find.text('Payment Failed'), findsOneWidget);
    expect(find.text('Action Required'), findsOneWidget);
    expect(
      find.text(
        'Insufficient mobile money balance. Please fund your wallet and retry payment.',
      ),
      findsOneWidget,
    );
    expect(find.text('Retry Payment'), findsOneWidget);
    expect(find.text('Cancel Order'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('CustomerOrderDetailScreen renders correct actions per state',
      (tester) async {
    final fakeOrders = _FakeOrdersRepo();
    final fakePayment = _FakePaymentRepo();

    // Failed order shows Retry Payment & Cancel Order
    await tester.pumpWidget(
      MaterialApp(
        theme: SaloneMarketTheme.lightTheme,
        home: CustomerOrderDetailScreen(
          orderId: 'a16210e8-2222-4222-8222-222222222222',
          repository: fakeOrders,
          paymentRepository: fakePayment,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Retry Payment'), findsOneWidget);
    expect(find.text('Cancel Order'), findsOneWidget);

    // Processing order shows Check Payment Status and blocks Retry/Cancel
    await tester.pumpWidget(
      MaterialApp(
        theme: SaloneMarketTheme.lightTheme,
        home: CustomerOrderDetailScreen(
          orderId: 'f912ae56-1111-4111-8111-111111111111',
          repository: fakeOrders,
          paymentRepository: fakePayment,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Check Payment Status'), findsOneWidget);
    expect(find.text('Retry Payment'), findsNothing);
    expect(find.text('Cancel Order'), findsNothing);

    // Paid order shows its receipt; tracking and help live in the chat
    await tester.pumpWidget(
      MaterialApp(
        theme: SaloneMarketTheme.lightTheme,
        home: CustomerOrderDetailScreen(
          orderId: 'd4444444-4444-4444-8444-444444444444',
          repository: fakeOrders,
          paymentRepository: fakePayment,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Track Order'), findsNothing);
    expect(find.text('View Receipt'), findsOneWidget);
    expect(find.text('Chat with SaloneMarket Support'), findsOneWidget);
  });

  test('PaymentNotifier retry uses same orderId with fresh idempotency key and processing blocks retry',
      () async {
    final fakePayment = _FakePaymentRepo();
    final notifier = PaymentNotifier(repository: fakePayment);

    // 1. Initial attempt fails (insufficient balance)
    await notifier.processPayment(
      customerOrderId: 'order-1',
      method: 'mobile_money',
      provider: 'orange_money',
      phoneNumber: '075517535',
      idempotencyKey: 'key-1',
    );
    expect(notifier.isFailed, isTrue);
    expect(notifier.canRetry, isTrue);

    // 2. Retry succeeds with a fresh key on the SAME order
    fakePayment.nextProcessResult = const PaymentSettlementResult(
      isSuccess: true,
      customerOrderId: 'order-1',
      paymentStatus: 'paid',
      orderStatus: 'confirmed',
    );
    final ok = await notifier.processPayment(
      customerOrderId: 'order-1',
      method: 'mobile_money',
      provider: 'orange_money',
      phoneNumber: '075517535',
      idempotencyKey: 'key-2',
    );
    expect(ok, isTrue);
    expect(notifier.isSucceeded, isTrue);
    expect(fakePayment.recordedOrderIds, ['order-1', 'order-1']);
    expect(fakePayment.recordedKeys, ['key-1', 'key-2']);

    // 3. Processing / timeout retains pendingOrTimeout and blocks retry
    fakePayment.nextProcessResult = const PaymentSettlementResult(
      isSuccess: false,
      paymentStatus: 'processing',
      error: 'Payment outcome pending subscriber action.',
    );
    await notifier.processPayment(
      customerOrderId: 'order-2',
      method: 'mobile_money',
      provider: 'orange_money',
      phoneNumber: '075517535',
      idempotencyKey: 'key-3',
    );
    expect(notifier.isPendingOrTimeout, isTrue);
    expect(notifier.canRetry, isFalse);
  });

  test('CustomerOrdersNotifier blocks cancelling processing order and allows cancelling failed order',
      () async {
    final repo = _FakeOrdersRepo();
    final notifier = CustomerOrdersNotifier(repository: repo);
    await notifier.loadOrders();

    final procCancel = await notifier.cancelOrder('f912ae56-1111-4111-8111-111111111111');
    expect(procCancel, isFalse);
    expect(repo.cancelledIds, isEmpty);

    final failCancel = await notifier.cancelOrder('a16210e8-2222-4222-8222-222222222222');
    expect(failCancel, isTrue);
    expect(repo.cancelledIds, ['a16210e8-2222-4222-8222-222222222222']);

    final archived = await notifier.archiveOrder('c3333333-3333-4333-8333-333333333333');
    expect(archived, isTrue);
    expect(repo.archivedIds, ['c3333333-3333-4333-8333-333333333333']);
  });

  testWidgets('NotificationsScreen allows dismissing notifications and clearing read messages',
      (tester) async {
    final repo = _FakeNotificationsRepo();
    final notifier = NotificationsNotifier(repository: repo);

    await tester.pumpWidget(
      ChangeNotifierProvider<NotificationsNotifier>.value(
        value: notifier,
        child: MaterialApp(
          theme: SaloneMarketTheme.lightTheme,
          home: const NotificationsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Payment Not Completed'), findsOneWidget);
    expect(find.text('Order Placed'), findsOneWidget);
    expect(find.text('Clear read'), findsOneWidget);

    await tester.tap(find.text('Clear read'));
    await tester.pumpAndSettle();

    expect(find.text('Order Placed'), findsNothing);
    expect(find.text('Payment Not Completed'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

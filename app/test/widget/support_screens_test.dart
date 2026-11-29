import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:salonemarket/core/theme/app_theme.dart';
import 'package:salonemarket/features/profile/presentation/screens/feedback_screen.dart';
import 'package:salonemarket/features/support/data/support_repository.dart';
import 'package:salonemarket/features/support/presentation/support_requests_screen.dart';

class _FakeSupportRepo implements SupportRepository {
  _FakeSupportRepo({this.failCreate = false, this.tickets = const []});

  final bool failCreate;
  final List<SupportTicket> tickets;
  int createCalls = 0;

  @override
  Future<SupportTicket> createTicket({
    required String type,
    required String subject,
    required String message,
    String? customerOrderId,
  }) async {
    createCalls++;
    if (failCreate) throw StateError('Please sign in again to contact support.');
    return SupportTicket(
      id: 't1',
      customerId: 'u1',
      type: type,
      subject: subject,
      message: message,
      status: 'open',
      createdAt: DateTime(2026, 11, 29),
    );
  }

  @override
  Future<List<OrderReference>> myRecentOrders({int limit = 20}) async => [
        OrderReference(id: 'abcd1234-0000-4000-8000-000000000000', total: 450, createdAt: DateTime(2026, 11, 20)),
      ];

  @override
  Future<List<SupportTicket>> myTickets() async => tickets;

  @override
  Future<List<SupportTicket>> allTickets({String? status}) async => tickets;

  @override
  Future<void> respond({required String ticketId, required String status, String? response}) async {}
}

Widget _app(Widget child) => MaterialApp(theme: SaloneMarketTheme.lightTheme, home: child);

void _tallScreen(WidgetTester tester) {
  tester.view.physicalSize = const Size(800, 2000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  testWidgets('feedback form validates before sending', (tester) async {
    _tallScreen(tester);
    final repo = _FakeSupportRepo();
    await tester.pumpWidget(_app(FeedbackScreen(repository: repo)));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Send Request'));
    await tester.pumpAndSettle();

    expect(find.text('Please add a short subject.'), findsOneWidget);
    expect(repo.createCalls, 0);
  });

  testWidgets('failed submission shows an error and never claims success', (tester) async {
    _tallScreen(tester);
    final repo = _FakeSupportRepo(failCreate: true);
    await tester.pumpWidget(_app(FeedbackScreen(repository: repo)));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).at(0), 'Order not delivered');
    await tester.enterText(find.byType(TextFormField).at(1), 'My order has not arrived after five days.');
    await tester.tap(find.text('Send Request'));
    await tester.pumpAndSettle();

    expect(repo.createCalls, 1);
    expect(find.text('Please sign in again to contact support.'), findsOneWidget);
    expect(find.textContaining('Request sent'), findsNothing);
  });

  testWidgets('refund requests require choosing an order', (tester) async {
    _tallScreen(tester);
    final repo = _FakeSupportRepo();
    await tester.pumpWidget(_app(FeedbackScreen(repository: repo)));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Payment or refund'));
    await tester.enterText(find.byType(TextFormField).at(0), 'Refund please');
    await tester.enterText(find.byType(TextFormField).at(1), 'I was charged but the item is out of stock.');
    await tester.tap(find.text('Send Request'));
    await tester.pumpAndSettle();

    expect(repo.createCalls, 0);
    expect(find.text('Please choose the order this refund is for.'), findsOneWidget);
  });

  testWidgets('my requests shows the team reply', (tester) async {
    final repo = _FakeSupportRepo(tickets: [
      SupportTicket(
        id: 't1',
        customerId: 'u1',
        type: 'refund_request',
        subject: 'Charged twice',
        message: 'I think I paid twice for my order.',
        status: 'resolved',
        adminResponse: 'We checked: only one payment was taken.',
        createdAt: DateTime(2026, 11, 28),
      ),
    ]);
    await tester.pumpWidget(_app(SupportRequestsScreen(repository: repo)));
    await tester.pumpAndSettle();

    expect(find.text('Charged twice'), findsOneWidget);
    expect(find.text('RESOLVED'), findsOneWidget);
    expect(find.text('We checked: only one payment was taken.'), findsOneWidget);
  });
}

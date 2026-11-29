import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:salonemarket/features/payment/data/models/payment_settlement_result.dart';
import 'package:salonemarket/features/payment/data/repositories/payment_repository.dart';
import 'package:salonemarket/features/payment/presentation/controllers/payment_notifier.dart';

class _MockPaymentRepository extends Mock implements PaymentRepository {}

void main() {
  late _MockPaymentRepository repo;
  late PaymentNotifier notifier;

  setUp(() {
    repo = _MockPaymentRepository();
    notifier = PaymentNotifier(repository: repo);
  });

  void stubProcess(PaymentSettlementResult r) {
    when(() => repo.processPayment(
          customerOrderId: any(named: 'customerOrderId'),
          method: any(named: 'method'),
          provider: any(named: 'provider'),
          phoneNumber: any(named: 'phoneNumber'),
          idempotencyKey: any(named: 'idempotencyKey'),
          expectedAmount: any(named: 'expectedAmount'),
        )).thenAnswer((_) async => r);
  }

  void stubStatus(PaymentSettlementResult? r) {
    when(() => repo.checkOrderPaymentStatus(
          customerOrderId: any(named: 'customerOrderId'),
        )).thenAnswer((_) async => r);
  }

  Future<void> pay() => notifier.processPayment(
        customerOrderId: 'order-1',
        method: 'mobile_money',
        provider: 'orange_money',
        phoneNumber: '076123456',
        idempotencyKey: 'key-1',
      );

  test('connection drop where payment DID reach Monime → pending, not failed', () async {
    stubProcess(const PaymentSettlementResult(
      isSuccess: false,
      paymentStatus: PaymentRepository.unknownStatus,
    ));
    stubStatus(const PaymentSettlementResult(
      isSuccess: false,
      paymentStatus: 'processing',
      ussdCode: '*715*1*12345#',
    ));

    await pay();

    expect(notifier.isPendingOrTimeout, isTrue);
    expect(notifier.serverDeclined, isFalse);
    expect(notifier.ussdCode, '*715*1*12345#');
  });

  test('connection drop where request never arrived → retryable with SAME key', () async {
    stubProcess(const PaymentSettlementResult(
      isSuccess: false,
      paymentStatus: PaymentRepository.unknownStatus,
    ));
    stubStatus(null); // still offline

    await pay();

    expect(notifier.isFailed, isTrue);
    expect(notifier.serverDeclined, isFalse,
        reason: 'a new idempotency key must not be generated after a network error');
  });

  test('definitive provider decline → server declined, new key allowed', () async {
    stubProcess(const PaymentSettlementResult(
      isSuccess: false,
      paymentStatus: 'failed',
      failureReason: 'Insufficient mobile money balance.',
    ));

    await pay();

    expect(notifier.isFailed, isTrue);
    expect(notifier.serverDeclined, isTrue);
    expect(notifier.errorMessage, contains('Insufficient'));
  });

  test('server reports payment already in flight → switches to status checking', () async {
    stubProcess(const PaymentSettlementResult(
      isSuccess: false,
      paymentStatus: 'processing',
      error: 'Payment cannot be initiated (current payment_status: processing)',
    ));
    stubStatus(const PaymentSettlementResult(
      isSuccess: true,
      paymentStatus: 'paid',
      orderStatus: 'confirmed',
      transactionReference: 'TX-1',
    ));

    final settled = await pay().then((_) => notifier.isSucceeded);

    expect(settled, isTrue);
    expect(notifier.lastResult?.transactionReference, 'TX-1');
  });

  test('USSD code and expiry survive polls that omit them', () async {
    final expiry = DateTime.now().add(const Duration(minutes: 30));
    stubProcess(PaymentSettlementResult(
      isSuccess: false,
      paymentStatus: 'processing',
      ussdCode: '*715*1*999#',
      expiresAt: expiry,
    ));
    stubStatus(const PaymentSettlementResult(isSuccess: false, paymentStatus: 'processing'));

    await pay();
    await notifier.refreshOrderStatus('order-1');

    expect(notifier.ussdCode, '*715*1*999#');
    expect(notifier.expiresAt, expiry);
  });

  test('success response reads `reference` as the transaction reference', () {
    final r = PaymentSettlementResult.fromJson({
      'success': true,
      'payment_status': 'succeeded',
      'reference': 'TXN-ABC',
      'expire_time': '2026-11-28T10:00:00Z',
    });
    expect(r.transactionReference, 'TXN-ABC');
    expect(r.expiresAt, isNotNull);
  });
}

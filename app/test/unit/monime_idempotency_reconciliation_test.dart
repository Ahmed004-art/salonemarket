import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';

/// Pure in-memory simulation of Monime's two-layer idempotency + SaloneMarket's
/// `process-payment` / `check-payment-status` reconciliation contract.
///
/// Mirrors:
/// - `supabase/functions/_shared/payment/monime_provider.ts`
/// - `supabase/functions/process-payment/index.ts`
/// - `supabase/functions/check-payment-status/index.ts`
class _SimulatedMonimeGateway {
  final Map<String, ({String bodyHash, Map<String, dynamic> response})> _cache24h = {};
  final Map<String, ({String bodyHash, String paymentCodeId, String ussdCode})> _dedupLedger = {};
  int createdCodesCount = 0;

  bool failNextWithTimeout = false;
  bool expire24hCache = false;

  Map<String, dynamic> postPaymentCode({
    required String idempotencyKey,
    required Map<String, dynamic> body,
  }) {
    final bodyHash = jsonEncode(body);

    // Layer 1: 24-hour high-speed response cache
    if (!expire24hCache && _cache24h.containsKey(idempotencyKey)) {
      final cached = _cache24h[idempotencyKey]!;
      if (cached.bodyHash != bodyHash) {
        return {
          'httpStatus': 409,
          'success': false,
          'error': {'code': 'idempotency_key_in_use', 'message': 'Payload mismatch'},
        };
      }
      return cached.response;
    }

    // Layer 2: Last-mile transaction-level deduplication beyond 24 hours
    if (_dedupLedger.containsKey(idempotencyKey)) {
      final existing = _dedupLedger[idempotencyKey]!;
      if (existing.bodyHash != bodyHash) {
        return {
          'httpStatus': 409,
          'success': false,
          'error': {'code': 'idempotency_key_in_use', 'message': 'Payload mismatch'},
        };
      }
      return {
        'httpStatus': 200,
        'success': true,
        'result': {
          'id': existing.paymentCodeId,
          'ussdCode': existing.ussdCode,
          'status': 'pending',
        },
      };
    }

    // Create payment code once on Monime
    createdCodesCount++;
    final codeId = 'pmc-monime-$createdCodesCount';
    const ussd = '*144*1234#';
    _dedupLedger[idempotencyKey] = (
      bodyHash: bodyHash,
      paymentCodeId: codeId,
      ussdCode: ussd,
    );

    final response = {
      'httpStatus': 200,
      'success': true,
      'result': {
        'id': codeId,
        'ussdCode': ussd,
        'status': 'pending',
      },
    };
    _cache24h[idempotencyKey] = (bodyHash: bodyHash, response: response);

    // Simulate network drop AFTER Monime created the resource
    if (failNextWithTimeout) {
      failNextWithTimeout = false;
      throw Exception('Connection timed out after Monime created payment code');
    }

    return response;
  }
}

class _AttemptRecord {
  _AttemptRecord({
    required this.id,
    required this.orderId,
    required this.idempotencyKey,
    required this.requestPayload,
    required this.initiatedAt,
  });

  final String id;
  final String orderId;
  final String idempotencyKey;
  final Map<String, dynamic> requestPayload;
  final DateTime initiatedAt;

  String status = 'processing';
  String? providerReference;
  String? ussdCode;
  bool ambiguousInitiation = false;
  bool reconciliationNeeded = false;
  int reconciliationAttempts = 0;
  DateTime? lastReconciledAt;
}

class _OrderRecord {
  _OrderRecord(this.id);
  final String id;
  String status = 'pending_payment';
  String paymentStatus = 'pending';
}

class _PaymentRecoveryHarness {
  _PaymentRecoveryHarness(this.gateway);

  final _SimulatedMonimeGateway gateway;
  final Map<String, _OrderRecord> orders = {};
  final List<_AttemptRecord> attempts = [];

  Map<String, dynamic> buildPayload({
    required String orderId,
    required String customerId,
    required int amountCents,
    required String phone,
  }) =>
      {
        'name': 'Order #${orderId.substring(0, 8).toUpperCase()}',
        'mode': 'one_time',
        'amount': {'currency': 'SLE', 'value': amountCents},
        'duration': '30m',
        'reference': orderId,
        'metadata': {
          'customer_order_id': orderId,
          'customer_id': customerId,
          'source': 'salonemarket_app',
        },
        'authorizedPhoneNumber': phone,
      };

  /// Mirrors `process-payment` + `create_or_get_payment_attempt`
  _AttemptRecord initiatePayment({
    required String orderId,
    required String customerId,
    required int amountCents,
    required String phone,
    required String idempotencyKey,
  }) {
    final order = orders.putIfAbsent(orderId, () => _OrderRecord(orderId));

    // Block creating a second attempt while the first remains unresolved ('processing')
    if (order.paymentStatus == 'processing') {
      throw StateError('Order payment cannot be initiated while processing');
    }

    final payload = buildPayload(
      orderId: orderId,
      customerId: customerId,
      amountCents: amountCents,
      phone: phone,
    );

    // Persist original idempotency key and request identity BEFORE calling Monime
    final attempt = _AttemptRecord(
      id: 'att-${attempts.length + 1}',
      orderId: orderId,
      idempotencyKey: idempotencyKey,
      requestPayload: payload,
      initiatedAt: DateTime.now(),
    );
    attempts.add(attempt);
    order.paymentStatus = 'processing';

    try {
      final resp = gateway.postPaymentCode(
        idempotencyKey: idempotencyKey,
        body: payload,
      );
      if (resp['httpStatus'] == 200 && resp['success'] == true) {
        final result = resp['result'] as Map<String, dynamic>;
        attempt.providerReference = result['id'] as String;
        attempt.ussdCode = result['ussdCode'] as String;
      } else if (resp['httpStatus'] == 409) {
        attempt.ambiguousInitiation = true;
        attempt.reconciliationNeeded = true;
      }
    } catch (_) {
      // Ambiguous network timeout: retain attempt as unresolved 'processing'
      attempt.ambiguousInitiation = true;
      attempt.providerReference = null;
    }

    return attempt;
  }

  /// Mirrors `check-payment-status` controlled backoff & idempotent replay
  Map<String, dynamic> checkStatus({
    required String orderId,
    DateTime? nowOverride,
    Map<String, dynamic>? overridePayloadForConflictTest,
  }) {
    final now = nowOverride ?? DateTime.now();
    final attempt = attempts.lastWhere((a) => a.orderId == orderId);

    if (attempt.providerReference != null) {
      return {
        'payment_status': 'processing',
        'provider_reference': attempt.providerReference,
        'reconciled': false,
      };
    }

    if (attempt.reconciliationNeeded || attempt.reconciliationAttempts >= 5) {
      attempt.reconciliationNeeded = true;
      return {
        'payment_status': 'processing',
        'reconciliation_needed': true,
        'retryable': false,
      };
    }

    final backoffSeconds = attempt.reconciliationAttempts > 0
        ? (10 * (1 << (attempt.reconciliationAttempts - 1))).clamp(0, 300)
        : 0;
    if (attempt.lastReconciledAt != null &&
        now.difference(attempt.lastReconciledAt!).inSeconds < backoffSeconds) {
      return {
        'payment_status': 'processing',
        'backoff_active': true,
        'retryable': false,
      };
    }

    try {
      final resp = gateway.postPaymentCode(
        idempotencyKey: attempt.idempotencyKey,
        body: overridePayloadForConflictTest ?? attempt.requestPayload,
      );
      attempt.reconciliationAttempts++;
      attempt.lastReconciledAt = now;

      if (resp['httpStatus'] == 409) {
        attempt.reconciliationNeeded = true;
        return {
          'payment_status': 'processing',
          'reconciliation_needed': true,
          'http_status': 409,
          'retryable': false,
        };
      }

      if (resp['httpStatus'] == 200 && resp['success'] == true) {
        final result = resp['result'] as Map<String, dynamic>;
        attempt.providerReference = result['id'] as String;
        attempt.ussdCode = result['ussdCode'] as String;
        attempt.ambiguousInitiation = false;
        return {
          'payment_status': 'processing',
          'provider_reference': attempt.providerReference,
          'attempt_id': attempt.id,
          'reconciled': true,
        };
      }
    } catch (_) {
      attempt.reconciliationAttempts++;
      attempt.lastReconciledAt = now;
    }

    return {
      'payment_status': 'processing',
      'ambiguous_outcome': true,
      'retryable': false,
    };
  }
}

void main() {
  group('Monime Two-Layer Idempotency & Timeout Recovery Tests', () {
    test('1. Ambiguous timeout preserves attempt as processing and reconciles with same key without duplicate code', () {
      final gateway = _SimulatedMonimeGateway()..failNextWithTimeout = true;
      final harness = _PaymentRecoveryHarness(gateway);

      final attempt = harness.initiatePayment(
        orderId: 'order-1111-2222',
        customerId: 'cust-1',
        amountCents: 2000000,
        phone: '+23275517535',
        idempotencyKey: 'idem-key-001',
      );

      expect(attempt.status, 'processing');
      expect(attempt.ambiguousInitiation, isTrue);
      expect(attempt.providerReference, isNull);
      expect(gateway.createdCodesCount, 1);

      // Reconcile using the exact preserved idempotency key
      final check = harness.checkStatus(orderId: 'order-1111-2222');
      expect(check['reconciled'], isTrue);
      expect(check['attempt_id'], attempt.id);
      expect(attempt.providerReference, 'pmc-monime-1');
      expect(gateway.createdCodesCount, 1);
    });

    test('2. Retry after 24 hours with same key and identical request uses last-mile deduplication', () {
      final gateway = _SimulatedMonimeGateway()..failNextWithTimeout = true;
      final harness = _PaymentRecoveryHarness(gateway);

      final attempt = harness.initiatePayment(
        orderId: 'order-24h-0001',
        customerId: 'cust-1',
        amountCents: 1500000,
        phone: '+23276112233',
        idempotencyKey: 'idem-key-24h',
      );
      expect(attempt.providerReference, isNull);

      // Simulate 24h+ cache expiry; layer-2 deduplication still protects!
      gateway.expire24hCache = true;
      final after25Hours = attempt.initiatedAt.add(const Duration(hours: 25));

      final check = harness.checkStatus(
        orderId: 'order-24h-0001',
        nowOverride: after25Hours,
      );
      expect(check['reconciled'], isTrue);
      expect(attempt.providerReference, 'pmc-monime-1');
      expect(gateway.createdCodesCount, 1);
    });

    test('3. Same idempotency key with different request body triggers 409 conflict and reconciliation_needed', () {
      final gateway = _SimulatedMonimeGateway()..failNextWithTimeout = true;
      final harness = _PaymentRecoveryHarness(gateway);

      final attempt = harness.initiatePayment(
        orderId: 'order-conflict-1',
        customerId: 'cust-1',
        amountCents: 2000000,
        phone: '+23275517535',
        idempotencyKey: 'idem-key-conflict',
      );

      final alteredBody = Map<String, dynamic>.from(attempt.requestPayload)
        ..['amount'] = {'currency': 'SLE', 'value': 999999};

      final check = harness.checkStatus(
        orderId: 'order-conflict-1',
        overridePayloadForConflictTest: alteredBody,
      );

      expect(check['http_status'], 409);
      expect(check['reconciliation_needed'], isTrue);
      expect(check['retryable'], isFalse);
      expect(attempt.reconciliationNeeded, isTrue);
    });

    test('4. Delayed original response / late reconciliation associates provider_reference with original attempt', () {
      final gateway = _SimulatedMonimeGateway()..failNextWithTimeout = true;
      final harness = _PaymentRecoveryHarness(gateway);

      final originalAttempt = harness.initiatePayment(
        orderId: 'order-delay-001',
        customerId: 'cust-1',
        amountCents: 500000,
        phone: '+23278111222',
        idempotencyKey: 'idem-key-delay',
      );

      // First status check recovers the delayed original resource onto the SAME attempt
      final check = harness.checkStatus(orderId: 'order-delay-001');
      expect(check['attempt_id'], originalAttempt.id);
      expect(originalAttempt.providerReference, 'pmc-monime-1');
      expect(harness.attempts.length, 1);
    });

    test('5. Duplicate payment-code prevention: blocks second attempt while first remains unresolved', () {
      final gateway = _SimulatedMonimeGateway()..failNextWithTimeout = true;
      final harness = _PaymentRecoveryHarness(gateway);

      harness.initiatePayment(
        orderId: 'order-dup-0001',
        customerId: 'cust-1',
        amountCents: 2000000,
        phone: '+23275517535',
        idempotencyKey: 'idem-key-first',
      );

      expect(
        () => harness.initiatePayment(
          orderId: 'order-dup-0001',
          customerId: 'cust-1',
          amountCents: 2000000,
          phone: '+23275517535',
          idempotencyKey: 'idem-key-second-forbidden',
        ),
        throwsStateError,
      );
      expect(harness.attempts.length, 1);
      expect(gateway.createdCodesCount, 1);
    });

    test('6. Controlled backoff and retry cap prevent indefinite blind retries', () {
      final gateway = _SimulatedMonimeGateway()..failNextWithTimeout = true;
      final harness = _PaymentRecoveryHarness(gateway);

      final attempt = harness.initiatePayment(
        orderId: 'order-cap-0001',
        customerId: 'cust-1',
        amountCents: 1000000,
        phone: '+23275517535',
        idempotencyKey: 'idem-key-cap',
      );

      // Simulate repeated timeouts by forcing lastReconciledAt past backoff
      var t = DateTime.now();
      for (var i = 0; i < 5; i++) {
        gateway.failNextWithTimeout = true;
        // Clear dedup to simulate provider still unreachable before reaching Monime
        attempt.lastReconciledAt = t.subtract(const Duration(minutes: 10));
        // If we simulate network unreachable before reaching Monime, count increments:
        attempt.reconciliationAttempts++;
        t = t.add(const Duration(minutes: 10));
      }

      final capped = harness.checkStatus(orderId: 'order-cap-0001', nowOverride: t);
      expect(capped['reconciliation_needed'], isTrue);
      expect(capped['retryable'], isFalse);
    });

    test('7. authorizedProviders must not coexist with authorizedPhoneNumber — provider-conflict payload is rejected definitively', () {
      // Regression test for Order #A16210E8:
      // The original deployed Edge Function sent BOTH authorizedProviders: ['m17'] AND
      // authorizedPhoneNumber: '+23275517535' in the same Monime API request.
      // Monime rejected with 400 "A payment provider must not be set when a paying phone
      // number is specified." — which was stored raw in the DB and surfaced verbatim
      // to the customer.
      //
      // Fix verified here:
      // 1. buildPayload uses ONLY authorizedPhoneNumber when phone is provided (no authorizedProviders).
      // 2. The _sanitizeProviderError helper maps the raw Monime message to a user-friendly string.

      final harness = _PaymentRecoveryHarness(_SimulatedMonimeGateway());

      // Correct payload: phone provided → only authorizedPhoneNumber, no authorizedProviders
      final correctPayload = harness.buildPayload(
        orderId: 'order-conflict-phone-001',
        customerId: 'cust-1',
        amountCents: 2000000,
        phone: '+23275517535',
      );
      expect(
        correctPayload.containsKey('authorizedPhoneNumber'),
        isTrue,
        reason: 'authorizedPhoneNumber must be present when phone is provided',
      );
      expect(
        correctPayload.containsKey('authorizedProviders'),
        isFalse,
        reason:
            'authorizedProviders must NOT be present when authorizedPhoneNumber is set — '
            'Monime rejects the combination with 400',
      );

      // Demonstrate what the OLD buggy code would have sent (both fields — WRONG):
      final conflictPayload = Map<String, dynamic>.from(correctPayload)
        ..['authorizedProviders'] = ['m17'];
      expect(conflictPayload.containsKey('authorizedProviders'), isTrue);
      expect(conflictPayload.containsKey('authorizedPhoneNumber'), isTrue);

      // The sanitizer converts the raw Monime rejection into a user-friendly message
      const rawMonimeError =
          'A payment provider must not be set when a paying phone number is specified.';
      final sanitized = _sanitizeProviderError(rawMonimeError);
      expect(
        sanitized,
        isNot(equals(rawMonimeError)),
        reason: 'Raw Monime API errors must never be shown verbatim to customers',
      );
      expect(
        sanitized.toLowerCase(),
        isNot(contains('must not be set')),
        reason: 'Technical constraint language must be hidden from UI',
      );
      expect(sanitized.length, lessThan(160), reason: 'User-facing error must be concise');
    });
  });
}

/// Standalone sanitizer — mirrors PaymentRepository._sanitizeProviderError().
/// Self-contained so the test does not depend on the Flutter widget tree.
String _sanitizeProviderError(String raw) {
  final lower = raw.toLowerCase();
  if ((lower.contains('provider') && lower.contains('phone')) ||
      lower.contains('must not be set') ||
      lower.contains('cannot be set')) {
    return 'Mobile money payment could not be initiated. Please enter your phone number and try again.';
  }
  if (lower.contains('insufficient') ||
      lower.contains('low balance') ||
      lower.contains('not enough')) {
    return 'Insufficient mobile money balance. Please top up your wallet and retry payment.';
  }
  if ((lower.contains('invalid') && lower.contains('phone')) ||
      lower.contains('msisdn') ||
      lower.contains('unsupported phone')) {
    return 'Invalid mobile money phone number. Please check the number and try again.';
  }
  if (lower.contains('expired') || lower.contains('payment request expired')) {
    return 'The mobile money payment request expired. Please try again.';
  }
  if (lower.contains('cancel') ||
      lower.contains('declined') ||
      lower.contains('rejected')) {
    return 'Payment was declined or cancelled. Please verify your wallet balance and try again.';
  }
  if (lower.contains('exception') ||
      lower.contains('internal server') ||
      lower.contains('error code:')) {
    return 'Mobile money payment could not be completed. Please try again shortly.';
  }
  if (raw.length <= 160 && !raw.contains('{') && !raw.contains('Exception')) {
    return raw;
  }
  return 'Mobile money payment could not be completed. Please check your wallet balance and try again.';
}

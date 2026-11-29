import 'package:flutter/foundation.dart';
import '../../data/models/payment_settlement_result.dart';
import '../../data/repositories/payment_repository.dart';

enum PaymentStatus {
  initial,
  processing,
  succeeded,
  failed,
  pendingOrTimeout,
}

/// Central state manager for payment processing and provider transactions.
class PaymentNotifier extends ChangeNotifier {
  PaymentNotifier({PaymentRepository? repository})
      : _repository = repository ?? PaymentRepository();

  final PaymentRepository _repository;

  PaymentStatus _status = PaymentStatus.initial;
  String? _errorMessage;
  PaymentSettlementResult? _lastResult;
  bool _serverDeclined = false;
  DateTime? _expiresAt;

  PaymentStatus get status => _status;
  bool get isProcessing => _status == PaymentStatus.processing;
  bool get isSucceeded => _status == PaymentStatus.succeeded;
  bool get isFailed => _status == PaymentStatus.failed;
  bool get isPendingOrTimeout => _status == PaymentStatus.pendingOrTimeout;
  bool get canRetry => _status == PaymentStatus.failed;
  String? get errorMessage => _errorMessage;
  PaymentSettlementResult? get lastResult => _lastResult;

  /// True when the server definitively recorded the last attempt as failed.
  /// Only then may the UI generate a fresh idempotency key for a new attempt;
  /// otherwise the previous key must be replayed to avoid double charges.
  bool get serverDeclined => _serverDeclined;

  /// USSD code expiry reported by Monime, retained across status polls.
  DateTime? get expiresAt => _expiresAt;

  /// Last known USSD code, retained across polls that omit it.
  String? _ussdCode;
  String? get ussdCode => _ussdCode;

  void _capture(PaymentSettlementResult r) {
    _lastResult = r;
    if (r.ussdCode != null && r.ussdCode!.isNotEmpty) _ussdCode = r.ussdCode;
    if (r.expiresAt != null) _expiresAt = r.expiresAt;
  }

  /// Executes payment through the payment repository.
  Future<bool> processPayment({
    required String customerOrderId,
    String method = 'mobile_money',
    String provider = 'monime',
    String? phoneNumber,
    String? idempotencyKey,
    double? expectedAmount,
  }) async {
    _status = PaymentStatus.processing;
    _errorMessage = null;
    notifyListeners();

    final result = await _repository.processPayment(
      customerOrderId: customerOrderId,
      method: method,
      provider: provider,
      phoneNumber: phoneNumber,
      idempotencyKey: idempotencyKey,
      expectedAmount: expectedAmount,
    );

    _capture(result);

    if (result.isSuccess) {
      _status = PaymentStatus.succeeded;
      _errorMessage = null;
      _serverDeclined = false;
      notifyListeners();
      return true;
    }

    // Outcome unknown (connection dropped) or the server says a payment is
    // already in flight: verify with the server instead of declaring failure.
    if (result.paymentStatus == PaymentRepository.unknownStatus ||
        result.paymentStatus == 'processing') {
      _status = PaymentStatus.pendingOrTimeout;
      _errorMessage = result.error;
      notifyListeners();
      final settled = await refreshOrderStatus(customerOrderId);
      if (!settled && _status == PaymentStatus.pendingOrTimeout) {
        final serverStatus = _lastResult?.paymentStatus;
        if (serverStatus == 'pending' ||
            serverStatus == PaymentRepository.unknownStatus) {
          // Request never reached the provider; allow a retry with the SAME
          // idempotency key (safe to replay).
          _status = PaymentStatus.failed;
          _serverDeclined = false;
          _errorMessage =
              'We could not reach the payment service. Check your internet connection and tap Retry.';
          notifyListeners();
        }
      }
      return settled;
    }

    _status = PaymentStatus.failed;
    _serverDeclined = result.paymentStatus == 'failed';
    _errorMessage = result.error ?? result.failureReason ?? 'Payment processing failed.';
    notifyListeners();
    return false;
  }

  /// Polls authoritative order status in Supabase to detect asynchronous
  /// Monime webhook settlement after USSD approval.
  Future<bool> refreshOrderStatus(String customerOrderId) async {
    final statusResult = await _repository.checkOrderPaymentStatus(
      customerOrderId: customerOrderId,
    );
    if (statusResult == null) return false;

    if (statusResult.isSuccess) {
      _capture(statusResult);
      _status = PaymentStatus.succeeded;
      _errorMessage = null;
      notifyListeners();
      return true;
    }

    if (statusResult.paymentStatus == 'failed') {
      _capture(statusResult);
      _status = PaymentStatus.failed;
      _serverDeclined = true;
      _ussdCode = null;
      _expiresAt = null;
      _errorMessage =
          statusResult.failureReason ?? 'Payment was cancelled or expired.';
      notifyListeners();
    } else if (statusResult.paymentStatus == 'processing') {
      _capture(statusResult);
      _status = PaymentStatus.pendingOrTimeout;
      _errorMessage = 'Awaiting mobile money confirmation.';
      notifyListeners();
    } else {
      // e.g. 'pending' — no attempt in flight.
      _capture(statusResult);
    }
    return false;
  }

  /// Hydrates initial payment state when opening an existing order from My Orders.
  Future<void> syncFromExistingOrder(String customerOrderId) async {
    await refreshOrderStatus(customerOrderId);
  }

  void clearError() {
    _errorMessage = null;
    notifyListeners();
  }

  void reset() {
    _status = PaymentStatus.initial;
    _errorMessage = null;
    _lastResult = null;
    _serverDeclined = false;
    _ussdCode = null;
    _expiresAt = null;
    notifyListeners();
  }
}

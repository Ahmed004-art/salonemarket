import 'dart:convert';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/services/supabase_service.dart';
import '../models/payment_settlement_result.dart';

/// Repository coordinating payment execution via the `process-payment` Supabase Edge Function.
class PaymentRepository {
  PaymentRepository({SupabaseClient? client}) : _client = client;

  final SupabaseClient? _client;

  SupabaseClient get _effectiveClient {
    if (_client != null) return _client;
    if (AppConstants.isSupabaseConfigured) {
      return Supabase.instance.client;
    }
    throw StateError('Supabase is not configured.');
  }

  /// Marker status for requests whose outcome could not be determined
  /// (network drop, app killed mid-request).
  static const String unknownStatus = 'unknown';

  bool get isReady => _client != null || AppConstants.isSupabaseConfigured;

  String? get currentUserId =>
      _client?.auth.currentUser?.id ?? SupabaseService.instance.currentUserId;

  /// Calls the `process-payment` Edge Function with customer order details,
  /// selected payment provider, and optional client idempotency key.
  Future<PaymentSettlementResult> processPayment({
    required String customerOrderId,
    String method = 'mobile_money',
    String provider = 'monime',
    String? phoneNumber,
    String? idempotencyKey,
    double? expectedAmount,
  }) async {
    if (!isReady) {
      return const PaymentSettlementResult(
        isSuccess: false,
        error: 'Backend database is not configured.',
      );
    }

    final userId = currentUserId;
    if (userId == null) {
      return const PaymentSettlementResult(
        isSuccess: false,
        error: 'Customer is not authenticated.',
      );
    }

    try {
      final payload = <String, dynamic>{
        'customer_order_id': customerOrderId,
        'method': method,
        'provider': provider,
        if (phoneNumber != null && phoneNumber.isNotEmpty)
          'phone_number': phoneNumber,
        if (idempotencyKey != null && idempotencyKey.isNotEmpty)
          'idempotency_key': idempotencyKey,
        if (expectedAmount != null)
          'expected_amount': expectedAmount,
      };

      final response = await _effectiveClient.functions.invoke(
        'process-payment',
        body: payload,
      );

      final rawData = response.data;
      Map<String, dynamic> data;

      if (rawData is Map<String, dynamic>) {
        data = rawData;
      } else if (rawData is String) {
        data = jsonDecode(rawData) as Map<String, dynamic>;
      } else {
        return const PaymentSettlementResult(
          isSuccess: false,
          error: 'Unexpected response format from payment gateway.',
        );
      }

      if (response.status >= 400) {
        return PaymentSettlementResult(
          isSuccess: false,
          // Surfaces e.g. 'processing' when a payment is already in flight so
          // the UI switches to status checking instead of showing a failure.
          paymentStatus: data['payment_status'] as String?,
          error: data['error'] as String? ?? 'Payment processing failed (${response.status}).',
        );
      }

      return PaymentSettlementResult.fromJson(data);
    } on FunctionException catch (e) {
      String errorMessage = 'Payment processing failed.';
      String? status;
      if (e.details is Map) {
        final details = e.details as Map;
        errorMessage = details['error']?.toString() ?? errorMessage;
        status = details['payment_status']?.toString();
      }
      return PaymentSettlementResult(
        isSuccess: false,
        paymentStatus: status,
        error: errorMessage,
      );
    } catch (_) {
      // The request may or may not have reached the server. Never treat this
      // as a definitive failure: the caller must verify with the server first.
      return const PaymentSettlementResult(
        isSuccess: false,
        paymentStatus: unknownStatus,
        error: 'Connection problem. Checking whether your payment request went through...',
      );
    }
  }

  /// Checks the authoritative payment & order status from Supabase (and
  /// `check-payment-status` Edge Function when an attempt is `processing`).
  /// Used to detect live webhook settlement or resolve expired/failed Monime codes.
  Future<PaymentSettlementResult?> checkOrderPaymentStatus({
    required String customerOrderId,
  }) async {
    if (!isReady) return null;
    try {
      final order = await _effectiveClient
          .from('customer_orders')
          .select('id, status, payment_status')
          .eq('id', customerOrderId)
          .maybeSingle();
      if (order == null) return null;

      var paymentStatus = order['payment_status'] as String?;
      var orderStatus = order['status'] as String?;

      // If still processing, ask server-side `check-payment-status` to query Monime
      // without treating network timeouts as failures.
      if (paymentStatus == 'processing') {
        try {
          final fnResp = await _effectiveClient.functions.invoke(
            'check-payment-status',
            body: {'customer_order_id': customerOrderId},
          );
          if (fnResp.status == 200 && fnResp.data is Map<String, dynamic>) {
            final fnData = fnResp.data as Map<String, dynamic>;
            paymentStatus = fnData['payment_status']?.toString() ?? paymentStatus;
            orderStatus = fnData['order_status']?.toString() ?? orderStatus;
            if (paymentStatus == 'failed') {
              final rawFn = fnData['failure_reason']?.toString() ??
                  'Payment was cancelled, expired, or declined.';
              final cleanFn = _sanitizeProviderError(rawFn);
              return PaymentSettlementResult(
                isSuccess: false,
                customerOrderId: customerOrderId,
                orderStatus: orderStatus,
                paymentStatus: 'failed',
                failureReason: cleanFn,
                error: cleanFn,
              );
            }
          }
        } catch (_) {
          // Non-fatal: fall through to authoritative DB read.
        }
      }

      if (paymentStatus == 'paid' && orderStatus == 'confirmed') {
        final tx = await _effectiveClient
            .from('transactions')
            .select('id, reference, is_simulated')
            .eq('customer_order_id', customerOrderId)
            .eq('status', 'succeeded')
            .order('created_at', ascending: false)
            .limit(1)
            .maybeSingle();

        return PaymentSettlementResult(
          isSuccess: true,
          customerOrderId: customerOrderId,
          orderStatus: orderStatus,
          paymentStatus: paymentStatus,
          transactionId: tx?['id'] as String?,
          transactionReference: tx?['reference'] as String?,
          isSimulated: tx?['is_simulated'] as bool? ?? false,
        );
      }

      // Fetch latest attempt for accurate failure_reason / ussd_code
      final latestAttempt = await _effectiveClient
          .from('payment_attempts')
          .select('status, failure_reason, metadata')
          .eq('customer_order_id', customerOrderId)
          .order('initiated_at', ascending: false)
          .limit(1)
          .maybeSingle();

      final attemptMeta = latestAttempt?['metadata'] as Map<String, dynamic>?;
      final attemptReason = latestAttempt?['failure_reason']?.toString();
      final attemptUssd = attemptMeta?['ussd_code']?.toString();

      if (paymentStatus == 'failed') {
        final rawReason = attemptReason ?? 'Payment was cancelled, expired, or declined.';
        // Sanitize raw provider error messages that may have been stored by older
        // Edge Function versions before mapFailureReason was introduced.
        final reason = _sanitizeProviderError(rawReason);
        return PaymentSettlementResult(
          isSuccess: false,
          customerOrderId: customerOrderId,
          orderStatus: orderStatus,
          paymentStatus: paymentStatus,
          failureReason: reason,
          error: reason,
        );
      }

      return PaymentSettlementResult(
        isSuccess: false,
        customerOrderId: customerOrderId,
        orderStatus: orderStatus,
        paymentStatus: paymentStatus ?? 'processing',
        ussdCode: attemptUssd,
        expiresAt: DateTime.tryParse(attemptMeta?['expire_time']?.toString() ?? '')
            ?.toLocal(),
      );
    } catch (_) {
      return null;
    }
  }

  /// Maps raw provider error messages (which may have been stored in the DB by older
  /// Edge Function versions) to user-friendly strings, so internal API rejection
  /// details are never displayed verbatim to customers.
  static String _sanitizeProviderError(String raw) {
    final lower = raw.toLowerCase();
    // Monime: "A payment provider must not be set when a paying phone number is specified."
    // This happened when both authorizedProviders and authorizedPhoneNumber were sent.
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
    if (lower.contains('invalid') && lower.contains('phone') ||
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
    // If raw message is short and human-readable (no stack traces / JSON) return as-is
    if (raw.length <= 160 && !raw.contains('{') && !raw.contains('Exception')) {
      return raw;
    }
    return 'Mobile money payment could not be completed. Please check your wallet balance and try again.';
  }

  /// Fetches structured receipt for a settled order via the `generate-receipt` Edge Function.
  Future<Map<String, dynamic>?> getReceipt({required String customerOrderId}) async {
    if (!isReady) return null;
    try {
      final response = await _effectiveClient.functions.invoke(
        'generate-receipt',
        body: {'customer_order_id': customerOrderId},
      );
      final rawData = response.data;
      if (rawData is Map<String, dynamic>) {
        return rawData;
      } else if (rawData is String) {
        return jsonDecode(rawData) as Map<String, dynamic>;
      }
      return null;
    } catch (_) {
      return null;
    }
  }
}

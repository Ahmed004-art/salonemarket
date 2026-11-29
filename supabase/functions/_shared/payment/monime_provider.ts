import {
  IPaymentProvider,
  PaymentExecutionOutcome,
  PaymentInitiationRequest,
  PaymentProviderType,
} from './types.ts';

/**
 * Monime Payment Provider
 * Connects to Monime's Sierra Leone Payment Gateway API
 * Supporting Orange Money (m17) and AfriMoney (m18) with SLE currency.
 */
export class MonimePaymentProvider implements IPaymentProvider {
  readonly providerType: PaymentProviderType;

  private readonly token: string;
  private readonly spaceId: string;
  private readonly apiVersion = 'caph.2025-08-23';

  constructor(providerType: PaymentProviderType = 'monime') {
    this.providerType = providerType;
    this.token = Deno.env.get('MONIME_ACCESS_TOKEN') || '';
    this.spaceId = Deno.env.get('MONIME_SPACE_ID') || '';
  }

  /**
   * Normalizes Sierra Leone phone numbers to international E.164 format (+232...)
   */
  private formatPhoneNumber(phone?: string): string | undefined {
    if (!phone) return undefined;
    const clean = phone.replace(/[^0-9+]/g, '').trim();
    if (!clean) return undefined;

    if (clean.startsWith('+232')) return clean;
    if (clean.startsWith('232')) return `+${clean}`;
    if (clean.startsWith('0')) return `+232${clean.substring(1)}`;
    if (clean.length === 8) return `+232${clean}`;
    return clean;
  }

  /**
   * Maps Monime API error codes/messages to safe, actionable customer messages
   * without exposing raw internal provider payloads.
   */
  private mapFailureReason(data: Record<string, any>, status: number): string {
    const rawCode = String(data?.error?.code || data?.code || '').toLowerCase();
    const rawMsg = String(
      data?.error?.message || data?.messages?.[0] || ''
    ).toLowerCase();

    if (
      rawCode.includes('insufficient') ||
      rawMsg.includes('insufficient') ||
      rawMsg.includes('low balance') ||
      rawMsg.includes('not enough')
    ) {
      return 'Insufficient mobile money balance. Please fund your wallet and retry payment.';
    }
    if (
      (rawMsg.includes('provider') && rawMsg.includes('phone')) ||
      rawMsg.includes('must not be set') ||
      rawMsg.includes('cannot be set') ||
      rawCode.includes('provider_phone_conflict')
    ) {
      return 'Mobile money payment could not be initiated. Please enter your phone number and try again.';
    }
    if (rawMsg.includes('phone') || rawMsg.includes('msisdn') || rawMsg.includes('number')) {
      return 'Invalid or unsupported mobile money phone number. Please check the number and try again.';
    }
    if (rawMsg.includes('expired') || rawMsg.includes('timeout')) {
      return 'The mobile money payment request expired. Please try again.';
    }
    if (rawMsg.includes('cancel') || rawMsg.includes('declined') || rawMsg.includes('rejected')) {
      return 'The mobile money payment was declined or cancelled. Please verify your wallet balance and try again.';
    }
    if (status >= 500) {
      return 'Mobile money gateway is temporarily unavailable. Please try again shortly.';
    }
    return 'Mobile money payment could not be completed. Please check your wallet balance and try again.';
  }

  /**
   * Builds the deterministic Monime `POST /v1/payment-codes` request body.
   * Reused identically across initial calls and idempotent replays.
   */
  buildPaymentCodePayload(request: PaymentInitiationRequest): Record<string, unknown> {
    if (request.exactPayload) {
      return request.exactPayload;
    }

    // Map provider to Monime provider IDs:
    // m17 = Orange Money, m18 = AfriMoney
    let authorizedProviders: string[] = ['m17', 'm18'];
    if (this.providerType === 'orange_money') {
      authorizedProviders = ['m17'];
    } else if (this.providerType === 'afrimoney') {
      authorizedProviders = ['m18'];
    }

    const formattedPhone = this.formatPhoneNumber(request.phoneNumber);
    const amountInCents = Math.round(request.amount * 100);

    const payload: Record<string, unknown> = {
      name: `Order #${request.customerOrderId.substring(0, 8).toUpperCase()}`,
      mode: 'one_time',
      amount: {
        currency: 'SLE',
        value: amountInCents,
      },
      duration: '30m',
      reference: request.customerOrderId,
      metadata: {
        customer_order_id: request.customerOrderId,
        customer_id: request.customerId,
        source: 'salonemarket_app',
      },
    };

    if (formattedPhone) {
      payload.authorizedPhoneNumber = formattedPhone;
    } else {
      payload.authorizedProviders = authorizedProviders;
    }

    return payload;
  }

  async processPayment(request: PaymentInitiationRequest): Promise<PaymentExecutionOutcome> {
    if (!this.token || !this.spaceId) {
      return {
        status: 'failed',
        providerReference: 'MONIME-ERR-NO-CREDS',
        failureReason: 'Monime credentials are not configured on the server',
        isSimulated: false,
      };
    }

    const isTestToken = this.token.startsWith('mon_test_');
    const idempotencyKey =
      request.idempotencyKey ||
      `monime-${request.customerOrderId}-${crypto.randomUUID().substring(0, 8)}`;
    const payload = this.buildPaymentCodePayload(request);

    try {
      const response = await fetch('https://api.monime.io/v1/payment-codes', {
        method: 'POST',
        headers: {
          'Authorization': `Bearer ${this.token}`,
          'Monime-Space-Id': this.spaceId,
          'Monime-Version': this.apiVersion,
          'Idempotency-Key': idempotencyKey,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify(payload),
        signal: AbortSignal.timeout(25000),
      });

      const isAmbiguousHttpStatus =
        response.status === 408 || response.status === 429 || response.status >= 500;
      const retryAfterHeader = response.headers.get('retry-after');
      const retryAfterSeconds = retryAfterHeader ? Number(retryAfterHeader) || undefined : undefined;

      let data: Record<string, any> = {};
      try {
        data = await response.json();
      } catch {
        // Non-JSON or truncated body from gateway: treat as ambiguous if 5xx/408/429
        if (isAmbiguousHttpStatus || !response.ok) {
          return {
            status: 'timeout',
            providerReference: '',
            failureReason:
              'Payment request status is uncertain due to an incomplete gateway response. Please check status before retrying.',
            isSimulated: isTestToken,
            metadata: {
              ambiguous_initiation: true,
              monime_idempotency_key: idempotencyKey,
              monime_request_payload: payload,
              http_status: response.status,
              ...(retryAfterSeconds ? { retry_after_seconds: retryAfterSeconds } : {}),
            },
          };
        }
      }

      if (isAmbiguousHttpStatus) {
        console.warn('Monime API ambiguous HTTP status:', response.status, data);
        return {
          status: 'timeout',
          providerReference: '',
          failureReason:
            'Mobile money gateway timed out or is temporarily busy. Please check payment status before retrying.',
          isSimulated: isTestToken,
          metadata: {
            ambiguous_initiation: true,
            monime_idempotency_key: idempotencyKey,
            monime_request_payload: payload,
            http_status: response.status,
            ...(retryAfterSeconds ? { retry_after_seconds: retryAfterSeconds } : {}),
          },
        };
      }

      if (response.status === 409) {
        console.error('Monime API 409 idempotency conflict:', data);
        return {
          status: 'timeout',
          providerReference: '',
          failureReason:
            'Idempotency key conflict detected with payment gateway. Flagged for reconciliation.',
          isSimulated: isTestToken,
          metadata: {
            ambiguous_initiation: true,
            reconciliation_needed: true,
            idempotency_conflict: true,
            monime_idempotency_key: idempotencyKey,
            monime_request_payload: payload,
            http_status: 409,
          },
        };
      }

      if (!response.ok || !data.success) {
        console.error('Monime API definitive rejection:', response.status, data);
        const errorMsg = this.mapFailureReason(data, response.status);

        return {
          status: 'failed',
          providerReference: `MONIME-FAIL-${crypto.randomUUID().substring(0, 8)}`,
          failureReason: errorMsg,
          isSimulated: isTestToken,
        };
      }

      const result = data.result;
      const ussdCode = result.ussdCode as string;

      return {
        status: 'processing',
        providerReference: result.id,
        ussdCode,
        requiresAction: true,
        actionMessage: `Dial ${ussdCode} on your handset to approve the payment with your PIN.`,
        isSimulated: isTestToken,
        metadata: {
          monime_payment_code_id: result.id,
          ussd_code: ussdCode,
          expire_time: result.expireTime,
          authorized_providers: result.authorizedProviders,
          financial_account_id: result.financialAccountId,
          monime_request_payload: payload,
        },
      };
    } catch (err: unknown) {
      console.error('Ambiguous network/timeout error communicating with Monime API:', err);
      return {
        status: 'timeout',
        providerReference: '',
        failureReason:
          'Payment request outcome is uncertain due to a network timeout. Check status to reconcile safely.',
        isSimulated: isTestToken,
        metadata: {
          ambiguous_initiation: true,
          monime_idempotency_key: idempotencyKey,
          monime_request_payload: payload,
          network_error: err instanceof Error ? err.name : 'unknown',
        },
      };
    }
  }
}

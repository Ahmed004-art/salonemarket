import { serve } from 'https://deno.land/std@0.168.0/http/server.ts'
import { corsHeaders } from '../_shared/cors.ts'
import { createAdminClient } from '../_shared/supabase_client.ts'
import { getAuthenticatedUser } from '../_shared/auth.ts'
import { PaymentProviderFactory } from '../_shared/payment/provider_factory.ts'
import { PaymentProviderType } from '../_shared/payment/types.ts'

/**
 * Authoritative Server-Side Payment Status Check
 *
 * Queries Supabase and, for unresolved live Monime attempts (`processing`),
 * queries Monime's `/v1/payment-codes/{id}` endpoint to resolve stuck
 * `processing` orders (e.g. missed webhooks or expired USSD prompts) without
 * ever treating network timeouts as definitive payment failures.
 */
serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders })

  try {
    const supabase = createAdminClient()
    const user = await getAuthenticatedUser(req, supabase)

    let customerOrderId: string | undefined
    try {
      const body = await req.json()
      customerOrderId = body?.customer_order_id
    } catch {
      return new Response(JSON.stringify({ error: 'Invalid JSON body' }), {
        status: 400,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }

    if (!customerOrderId) {
      return new Response(JSON.stringify({ error: 'customer_order_id is required' }), {
        status: 400,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }

    // 1. Verify ownership and fetch order
    const { data: order, error: orderErr } = await supabase
      .from('customer_orders')
      .select('id, customer_id, status, payment_status, total')
      .eq('id', customerOrderId)
      .single()

    if (orderErr || !order) {
      return new Response(JSON.stringify({ error: 'Order not found' }), {
        status: 404,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }

    if (order.customer_id !== user.id) {
      return new Response(JSON.stringify({ error: 'Forbidden: you do not own this order' }), {
        status: 403,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }

    // 2. If already terminal in DB, return authoritative state immediately
    if (order.payment_status === 'paid') {
      return new Response(
        JSON.stringify({
          success: true,
          customer_order_id: order.id,
          order_status: order.status,
          payment_status: 'paid',
        }),
        { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      )
    }

    // 3. Look up latest payment attempt
    const { data: attempt } = await supabase
      .from('payment_attempts')
      .select('id, status, provider, provider_reference, amount, currency, is_simulated, failure_reason, metadata, idempotency_key, initiated_at')
      .eq('customer_order_id', customerOrderId)
      .order('initiated_at', { ascending: false })
      .limit(1)
      .maybeSingle()

    // Only the in-house simulated provider has nothing to query. Monime attempts made
    // with a `mon_test_` token are also flagged is_simulated, but they still have a
    // real Monime payment code that must be polled.
    if (!attempt || attempt.status !== 'processing' || attempt.provider === 'simulated') {
      return new Response(
        JSON.stringify({
          success: false,
          customer_order_id: order.id,
          order_status: order.status,
          payment_status: order.payment_status,
          failure_reason: attempt?.failure_reason ?? null,
          ussd_code: attempt?.metadata?.ussd_code ?? null,
          retryable: order.status === 'pending_payment' && ['pending', 'failed'].includes(order.payment_status),
        }),
        { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      )
    }

    // 3b. Reconcile ambiguous initiation timeout (no provider_reference persisted yet).
    // Monime provides two protection layers:
    //   1. A 24-hour high-speed idempotency response cache per Space.
    //   2. Last-mile transaction-level deduplication that continues beyond 24 hours
    //      for identical retries (same Idempotency-Key, method, URL, and request body).
    // We replay ONLY with the original idempotency_key and exact persisted request payload,
    // using controlled exponential backoff and a max retry cap.
    if (!attempt.provider_reference) {
      if (!attempt.idempotency_key) {
        return new Response(
          JSON.stringify({
            success: false,
            customer_order_id: order.id,
            order_status: order.status,
            payment_status: 'processing',
            reconciliation_needed: true,
            message: 'Payment initiation status is uncertain and requires support verification before retrying.',
            retryable: false,
          }),
          { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        )
      }

      const meta = (attempt.metadata || {}) as Record<string, any>
      if (meta.idempotency_conflict || meta.reconciliation_needed) {
        return new Response(
          JSON.stringify({
            success: false,
            customer_order_id: order.id,
            order_status: order.status,
            payment_status: 'processing',
            reconciliation_needed: true,
            message: 'Payment initiation requires manual reconciliation before retrying.',
            retryable: false,
          }),
          { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        )
      }

      const maxReconciliationAttempts = 5
      const prevAttempts = Number(meta.reconciliation_attempts || 0)
      if (prevAttempts >= maxReconciliationAttempts) {
        await supabase
          .from('payment_attempts')
          .update({
            metadata: { ...meta, reconciliation_needed: true },
            updated_at: new Date().toISOString(),
          })
          .eq('id', attempt.id)

        return new Response(
          JSON.stringify({
            success: false,
            customer_order_id: order.id,
            order_status: order.status,
            payment_status: 'processing',
            reconciliation_needed: true,
            message: 'Payment gateway could not be reached after multiple safe checks. Flagged for reconciliation.',
            retryable: false,
          }),
          { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        )
      }

      // Controlled exponential backoff (10s, 20s, 40s, 80s, 160s, or provider Retry-After)
      const lastReconciledMs = meta.last_reconciled_at ? Date.parse(String(meta.last_reconciled_at)) : 0
      const backoffSeconds = Math.max(
        Number(meta.retry_after_seconds || 0),
        prevAttempts > 0 ? Math.min(300, 10 * Math.pow(2, prevAttempts - 1)) : 0
      )
      if (lastReconciledMs > 0 && Date.now() - lastReconciledMs < backoffSeconds * 1000) {
        const remaining = Math.ceil((backoffSeconds * 1000 - (Date.now() - lastReconciledMs)) / 1000)
        return new Response(
          JSON.stringify({
            success: false,
            customer_order_id: order.id,
            order_status: order.status,
            payment_status: 'processing',
            ambiguous_outcome: true,
            retry_after_seconds: remaining,
            message: `Waiting ${remaining}s before re-checking mobile money gateway.`,
            retryable: false,
          }),
          { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        )
      }

      const providerType = (attempt.provider || 'monime') as PaymentProviderType
      const paymentProvider = PaymentProviderFactory.getProvider(providerType)
      const exactPayload =
        meta.monime_request_payload && typeof meta.monime_request_payload === 'object'
          ? (meta.monime_request_payload as Record<string, unknown>)
          : undefined

      const replayOutcome = await paymentProvider.processPayment({
        customerOrderId: order.id,
        customerId: user.id,
        amount: Number(attempt.amount),
        currency: attempt.currency || 'SLE',
        paymentMethod: 'mobile_money',
        provider: providerType,
        phoneNumber: meta.phone_number ?? undefined,
        idempotencyKey: attempt.idempotency_key,
        exactPayload,
      })

      if (replayOutcome.status === 'failed') {
        const reason = replayOutcome.failureReason || 'Payment initiation was declined by the provider.'
        const { data: settleRes, error: settleErr } = await supabase.rpc('settle_order_payment', {
          p_customer_order_id: order.id,
          p_payment_attempt_id: attempt.id,
          p_customer_id: user.id,
          p_payment_status: 'failed',
          p_amount: Number(attempt.amount),
          p_currency: attempt.currency || 'SLE',
          p_provider_reference: replayOutcome.providerReference || null,
          p_failure_reason: reason,
          p_metadata: { source: 'check_payment_status_idempotent_replay' },
        })
        if (settleErr) {
          return new Response(
            JSON.stringify({ error: settleErr.message || 'Failed to record payment failure' }),
            { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
          )
        }
        return new Response(
          JSON.stringify({
            success: false,
            customer_order_id: order.id,
            order_status: settleRes?.order_status || 'pending_payment',
            payment_status: settleRes?.payment_status || 'failed',
            failure_reason: reason,
            retryable: (settleRes?.order_status || order.status) === 'pending_payment',
          }),
          { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        )
      }

      if (replayOutcome.status === 'timeout' || !replayOutcome.providerReference) {
        const updatedMeta = {
          ...meta,
          ...(replayOutcome.metadata || {}),
          reconciliation_attempts: prevAttempts + 1,
          last_reconciled_at: new Date().toISOString(),
        }
        await supabase
          .from('payment_attempts')
          .update({
            metadata: updatedMeta,
            updated_at: new Date().toISOString(),
          })
          .eq('id', attempt.id)

        return new Response(
          JSON.stringify({
            success: false,
            customer_order_id: order.id,
            order_status: order.status,
            payment_status: 'processing',
            ambiguous_outcome: !updatedMeta.reconciliation_needed,
            reconciliation_needed: Boolean(updatedMeta.reconciliation_needed),
            message: replayOutcome.failureReason || 'Still waiting for confirmation from your mobile money provider.',
            retryable: false,
          }),
          { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        )
      }

      // Recovered original payment code from Monime idempotency replay -> associate with original attempt
      attempt.provider_reference = replayOutcome.providerReference
      attempt.metadata = {
        ...meta,
        ...(replayOutcome.metadata || {}),
        ussd_code: replayOutcome.ussdCode ?? meta.ussd_code ?? null,
        ambiguous_initiation: false,
        reconciliation_attempts: prevAttempts + 1,
        last_reconciled_at: new Date().toISOString(),
      }
      await supabase
        .from('payment_attempts')
        .update({
          provider_reference: attempt.provider_reference,
          metadata: attempt.metadata,
          updated_at: new Date().toISOString(),
        })
        .eq('id', attempt.id)
    }

    // 4. Query Monime for authoritative status of the in-flight payment code
    const token = Deno.env.get('MONIME_ACCESS_TOKEN') || ''
    const spaceId = Deno.env.get('MONIME_SPACE_ID') || ''
    if (!token || !spaceId) {
      return new Response(
        JSON.stringify({
          success: false,
          customer_order_id: order.id,
          order_status: order.status,
          payment_status: 'processing',
          message: 'Awaiting payment confirmation.',
          retryable: false,
        }),
        { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      )
    }

    try {
      const monimeResp = await fetch(
        `https://api.monime.io/v1/payment-codes/${encodeURIComponent(attempt.provider_reference)}`,
        {
          method: 'GET',
          headers: {
            'Authorization': `Bearer ${token}`,
            'Monime-Space-Id': spaceId,
            'Monime-Version': 'caph.2025-08-23',
          },
        }
      )

      if (!monimeResp.ok) {
        // Provider unreachable or transient error: retain processing state!
        return new Response(
          JSON.stringify({
            success: false,
            customer_order_id: order.id,
            order_status: order.status,
            payment_status: 'processing',
            ussd_code: attempt.metadata?.ussd_code ?? null,
            message: 'Payment confirmation is still pending from mobile money provider.',
            retryable: false,
          }),
          { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        )
      }

      const monimeData = await monimeResp.json()
      const resultObj = monimeData?.result
      const codeStatus = String(resultObj?.status || '').toLowerCase()

      if (resultObj?.id && String(resultObj.id) !== String(attempt.provider_reference)) {
        return new Response(
          JSON.stringify({ error: 'Provider reference mismatch in status response' }),
          { status: 502, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        )
      }

      if (codeStatus === 'completed') {
        // Validate authoritative currency and amount from Monime before settling
        const rawCents = resultObj?.amount?.value
        const monimeCurrency = resultObj?.amount?.currency || 'SLE'
        if (monimeCurrency !== 'SLE') {
          return new Response(
            JSON.stringify({ error: `Currency mismatch from provider: ${monimeCurrency}` }),
            { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
          )
        }
        if (rawCents !== undefined && rawCents !== null) {
          const monimeAmountSLE = Number(rawCents) / 100.0
          if (Math.abs(monimeAmountSLE - Number(attempt.amount)) > 0.01) {
            return new Response(
              JSON.stringify({
                error: `Amount mismatch: expected ${attempt.amount}, provider reported ${monimeAmountSLE}`,
              }),
              { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
            )
          }
        }

        const { data: settleRes, error: settleErr } = await supabase.rpc('settle_order_payment', {
          p_customer_order_id: order.id,
          p_payment_attempt_id: attempt.id,
          p_customer_id: user.id,
          p_payment_status: 'succeeded',
          p_amount: Number(attempt.amount),
          p_currency: attempt.currency || 'SLE',
          p_provider_reference: attempt.provider_reference,
          p_metadata: { source: 'check_payment_status_poll' },
        })

        if (settleErr) {
          return new Response(
            JSON.stringify({ error: settleErr.message || 'Failed to settle payment' }),
            { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
          )
        }

        if (settleRes?.reconciliation_needed) {
          return new Response(
            JSON.stringify({
              success: false,
              reconciliation_needed: true,
              duplicate_payment: settleRes?.duplicate_payment ?? false,
              customer_order_id: order.id,
              order_status: settleRes?.order_status || order.status,
              payment_status: settleRes?.payment_status || order.payment_status,
              transaction_id: settleRes?.transaction_id,
              reference: settleRes?.transaction_reference,
              message: settleRes?.error || 'Payment flagged for administrator reconciliation.',
              retryable: false,
            }),
            { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
          )
        }

        return new Response(
          JSON.stringify({
            success: true,
            customer_order_id: order.id,
            order_status: settleRes?.order_status || 'confirmed',
            payment_status: 'paid',
            transaction_id: settleRes?.transaction_id,
            reference: settleRes?.transaction_reference,
          }),
          { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        )
      }

      if (codeStatus === 'cancelled' || codeStatus === 'expired' || codeStatus === 'failed') {
        const mappedReason =
          codeStatus === 'expired'
            ? 'Your mobile money payment session expired before approval. Please try again.'
            : 'The mobile money payment was cancelled or declined. Please check your wallet balance and try again.'

        const { data: settleRes, error: settleErr } = await supabase.rpc('settle_order_payment', {
          p_customer_order_id: order.id,
          p_payment_attempt_id: attempt.id,
          p_customer_id: user.id,
          p_payment_status: 'failed',
          p_amount: Number(attempt.amount),
          p_currency: attempt.currency || 'SLE',
          p_provider_reference: attempt.provider_reference,
          p_failure_reason: mappedReason,
          p_metadata: { source: 'check_payment_status_poll', monime_status: codeStatus },
        })

        if (settleErr) {
          return new Response(
            JSON.stringify({ error: settleErr.message || 'Failed to record payment failure' }),
            { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
          )
        }

        return new Response(
          JSON.stringify({
            success: false,
            customer_order_id: order.id,
            order_status: settleRes?.order_status || 'pending_payment',
            payment_status: settleRes?.payment_status || 'failed',
            failure_reason: mappedReason,
            retryable: (settleRes?.order_status || order.status) === 'pending_payment',
          }),
          { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        )
      }

      // Still pending / processed at provider -> keep processing
      return new Response(
        JSON.stringify({
          success: false,
          customer_order_id: order.id,
          order_status: order.status,
          payment_status: 'processing',
          ussd_code: attempt.metadata?.ussd_code ?? null,
          message: 'Awaiting mobile money PIN approval on your phone.',
          retryable: false,
        }),
        { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      )
    } catch {
      // Network timeout querying provider: NEVER treat timeout as failure
      return new Response(
        JSON.stringify({
          success: false,
          customer_order_id: order.id,
          order_status: order.status,
          payment_status: 'processing',
          ussd_code: attempt.metadata?.ussd_code ?? null,
          message: 'Still waiting for confirmation from your mobile money provider.',
          retryable: false,
        }),
        { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      )
    }
  } catch (err: unknown) {
    // Auth helper throws a ready-made 401 Response for missing/expired tokens.
    if (err instanceof Response) return err
    const message = err instanceof Error ? err.message : 'Internal server error'
    return new Response(JSON.stringify({ error: message }), {
      status: 500,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    })
  }
})

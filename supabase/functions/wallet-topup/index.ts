import { serve } from 'https://deno.land/std@0.168.0/http/server.ts'
import { createAdminClient } from '../_shared/supabase_client.ts'
import { getAuthenticatedUser } from '../_shared/auth.ts'
import {
  json,
  monimeRequest,
  providerId,
  safeFailureMessage,
  toE164SierraLeone,
} from '../_shared/monime_client.ts'

/**
 * Wallet top-up through a Monime payment code.
 *
 * POST { action: "create", amount, provider, phone_number?, idempotency_key }
 *   -> creates (or returns) the top-up and its USSD code.
 * POST { action: "status", topup_id }
 *   -> asks Monime for the outcome and credits the wallet if it was paid.
 *
 * The wallet is only ever credited by settle_wallet_topup, which is idempotent,
 * so the webhook and this status check can both run safely.
 */

type Topup = {
  id: string
  user_id: string
  amount: number
  status: string
  provider: string
  phone_number: string | null
  provider_reference: string | null
  ussd_code: string | null
  expires_at: string | null
  failure_reason: string | null
  metadata: Record<string, any>
}

function present(t: Topup, extra: Record<string, unknown> = {}) {
  return {
    topup_id: t.id,
    status: t.status,
    amount: Number(t.amount),
    provider: t.provider,
    ussd_code: t.ussd_code,
    expires_at: t.expires_at,
    failure_reason: t.failure_reason,
    ...extra,
  }
}

function buildPayload(t: Topup): Record<string, unknown> {
  const payload: Record<string, unknown> = {
    name: 'SaloneMarket wallet top-up',
    mode: 'one_time',
    amount: { currency: 'SLE', value: Math.round(Number(t.amount) * 100) },
    duration: '30m',
    reference: t.id,
    metadata: { kind: 'wallet_topup', topup_id: t.id, user_id: t.user_id, source: 'salonemarket_app' },
  }
  // Monime rejects a request that sets both a paying number and providers.
  if (t.phone_number) payload.authorizedPhoneNumber = t.phone_number
  else payload.authorizedProviders = [providerId(t.provider) ?? 'm17']
  return payload
}

serve(async (req) => {
  if (req.method === 'OPTIONS') return json({ ok: true })
  if (req.method !== 'POST') return json({ error: 'Method not allowed' }, 405)

  const supabase = createAdminClient()
  try {
    const user = await getAuthenticatedUser(req, supabase)
    const body = await req.json().catch(() => ({}))
    const action = String(body?.action || 'create')

    // ------------------------------------------------------------------
    // Load and (re)initiate helpers
    // ------------------------------------------------------------------
    const load = async (id: string): Promise<Topup | null> => {
      const { data } = await supabase.from('wallet_topups').select('*').eq('id', id).eq('user_id', user.id).maybeSingle()
      return data as Topup | null
    }

    const initiate = async (t: Topup): Promise<Response> => {
      const payload =
        t.metadata?.monime_request_payload && typeof t.metadata.monime_request_payload === 'object'
          ? t.metadata.monime_request_payload
          : buildPayload(t)
      if (!t.metadata?.monime_request_payload) {
        // Saved before calling Monime so a retry sends the identical body.
        await supabase.from('wallet_topups')
          .update({ metadata: { ...(t.metadata || {}), monime_request_payload: payload } })
          .eq('id', t.id)
      }

      const outcome = await monimeRequest('POST', '/v1/payment-codes', payload, `topup-${t.id}`)
      if (outcome.kind === 'ok') {
        const r = outcome.result
        const { data: updated } = await supabase.from('wallet_topups').update({
          provider_reference: String(r.id),
          ussd_code: r.ussdCode ?? null,
          expires_at: r.expireTime ?? null,
        }).eq('id', t.id).select('*').single()
        const row = (updated ?? t) as Topup
        return json(present(row, {
          message: row.ussd_code
            ? `Dial ${row.ussd_code} and approve with your PIN.`
            : 'Approve the payment on your phone.',
        }))
      }
      if (outcome.kind === 'rejected') {
        const reason = safeFailureMessage(outcome.data, outcome.status)
        console.error('Monime rejected top-up', t.id, outcome.status, JSON.stringify(outcome.data))
        await supabase.rpc('settle_wallet_topup', {
          p_topup_id: t.id, p_status: 'failed', p_amount: null, p_provider_reference: null,
          p_failure_reason: reason, p_metadata: { http_status: outcome.status },
        })
        return json(present({ ...t, status: 'failed', failure_reason: reason }, { message: reason }))
      }
      if (outcome.kind === 'not_configured') {
        return json({ error: 'Mobile money is not configured on the server.' }, 503)
      }
      return json(present(t, {
        message: 'Mobile money is slow to respond. Your top-up is safe; check again in a moment.',
        retry_after_seconds: outcome.retryAfterSeconds ?? 10,
      }), 202)
    }

    // ------------------------------------------------------------------
    // create
    // ------------------------------------------------------------------
    if (action === 'create') {
      const amount = Number(body?.amount)
      const provider = String(body?.provider || '')
      const key = String(body?.idempotency_key || '')
      if (!Number.isFinite(amount) || amount < 1 || amount > 50000) {
        return json({ error: 'Enter an amount between SLE 1 and SLE 50,000.' }, 400)
      }
      if (!['orange_money', 'afrimoney'].includes(provider)) {
        return json({ error: 'Choose Orange Money or Africell Money.' }, 400)
      }
      if (key.length < 8) return json({ error: 'idempotency_key is required' }, 400)
      let phone: string | null = null
      if (body?.phone_number) {
        phone = toE164SierraLeone(body.phone_number)
        if (!phone) return json({ error: 'Enter a valid Sierra Leone mobile number.' }, 400)
      }

      const { data, error } = await supabase.rpc('create_wallet_topup', {
        p_user_id: user.id,
        p_amount: Math.round(amount * 100) / 100,
        p_provider: provider,
        p_phone: phone,
        p_idempotency_key: key,
      })
      if (error) return json({ error: error.message }, 400)
      const t = data as Topup
      if (t.status !== 'processing' || t.provider_reference) {
        return json(present(t, { idempotent_replay: Boolean((data as any).idempotent_replay) }))
      }
      return await initiate(t)
    }

    // ------------------------------------------------------------------
    // status
    // ------------------------------------------------------------------
    if (action === 'status') {
      const t = await load(String(body?.topup_id || ''))
      if (!t) return json({ error: 'Top-up not found' }, 404)
      if (t.status !== 'processing') return json(present(t))
      if (!t.provider_reference) return await initiate(t)  // same key + same body: Monime returns the original code

      const outcome = await monimeRequest('GET', `/v1/payment-codes/${encodeURIComponent(t.provider_reference)}`)
      if (outcome.kind !== 'ok') {
        return json(present(t, { message: 'Waiting for your approval on the phone.' }))
      }
      const r = outcome.result
      const state = String(r.status || '').toLowerCase()
      if (state === 'completed') {
        const currency = r.amount?.currency || 'SLE'
        if (currency !== 'SLE') return json({ error: `Unexpected currency ${currency}` }, 502)
        const paid = r.amount?.value != null ? Number(r.amount.value) / 100 : Number(t.amount)
        const { data: res, error } = await supabase.rpc('settle_wallet_topup', {
          p_topup_id: t.id, p_status: 'succeeded', p_amount: paid, p_provider_reference: t.provider_reference,
          p_failure_reason: null, p_metadata: { source: 'status_check' },
        })
        if (error) {
          console.error('settle_wallet_topup failed', t.id, error.message)
          return json({ error: 'Could not record the top-up. Support has been alerted.' }, 500)
        }
        const fresh = (await load(t.id)) ?? t
        return json(present(fresh, { balance: (res as any)?.balance ?? null, message: 'Top-up successful.' }))
      }
      if (state === 'expired' || state === 'cancelled' || state === 'failed') {
        await supabase.rpc('settle_wallet_topup', {
          p_topup_id: t.id, p_status: state === 'expired' ? 'expired' : 'failed', p_amount: null,
          p_provider_reference: t.provider_reference,
          p_failure_reason: state === 'expired' ? 'The payment request expired before it was approved.' : 'The payment was cancelled.',
          p_metadata: { source: 'status_check', monime_status: state },
        })
        return json(present((await load(t.id)) ?? t))
      }
      return json(present(t, { message: 'Waiting for your approval on the phone.' }))
    }

    return json({ error: 'Unknown action' }, 400)
  } catch (err) {
    if (err instanceof Response) return err
    console.error('wallet-topup error', err)
    return json({ error: 'Internal server error' }, 500)
  }
})

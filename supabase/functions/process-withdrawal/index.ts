import { serve } from 'https://deno.land/std@0.168.0/http/server.ts'
import { createAdminClient } from '../_shared/supabase_client.ts'
import { getAuthenticatedUser } from '../_shared/auth.ts'
import { json, monimeRequest, providerId, safeFailureMessage, toPayoutMsisdn } from '../_shared/monime_client.ts'

/**
 * Admin sends a customer's wallet withdrawal to their mobile money through a
 * Monime payout. The wallet was already debited when the customer asked;
 * finish_wallet_withdrawal returns the money if the payout definitely fails.
 *
 * POST { action: "approve", withdrawal_id, notes? }
 * POST { action: "check_status", withdrawal_id }
 * (Rejecting is the admin_reject_wallet_withdrawal RPC.)
 */
serve(async (req) => {
  if (req.method === 'OPTIONS') return json({ ok: true })
  if (req.method !== 'POST') return json({ error: 'Method not allowed' }, 405)

  const supabase = createAdminClient()
  try {
    const user = await getAuthenticatedUser(req, supabase)
    const { data: me } = await supabase.from('profiles').select('role').eq('id', user.id).single()
    if (me?.role !== 'admin') return json({ error: 'Administrator access required' }, 403)

    const body = await req.json().catch(() => ({}))
    let action = String(body?.action || 'approve')
    const { data: w } = await supabase.from('wallet_withdrawals').select('*').eq('id', String(body?.withdrawal_id || '')).maybeSingle()
    if (!w) return json({ error: 'Withdrawal not found' }, 404)

    const finish = (status: string, payoutId: string | null, reason: string | null) =>
      supabase.rpc('finish_wallet_withdrawal', {
        p_withdrawal_id: w.id, p_status: status, p_provider_payout_id: payoutId, p_reason: reason, p_admin: user.id,
      })

    // Sent, but Monime never answered (timeout/5xx), so there is no payout id
    // to look up. Re-send with the same idempotency key: Monime returns the
    // original payout if it was created, so this can't pay twice.
    if (action === 'check_status' && w.status === 'processing' && !w.provider_payout_id) action = 'approve'

    if (action === 'check_status') {
      if (w.status !== 'processing' || !w.provider_payout_id) return json({ status: w.status })
      const outcome = await monimeRequest('GET', `/v1/payouts/${encodeURIComponent(w.provider_payout_id)}`)
      if (outcome.kind !== 'ok') return json({ status: 'processing', message: 'Still waiting for Monime.' })
      const state = String(outcome.result.status || '').toLowerCase()
      if (state === 'completed') {
        await finish('completed', w.provider_payout_id, null)
        return json({ status: 'completed' })
      }
      if (state === 'failed') {
        const reason = String(outcome.result.failureDetail?.message || outcome.result.failureDetail?.code || 'Payout failed at the provider')
        await finish('failed', w.provider_payout_id, reason)
        return json({ status: 'failed', message: 'Payout failed; the money was returned to the customer\'s wallet.' })
      }
      return json({ status: 'processing', message: `Monime status: ${state || 'processing'}` })
    }

    if (action !== 'approve') return json({ error: 'Unknown action' }, 400)
    if (w.status === 'completed') return json({ status: 'completed', message: 'Already sent.' })
    if (w.status === 'processing' && w.provider_payout_id) return json({ status: 'processing', message: 'Already sent to Monime.' })
    if (!['pending', 'processing'].includes(w.status)) return json({ error: `Cannot send a ${w.status} withdrawal` }, 400)

    const msisdn = toPayoutMsisdn(w.phone_number)
    const pid = providerId(w.provider)
    if (!msisdn || !pid) {
      await finish('failed', null, 'Invalid mobile money number')
      return json({ status: 'failed', message: 'Invalid number; the money was returned to the customer.' })
    }

    if (w.status === 'pending') {
      const { error } = await finish('processing', null, null)
      if (error) return json({ error: error.message }, 400)
      await supabase.from('admin_audit_log').insert({
        admin_id: user.id, action: 'approve_withdrawal', target_type: 'wallet_withdrawal', target_id: w.id,
        details: { amount: w.amount, phone: w.phone_number, notes: body?.notes ?? null },
      })
    }

    // Deterministic body + key: re-sending after a timeout cannot pay twice.
    const outcome = await monimeRequest('POST', '/v1/payouts', {
      amount: { currency: 'SLE', value: Math.round(Number(w.amount) * 100) },
      destination: { type: 'momo', providerId: pid, phoneNumber: msisdn },
      metadata: { kind: 'wallet_withdrawal', withdrawal_id: w.id, reference: w.reference, source: 'salonemarket_admin' },
    }, `withdrawal-${w.id}`)

    if (outcome.kind === 'ok') {
      const payoutId = String(outcome.result.id)
      await supabase.from('wallet_withdrawals').update({ provider_payout_id: payoutId, updated_at: new Date().toISOString() }).eq('id', w.id)
      if (String(outcome.result.status || '').toLowerCase() === 'completed') {
        await finish('completed', payoutId, null)
        return json({ status: 'completed', provider_payout_id: payoutId })
      }
      return json({ status: 'processing', provider_payout_id: payoutId, message: 'Sent to Monime; waiting for confirmation.' })
    }
    if (outcome.kind === 'rejected') {
      const reason = safeFailureMessage(outcome.data, outcome.status)
      console.error('Monime rejected withdrawal', w.id, outcome.status, JSON.stringify(outcome.data))
      await finish('failed', null, reason)
      return json({ status: 'failed', message: `${reason} The money was returned to the customer's wallet.` })
    }
    if (outcome.kind === 'not_configured') return json({ error: 'Monime is not configured on the server.' }, 503)
    return json({ status: 'processing', message: 'Monime did not answer in time. Use Check status; nothing will be sent twice.' }, 202)
  } catch (err) {
    if (err instanceof Response) return err
    console.error('process-withdrawal error', err)
    return json({ error: 'Internal server error' }, 500)
  }
})

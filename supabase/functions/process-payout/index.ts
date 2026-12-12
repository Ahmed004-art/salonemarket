import { serve } from 'https://deno.land/std@0.168.0/http/server.ts'
import { corsHeaders } from '../_shared/cors.ts'
import { createAdminClient } from '../_shared/supabase_client.ts'
import { getAuthenticatedUser } from '../_shared/auth.ts'

const MONIME_API_VERSION = 'caph.2025-08-23'

function formatPhoneForMonime(phone: string): string | null {
  const clean = phone.replace(/[^0-9+]/g, '').trim()
  if (!clean) return null
  if (clean.startsWith('+232') && clean.length === 12) return clean.substring(1) // 232XXXXXXXX
  if (clean.startsWith('232') && clean.length === 11) return clean
  if (clean.startsWith('0') && clean.length === 9) return `232${clean.substring(1)}`
  if (clean.length === 8) return `232${clean}`
  return null
}

function mapMonimeProviderId(provider: string): string | null {
  switch (provider.toLowerCase()) {
    case 'orange_money':
      return 'm17'
    case 'afrimoney':
      return 'm18'
    default:
      return null
  }
}

function mapPayoutFailureReason(data: Record<string, any>, status: number): string {
  const rawMsg = String(
    data?.error?.message || data?.messages?.[0] || data?.message || ''
  ).toLowerCase()
  if (rawMsg.includes('insufficient') || rawMsg.includes('balance')) {
    return 'Platform disbursement wallet has insufficient balance. Please fund Monime Space and retry.'
  }
  if (rawMsg.includes('phone') || rawMsg.includes('msisdn') || rawMsg.includes('recipient')) {
    return 'Invalid recipient mobile money number. Please verify the vendor payout destination.'
  }
  if (status >= 500) {
    return 'Monime payout gateway is temporarily unavailable.'
  }
  return 'Monime payout request was rejected by the provider.'
}

serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders })

  try {
    const supabase = createAdminClient()
    const user = await getAuthenticatedUser(req, supabase)

    // 1. Verify administrator role
    const { data: callerProfile, error: profErr } = await supabase
      .from('profiles')
      .select('id, role')
      .eq('id', user.id)
      .single()

    if (profErr || callerProfile?.role !== 'admin') {
      return new Response(
        JSON.stringify({ success: false, message: 'Forbidden: administrator access required' }),
        { status: 403, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      )
    }

    const body = await req.json().catch(() => ({}))
    const payoutId = body?.payout_id as string | undefined
    let action = (body?.action as string | undefined) || 'initiate'
    const adminNotes = body?.admin_notes as string | undefined

    if (!payoutId) {
      return new Response(
        JSON.stringify({ success: false, message: 'payout_id is required' }),
        { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      )
    }

    // 2. Fetch payout record
    const { data: payout, error: payoutErr } = await supabase
      .from('vendor_payouts')
      .select('*')
      .eq('id', payoutId)
      .single()

    if (payoutErr || !payout) {
      return new Response(
        JSON.stringify({ success: false, message: 'Payout request not found' }),
        { status: 404, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      )
    }

    const token = Deno.env.get('MONIME_ACCESS_TOKEN') || ''
    const spaceId = Deno.env.get('MONIME_SPACE_ID') || ''
    const idempotencyKey = `payout-${payout.payout_reference}`

    // Sent, but Monime never answered (timeout/5xx), so there is no payout id
    // to look up. Re-send with the same idempotency key: Monime returns the
    // original payout if it was created, so this can't pay twice.
    if (action === 'check_status' && payout.status === 'processing' && !payout.provider_payout_id) {
      action = 'initiate'
    }

    // ================================================================
    // ACTION A: CHECK STATUS of an in-flight 'processing' Monime payout
    // ================================================================
    if (action === 'check_status') {
      if (payout.status === 'completed') {
        return new Response(
          JSON.stringify({
            success: true,
            status: 'completed',
            provider_payout_id: payout.provider_payout_id,
            message: 'Payout is already completed.',
          }),
          { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        )
      }

      if (payout.status !== 'processing') {
        return new Response(
          JSON.stringify({
            success: true,
            status: payout.status,
            message: `Payout is currently in ${payout.status} status.`,
          }),
          { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        )
      }

      if (!token || !spaceId) {
        return new Response(
          JSON.stringify({
            success: false,
            status: 'processing',
            message: 'Monime credentials are not configured on the server.',
          }),
          { status: 503, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        )
      }

      if (!payout.provider_payout_id) {
        return new Response(
          JSON.stringify({
            success: false,
            status: 'processing',
            message: 'Payout initiation is pending provider reference. Wait for webhook or retry initiation with the same idempotency key.',
          }),
          { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        )
      }

      const statusRes = await fetch(`https://api.monime.io/v1/payouts/${payout.provider_payout_id}`, {
        method: 'GET',
        headers: {
          'Authorization': `Bearer ${token}`,
          'Monime-Space-Id': spaceId,
          'Monime-Version': MONIME_API_VERSION,
        },
        signal: AbortSignal.timeout(20000),
      })

      const statusData = await statusRes.json().catch(() => ({}))
      if (!statusRes.ok || !statusData?.success) {
        return new Response(
          JSON.stringify({
            success: true,
            status: 'processing',
            message: 'Payout is still awaiting authoritative Monime confirmation.',
          }),
          { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        )
      }

      const result = statusData.result || {}
      const monimeStatus = String(result.status || '').toLowerCase()
      const amountSLE = result.amount?.value != null ? Number(result.amount.value) / 100.0 : Number(payout.amount)
      const currency = String(result.amount?.currency || payout.currency || 'SLE')

      if (monimeStatus === 'completed' || monimeStatus === 'succeeded') {
        const { data: finalizeRes, error: finalizeErr } = await supabase.rpc(
          'finalize_completed_payout',
          {
            p_payout_id: payout.id,
            p_provider_payout_id: result.id || payout.provider_payout_id,
            p_amount: amountSLE,
            p_currency: currency,
            p_metadata: { source: 'process-payout:check_status' },
          }
        )
        if (finalizeErr || !finalizeRes?.success) {
          return new Response(
            JSON.stringify({
              success: false,
              status: 'processing',
              message: finalizeErr?.message || finalizeRes?.error || 'Failed to finalize payout',
            }),
            { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
          )
        }
        return new Response(
          JSON.stringify({
            success: true,
            status: 'completed',
            provider_payout_id: result.id || payout.provider_payout_id,
            message: 'Payout confirmed by Monime and debited from vendor ledger.',
          }),
          { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        )
      }

      if (monimeStatus === 'failed' || monimeStatus === 'cancelled') {
        const reason = String(result.failureReason || 'Payout failed at Monime')
        // Use webhook_fail_payout RPC to atomically mark failed AND restore ledger balance
        await supabase.rpc('webhook_fail_payout', {
          p_payout_id: payout.id,
          p_provider_payout_id: payout.provider_payout_id || null,
          p_failure_reason: reason,
          p_metadata: { source: 'check_status_polling', monime_status: monimeStatus },
        })

        return new Response(
          JSON.stringify({
            success: true,
            status: 'failed',
            message: `Payout failed: ${reason}. Reserved funds restored to vendor balance.`,
          }),
          { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        )
      }

      return new Response(
        JSON.stringify({
          success: true,
          status: 'processing',
          message: `Monime payout status is "${monimeStatus || 'processing'}".`,
        }),
        { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      )
    }

    // ================================================================
    // ACTION B: INITIATE Monime Payout (never marks completed upfront!)
    // ================================================================
    if (payout.status === 'completed') {
      return new Response(
        JSON.stringify({
          success: true,
          already_completed: true,
          status: 'completed',
          provider_payout_id: payout.provider_payout_id,
          message: 'Payout was already completed.',
        }),
        { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      )
    }

    if (payout.status === 'processing' && payout.provider_payout_id) {
      return new Response(
        JSON.stringify({
          success: true,
          already_processing: true,
          status: 'processing',
          provider_payout_id: payout.provider_payout_id,
          message: 'Monime payout is already in flight and awaiting confirmation.',
        }),
        { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      )
    }

    if (!['pending', 'approved', 'processing'].includes(payout.status)) {
      return new Response(
        JSON.stringify({
          success: false,
          message: `Payout cannot be initiated from status "${payout.status}".`,
        }),
        { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      )
    }

    if (payout.destination_type !== 'mobile_money') {
      return new Response(
        JSON.stringify({
          success: false,
          message: 'Automated Monime payout currently supports Mobile Money (Orange Money / AfriMoney). Use Manual Transfer for bank accounts.',
        }),
        { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      )
    }

    const providerId = mapMonimeProviderId(payout.destination_provider)
    const phoneNumber = formatPhoneForMonime(payout.destination_account_number)
    if (!providerId || !phoneNumber) {
      return new Response(
        JSON.stringify({
          success: false,
          message: 'Invalid mobile money provider or Sierra Leone phone number on payout destination.',
        }),
        { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      )
    }

    if (!token || !spaceId) {
      return new Response(
        JSON.stringify({
          success: false,
          message: 'Monime API credentials are not configured on the server.',
        }),
        { status: 503, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      )
    }

    // Mark as 'processing' BEFORE calling Monime to prevent concurrent double-initiation
    await supabase
      .from('vendor_payouts')
      .update({
        status: 'processing',
        disbursement_method: 'monime_payout',
        authorized_by: user.id,
        authorized_at: payout.authorized_at || new Date().toISOString(),
        admin_notes: adminNotes ?? payout.admin_notes,
        updated_at: new Date().toISOString(),
      })
      .eq('id', payout.id)

    const amountCents = Math.round(Number(payout.amount) * 100)
    const monimePayload = {
      amount: {
        currency: 'SLE',
        value: amountCents,
      },
      destination: {
        type: 'momo',
        providerId,
        phoneNumber,
        transactionReference: payout.payout_reference,
      },
      metadata: {
        payout_id: payout.id,
        payout_reference: payout.payout_reference,
        vendor_id: payout.vendor_id,
        source: 'salonemarket_admin',
      },
    }

    try {
      const response = await fetch('https://api.monime.io/v1/payouts', {
        method: 'POST',
        headers: {
          'Authorization': `Bearer ${token}`,
          'Monime-Space-Id': spaceId,
          'Monime-Version': MONIME_API_VERSION,
          'Idempotency-Key': idempotencyKey,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify(monimePayload),
        signal: AbortSignal.timeout(25000),
      })

      const isAmbiguous = response.status === 408 || response.status === 429 || response.status >= 500
      const data = await response.json().catch(() => ({}))

      if (isAmbiguous) {
        return new Response(
          JSON.stringify({
            success: true,
            status: 'processing',
            ambiguous_outcome: true,
            message: 'Monime payout request timed out or gateway is busy. Payout remains in processing; use Check Status to reconcile safely without duplicating transfers.',
          }),
          { status: 202, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        )
      }

      if (!response.ok || !data?.success || !data?.result?.id) {
        const failureReason = mapPayoutFailureReason(data, response.status)
        // Use webhook_fail_payout RPC to atomically mark failed AND restore ledger balance.
        // This is a definitive Monime rejection (non-ambiguous non-5xx), so we can safely
        // mark failed and restore the vendor's reserved balance.
        await supabase.rpc('webhook_fail_payout', {
          p_payout_id: payout.id,
          p_provider_payout_id: null,
          p_failure_reason: failureReason,
          p_metadata: {
            source: 'initiation_rejection',
            http_status: response.status,
          },
        })

        return new Response(
          JSON.stringify({
            success: false,
            status: 'failed',
            message: failureReason,
          }),
          { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        )
      }

      const providerPayoutId = String(data.result.id)
      await supabase
        .from('vendor_payouts')
        .update({
          status: 'processing',
          provider_payout_id: providerPayoutId,
          provider_reference: providerPayoutId,
          updated_at: new Date().toISOString(),
        })
        .eq('id', payout.id)

      return new Response(
        JSON.stringify({
          success: true,
          status: 'processing',
          provider_payout_id: providerPayoutId,
          message: 'Monime payout initiated and awaiting provider confirmation.',
        }),
        { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      )
    } catch (_networkErr) {
      // Network error/timeout: NEVER mark failed and NEVER release funds until reconciled
      return new Response(
        JSON.stringify({
          success: true,
          status: 'processing',
          ambiguous_outcome: true,
          message: 'Network timeout communicating with Monime. Payout remains in processing; check status to reconcile safely.',
        }),
        { status: 202, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      )
    }
  } catch (err) {
    if (err instanceof Response) return err
    console.error('process-payout error:', err)
    return new Response(
      JSON.stringify({ success: false, message: 'Internal server error' }),
      { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
    )
  }
})

import { serve } from 'https://deno.land/std@0.168.0/http/server.ts'
import { corsHeaders } from '../_shared/cors.ts'
import { createAdminClient } from '../_shared/supabase_client.ts'

/**
 * Scheduled Worker: Automatic Unpaid Order Expiry
 *
 * Expires unpaid `pending_payment` orders (`pending` or `failed`) older than
 * the reservation window (default 15 minutes) by calling `expire_unpaid_order`.
 *
 * Safety Guarantees:
 * - Requires `service_role` Bearer token or `x-cron-secret` matching `CRON_SECRET`.
 * - Never expires `processing` or `paid` orders (and `expire_unpaid_order` also
 *   defers if any `payment_attempts` row is in `processing`).
 * - Idempotent; restores tracked stock exactly once inside a `FOR UPDATE` lock.
 * - Preserves all financial records (`transactions`, `payment_attempts`).
 */
serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders })
  if (req.method !== 'POST') {
    return new Response(JSON.stringify({ error: 'Method not allowed' }), {
      status: 405,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    })
  }

  const cronSecret = Deno.env.get('CRON_SECRET') || ''
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') || ''
  const authHeader = req.headers.get('authorization') || ''
  const providedSecret = req.headers.get('x-cron-secret') || ''

  const authorizedByCron = cronSecret.length > 0 && providedSecret === cronSecret
  const authorizedByServiceRole =
    serviceRoleKey.length > 0 && authHeader === `Bearer ${serviceRoleKey}`

  if (!authorizedByCron && !authorizedByServiceRole) {
    return new Response(JSON.stringify({ error: 'Unauthorized' }), {
      status: 401,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    })
  }

  try {
    const supabase = createAdminClient()
    const reservationMinutes = Math.max(
      1,
      Number(Deno.env.get('ORDER_RESERVATION_MINUTES') || '15')
    )
    const cutoffIso = new Date(
      Date.now() - reservationMinutes * 60 * 1000
    ).toISOString()

    const { data: candidates, error: queryErr } = await supabase
      .from('customer_orders')
      .select('id')
      .eq('status', 'pending_payment')
      .in('payment_status', ['pending', 'failed'])
      .lt('created_at', cutoffIso)
      .order('created_at', { ascending: true })
      .limit(100)

    if (queryErr) {
      return new Response(JSON.stringify({ error: queryErr.message }), {
        status: 500,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }

    let expired = 0
    let deferred = 0
    let alreadyCancelled = 0
    const errors: Array<{ order_id: string; error: string }> = []

    for (const row of candidates || []) {
      const { data: res, error: rpcErr } = await supabase.rpc('expire_unpaid_order', {
        p_customer_order_id: row.id,
        p_reason: `Payment reservation window expired (${reservationMinutes} minutes)`,
        p_force: false,
      })

      if (rpcErr) {
        errors.push({ order_id: row.id, error: rpcErr.message })
      } else if (res?.already_cancelled) {
        alreadyCancelled++
      } else if (res?.deferred) {
        deferred++
      } else if (res?.success) {
        expired++
      }
    }

    return new Response(
      JSON.stringify({
        success: true,
        reservation_minutes: reservationMinutes,
        checked: (candidates || []).length,
        expired,
        deferred,
        already_cancelled: alreadyCancelled,
        errors,
      }),
      { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
    )
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : 'Internal server error'
    return new Response(JSON.stringify({ error: message }), {
      status: 500,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    })
  }
})

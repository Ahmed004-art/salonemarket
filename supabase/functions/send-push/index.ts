import { serve } from 'https://deno.land/std@0.168.0/http/server.ts'
import { createAdminClient } from '../_shared/supabase_client.ts'
import { json } from '../_shared/monime_client.ts'

/**
 * Sends one public.notifications row to the user's phones through Firebase
 * Cloud Messaging (HTTP v1). Called by the database trigger
 * trg_push_notification via pg_net with the shared x-push-secret header.
 *
 * Secrets: FCM_SERVICE_ACCOUNT (service-account JSON), PUSH_WEBHOOK_SECRET.
 */

type ServiceAccount = { project_id: string; client_email: string; private_key: string }

let cachedToken: { value: string; expiresAt: number } | null = null

function b64url(data: ArrayBuffer | Uint8Array | string): string {
  const bytes = typeof data === 'string' ? new TextEncoder().encode(data) : new Uint8Array(data)
  let s = ''
  for (const b of bytes) s += String.fromCharCode(b)
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '')
}

async function googleAccessToken(sa: ServiceAccount): Promise<string> {
  if (cachedToken && cachedToken.expiresAt > Date.now() + 60_000) return cachedToken.value
  const now = Math.floor(Date.now() / 1000)
  const header = b64url(JSON.stringify({ alg: 'RS256', typ: 'JWT' }))
  const claims = b64url(JSON.stringify({
    iss: sa.client_email,
    scope: 'https://www.googleapis.com/auth/firebase.messaging',
    aud: 'https://oauth2.googleapis.com/token',
    iat: now,
    exp: now + 3600,
  }))
  const pem = sa.private_key.replace(/-----[^-]+-----/g, '').replace(/\s+/g, '')
  const der = Uint8Array.from(atob(pem), (c) => c.charCodeAt(0))
  const key = await crypto.subtle.importKey('pkcs8', der, { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['sign'])
  const sig = await crypto.subtle.sign('RSASSA-PKCS1-v1_5', key, new TextEncoder().encode(`${header}.${claims}`))
  const assertion = `${header}.${claims}.${b64url(sig)}`

  const res = await fetch('https://oauth2.googleapis.com/token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion }),
  })
  const data = await res.json()
  if (!res.ok || !data.access_token) throw new Error(`Google token error ${res.status}`)
  cachedToken = { value: data.access_token, expiresAt: Date.now() + Number(data.expires_in || 3600) * 1000 }
  return cachedToken.value
}

/** Time-constant string comparison for the shared secret. */
function sameSecret(a: string, b: string): boolean {
  if (a.length !== b.length) return false
  let diff = 0
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i)
  return diff === 0
}

serve(async (req) => {
  if (req.method !== 'POST') return json({ error: 'Method not allowed' }, 405)
  const expected = Deno.env.get('PUSH_WEBHOOK_SECRET') || ''
  if (!expected || !sameSecret(req.headers.get('x-push-secret') || '', expected)) {
    return json({ error: 'Unauthorized' }, 401)
  }

  let sa: ServiceAccount
  try {
    sa = JSON.parse(Deno.env.get('FCM_SERVICE_ACCOUNT') || '')
  } catch {
    return json({ error: 'FCM_SERVICE_ACCOUNT is not configured' }, 503)
  }

  const body = await req.json().catch(() => ({}))
  const supabase = createAdminClient()
  const { data: n } = await supabase.from('notifications')
    .select('id, user_id, type, title, body, data').eq('id', String(body?.notification_id || '')).maybeSingle()
  if (!n) return json({ error: 'Notification not found' }, 404)

  const { data: tokens } = await supabase.from('device_tokens').select('token').eq('user_id', n.user_id)
  if (!tokens || tokens.length === 0) return json({ sent: 0 })

  // FCM data values must be strings.
  const data: Record<string, string> = { notification_id: String(n.id), type: String(n.type) }
  for (const [k, v] of Object.entries((n.data || {}) as Record<string, unknown>)) {
    if (v !== null && v !== undefined) data[k] = typeof v === 'string' ? v : JSON.stringify(v)
  }
  const urgent = ['order_placed', 'delivery', 'order_shipped', 'refund'].includes(n.type)

  const accessToken = await googleAccessToken(sa)
  let sent = 0
  const stale: string[] = []
  for (const { token } of tokens) {
    const res = await fetch(`https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`, {
      method: 'POST',
      headers: { 'Authorization': `Bearer ${accessToken}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        message: {
          token,
          notification: { title: n.title, body: n.body ?? '' },
          data,
          android: {
            priority: 'high',
            notification: {
              channel_id: urgent ? 'orders' : 'general',
              sound: 'default',
              tag: data.vendor_order_id || data.customer_order_id || undefined,
            },
          },
        },
      }),
    })
    if (res.ok) {
      sent++
    } else {
      const err = await res.json().catch(() => ({}))
      const code = err?.error?.details?.find?.((d: any) => d.errorCode)?.errorCode || err?.error?.status
      // The app was uninstalled or the token rotated: forget it.
      if (res.status === 404 || code === 'UNREGISTERED' || code === 'INVALID_ARGUMENT') stale.push(token)
      else console.error('FCM send failed', res.status, code)
    }
  }
  if (stale.length) await supabase.from('device_tokens').delete().in('token', stale)
  return json({ sent, removed: stale.length })
})

import { serve } from 'https://deno.land/std@0.168.0/http/server.ts'
import { createAdminClient } from '../_shared/supabase_client.ts'
import { json } from '../_shared/monime_client.ts'

/**
 * Sends pushes through Firebase Cloud Messaging (HTTP v1), called by database
 * triggers via pg_net with the shared x-push-secret header:
 *   { notification_id } -> trg_push_notification (orders, wallet, account)
 *   { message_id }      -> trg_push_chat_message (chat messages people send)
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

type Push = { title: string; body: string; data: Record<string, string>; channel: 'orders' | 'general' | 'chats'; tag?: string }

/** Sends one push to every phone of the given users; forgets dead tokens. */
async function sendToUsers(supabase: any, sa: ServiceAccount, userIds: string[], push: Push) {
  if (userIds.length === 0) return { sent: 0, removed: 0 }
  const { data: tokens } = await supabase.from('device_tokens').select('token').in('user_id', userIds)
  if (!tokens || tokens.length === 0) return { sent: 0, removed: 0 }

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
          notification: { title: push.title, body: push.body },
          data: push.data,
          android: {
            priority: 'high',
            notification: { channel_id: push.channel, sound: 'default', tag: push.tag },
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
  return { sent, removed: stale.length }
}

/** A notifications row -> its user. */
async function pushNotification(supabase: any, sa: ServiceAccount, id: string) {
  const { data: n } = await supabase.from('notifications')
    .select('id, user_id, type, title, body, data').eq('id', id).maybeSingle()
  if (!n) return json({ error: 'Notification not found' }, 404)

  // FCM data values must be strings.
  const data: Record<string, string> = { notification_id: String(n.id), type: String(n.type) }
  for (const [k, v] of Object.entries((n.data || {}) as Record<string, unknown>)) {
    if (v !== null && v !== undefined) data[k] = typeof v === 'string' ? v : JSON.stringify(v)
  }
  const urgent = ['order_placed', 'delivery', 'order_shipped', 'refund'].includes(n.type)
  return json(await sendToUsers(supabase, sa, [n.user_id], {
    title: n.title, body: n.body ?? '', data, channel: urgent ? 'orders' : 'general',
    tag: data.vendor_order_id || data.customer_order_id || undefined,
  }))
}

/** A chat message someone sent -> the other people in the chat. */
async function pushChatMessage(supabase: any, sa: ServiceAccount, id: string) {
  const { data: m } = await supabase.from('messages')
    .select('id, conversation_id, sender_id, sender_role, kind, body, meta').eq('id', id).maybeSingle()
  if (!m || !m.sender_id) return json({ error: 'Message not found' }, 404)
  const { data: c } = await supabase.from('conversations')
    .select('id, kind, customer_id, vendor_id, help_opened_at').eq('id', m.conversation_id).maybeSingle()
  if (!c) return json({ error: 'Conversation not found' }, 404)

  const { data: shop } = c.vendor_id
    ? await supabase.from('vendors').select('shop_name, profile_id').eq('id', c.vendor_id).maybeSingle()
    : { data: null }
  const { data: customer } = await supabase.from('profiles').select('full_name').eq('id', c.customer_id).maybeSingle()
  const customerName = (customer?.full_name || '').trim() || 'Customer'

  const recipients = new Set<string>([c.customer_id])
  if (shop?.profile_id) recipients.add(shop.profile_id)
  // SaloneMarket hears about support chats and chats where help was asked.
  if (m.sender_role !== 'admin' && (c.kind === 'support' || c.help_opened_at)) {
    const { data: admins } = await supabase.from('profiles').select('id').eq('role', 'admin').eq('is_active', true)
    for (const a of admins || []) recipients.add(a.id)
  }
  recipients.delete(m.sender_id)

  const sender = m.sender_role === 'admin' ? 'SaloneMarket Support'
    : m.sender_role === 'shop' ? (shop?.shop_name || 'Shop')
    : c.kind === 'support' ? `${customerName} · Support` : customerName
  const preview = m.kind === 'image' ? '📷 Photo' + (m.body ? `: ${m.body}` : '')
    : m.kind === 'location' ? '📍 Location'
    : m.kind === 'product' ? `🛍 ${m.meta?.name || 'Product'}`
    : String(m.body || '')
  return json(await sendToUsers(supabase, sa, [...recipients], {
    title: sender,
    body: preview.length > 140 ? preview.slice(0, 137) + '…' : preview,
    data: { type: 'chat', conversation_id: String(c.id), message_id: String(m.id) },
    channel: 'chats',
    // A newer message from the same chat replaces the previous alert.
    tag: `chat-${c.id}`,
  }))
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
  try {
    if (body?.message_id) return await pushChatMessage(supabase, sa, String(body.message_id))
    return await pushNotification(supabase, sa, String(body?.notification_id || ''))
  } catch (err) {
    console.error('send-push error', err)
    return json({ error: 'Internal error' }, 500)
  }
})

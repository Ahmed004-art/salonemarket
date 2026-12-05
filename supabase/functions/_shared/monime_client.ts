// Minimal Monime API client shared by wallet top-ups and withdrawals.
// Every call returns a classified outcome; network errors and 5xx/408/429 are
// "ambiguous" and must never be treated as a definite failure.

export const MONIME_API_VERSION = 'caph.2025-08-23'

export type MonimeOutcome =
  | { kind: 'ok'; status: number; result: Record<string, any> }
  | { kind: 'rejected'; status: number; data: Record<string, any> }
  | { kind: 'ambiguous'; status?: number; retryAfterSeconds?: number }
  | { kind: 'not_configured' }

export function monimeConfigured(): boolean {
  return Boolean(Deno.env.get('MONIME_ACCESS_TOKEN') && Deno.env.get('MONIME_SPACE_ID'))
}

export async function monimeRequest(
  method: 'GET' | 'POST',
  path: string,
  body?: Record<string, unknown>,
  idempotencyKey?: string,
): Promise<MonimeOutcome> {
  const token = Deno.env.get('MONIME_ACCESS_TOKEN') || ''
  const spaceId = Deno.env.get('MONIME_SPACE_ID') || ''
  if (!token || !spaceId) return { kind: 'not_configured' }

  const headers: Record<string, string> = {
    'Authorization': `Bearer ${token}`,
    'Monime-Space-Id': spaceId,
    'Monime-Version': MONIME_API_VERSION,
  }
  if (body) headers['Content-Type'] = 'application/json'
  if (idempotencyKey) headers['Idempotency-Key'] = idempotencyKey

  let response: Response
  try {
    response = await fetch(`https://api.monime.io${path}`, {
      method,
      headers,
      body: body ? JSON.stringify(body) : undefined,
      signal: AbortSignal.timeout(25000),
    })
  } catch (_err) {
    return { kind: 'ambiguous' }
  }

  const retryAfter = Number(response.headers.get('retry-after')) || undefined
  const data = (await response.json().catch(() => null)) as Record<string, any> | null
  if (response.status === 408 || response.status === 429 || response.status >= 500 || data === null) {
    return { kind: 'ambiguous', status: response.status, retryAfterSeconds: retryAfter }
  }
  // 409: the idempotency key was used with a different body. Not a definite
  // failure of the original request, so it is handled as ambiguous.
  if (response.status === 409) return { kind: 'ambiguous', status: 409 }
  if (!response.ok || data.success === false || !data.result) {
    return { kind: 'rejected', status: response.status, data }
  }
  return { kind: 'ok', status: response.status, result: data.result }
}

/** +232XXXXXXXX, as accepted by payment codes (authorizedPhoneNumber). */
export function toE164SierraLeone(phone?: string | null): string | null {
  const clean = String(phone ?? '').replace(/[^0-9+]/g, '')
  if (!clean) return null
  let digits = clean.replace(/^\+/, '')
  if (digits.startsWith('232')) digits = digits.substring(3)
  if (digits.startsWith('0')) digits = digits.substring(1)
  return /^[0-9]{8}$/.test(digits) ? `+232${digits}` : null
}

/** 232XXXXXXXX, the format the existing vendor payout function sends. */
export function toPayoutMsisdn(phone?: string | null): string | null {
  const e164 = toE164SierraLeone(phone)
  return e164 ? e164.substring(1) : null
}

export function providerId(provider: string): string | null {
  if (provider === 'orange_money') return 'm17'
  if (provider === 'afrimoney') return 'm18'
  return null
}

/** Customer-safe text for a definite Monime rejection. Never shows raw provider output. */
export function safeFailureMessage(data: Record<string, any>, status: number): string {
  const msg = String(data?.error?.message || data?.messages?.[0] || data?.message || '').toLowerCase()
  if (msg.includes('insufficient') || msg.includes('balance')) {
    return 'There is not enough money in the mobile money account.'
  }
  if (msg.includes('phone') || msg.includes('msisdn') || msg.includes('number')) {
    return 'That mobile money number was not accepted. Check it and try again.'
  }
  if (status === 401 || status === 403) {
    return 'Mobile money is temporarily unavailable. Please try again later.'
  }
  return 'The mobile money request was not accepted. Please try again.'
}

export function json(body: unknown, status = 200, extraHeaders: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      'Access-Control-Allow-Origin': '*',
      'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
      'Content-Type': 'application/json',
      ...extraHeaders,
    },
  })
}

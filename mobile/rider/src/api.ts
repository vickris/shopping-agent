export type Rider = {id: string; name: string; available: boolean; delivery_tracking_enabled?: boolean};
export type Offer = {id: string; order_id: string; expires_at: string; pickup: {store: string; name: string; latitude: number; longitude: number}};
export type JobItem = {name: string; packs: number; expected_price: string; line_total: string; fulfillment?: string; proposal?: {id: string; kind: 'omit' | 'replace'; name?: string; price?: string}};
export type Job = {id: string; store: string; status: string; pickup_branch_name?: string | null; customer_name?: string; phone?: string; address?: string; instructions?: string; items?: JobItem[]; estimated_total?: string; actual_total?: string | null; subtotal?: string; collected_subtotal?: string; items_complete?: boolean; counter_approved?: boolean; inserted_at?: string};
export type AccountProfile = {name: string | null; phone: string | null; rider_status: 'not_applied' | 'pending' | 'approved' | 'rejected'};
export type Session = {server: string; token: string; kind?: 'account' | 'rider'};

export class APIError extends Error {
  status: number;
  constructor(status: number, reason?: string) {
    super(status === 401 ? 'Sign in again. Your code or app session has expired.' : status === 404 ? 'This server needs the rider workspace update. Ask the app owner to deploy the latest backend.' : status === 409 ? 'This offer or action is no longer available. Refresh and try again.' : 'Could not reach the server. Check your connection and try again.');
    const messages: Record<string, string> = {
      invalid_code: 'That code is invalid or expired. Request another code and try again.',
      invalid_phone: 'Enter a valid phone number, for example 0712 345 678.',
      sms_unavailable: 'SMS sign-in is unavailable right now. Try again later or connect with an existing app code.',
      rate_limited: 'Too many code requests. Please try again later.',
      items_incomplete: 'Collect each item or wait for approval to remove it before going to the counter.',
      approval_pending: 'Wait for the customer to approve this item change.',
      counter_approval_pending: 'Wait for the customer to approve the counter total before starting delivery.',
      invalid_replacement: 'Enter an item name and a valid price per pack.',
      invalid_price: 'Enter a valid price per pack.',
    };
    if (reason && messages[reason]) this.message = messages[reason];
    this.status = status;
  }
}

export function serverURL(value: string) {
  const url = new URL(value.trim());
  const local = /^(localhost|127\.0\.0\.1|10\.\d+\.\d+\.\d+|192\.168\.\d+\.\d+|172\.(1[6-9]|2\d|3[01])\.\d+\.\d+)$/.test(url.hostname);
  if (url.username || url.password || url.search || url.hash || url.pathname !== '/' || !(url.protocol === 'https:' || (url.protocol === 'http:' && local))) throw new Error('Use an HTTPS server address, or a local network address for testing.');
  return url.origin;
}

export async function request<T>(session: Session, path: string, method = 'GET', body?: unknown): Promise<T> {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 10000);
  try {
    const response = await fetch(`${session.server}/api/rider${path}`, {
      method, signal: controller.signal, redirect: 'error',
      headers: {'Content-Type': 'application/json', ...(session.token ? {Authorization: `Bearer ${session.token}`} : {})},
      ...(body === undefined ? {} : {body: JSON.stringify(body)}),
    });
    if (!response.ok) {
      const error = await response.json().catch(() => ({}));
      throw new APIError(response.status, typeof error.error === 'string' ? error.error : undefined);
    }
    return await response.json();
  } finally { clearTimeout(timer); }
}

export function liveOffers(offers: Offer[], now = Date.now()) {
  return offers.filter(offer => Number.isFinite(Date.parse(offer.expires_at)) && Date.parse(offer.expires_at) > now);
}

export function unannouncedOffers(offers: Offer[], seen: Set<string>, now = Date.now()) {
  const fresh = liveOffers(offers, now).filter(offer => !seen.has(offer.id));
  fresh.forEach(offer => seen.add(offer.id));
  return fresh;
}

export type MatchingStatus = {reason: string; nearest_pickup_km: number | null};
export function matchingMessage(status?: MatchingStatus) {
  switch (status?.reason) {
    case 'active_job': return 'Finish your current shopping job before receiving another offer.';
    case 'location_required': return 'A fresh location is needed. Check location permission and keep the app open.';
    case 'no_waiting_orders': return 'No orders are currently waiting for a rider.';
    case 'pickup_required': return 'Waiting orders need a confirmed supermarket pickup location before offers can be sent.';
    case 'outside_radius': return `The nearest waiting pickup is ${status.nearest_pickup_km ?? 'more than 5'} km away. Move within 5 km of the supermarket. Simulator tests need a simulated location near that store.`;
    default: return 'Waiting for a nearby order. The closest eligible rider receives the first offer. Missed offers can return after a two-minute cooldown.';
  }
}

// Acknowledgement is delivery evidence, independent of sound/haptic playback.
// Retry failed receipts without playing the alert twice.
export async function acknowledgeOffers(session: Session, offers: Offer[], receipts: Set<string>) {
  await Promise.all(offers.filter(offer => !receipts.has(offer.id)).map(async offer => {
    receipts.add(offer.id);
    try {await request(session, `/offers/${encodeURIComponent(offer.id)}/seen`, 'POST', {});}
    catch {receipts.delete(offer.id);}
  }));
}

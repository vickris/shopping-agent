import {APIError, request} from './api.ts';
import type {Session} from './api.ts';
export type DeliverySession = Session & {orderId: string; trackingId: string};
export type DeliveryFix = {timestamp: number; coords: {latitude: number; longitude: number; accuracy: number | null}};

export function latestDeliveryFix(locations: DeliveryFix[], now = Date.now()) {
  return locations.filter(fix => Number.isFinite(fix.timestamp) && now - fix.timestamp <= 90000 && now - fix.timestamp >= -30000 &&
    Number.isFinite(fix.coords.latitude) && Math.abs(fix.coords.latitude) <= 90 &&
    Number.isFinite(fix.coords.longitude) && Math.abs(fix.coords.longitude) <= 180 &&
    fix.coords.accuracy != null && fix.coords.accuracy >= 0 && fix.coords.accuracy <= 200)
    .sort((a,b) => b.timestamp - a.timestamp)[0];
}

export async function sendDeliveryFix(config: DeliverySession, locations: DeliveryFix[], stillAllowed: () => Promise<boolean>) {
  const fix = latestDeliveryFix(locations);
  if (!fix) return 'ignored';
  if (!await stillAllowed()) return 'stop';
  try {
    await request(config, '/delivery-location', 'POST', {order_id: config.orderId, latitude: fix.coords.latitude,
      longitude: fix.coords.longitude, accuracy: fix.coords.accuracy, timestamp: fix.timestamp});
    return 'sent';
  } catch (error) {
    if (error instanceof APIError && [401,409].includes(error.status)) return 'stop';
    return 'retry';
  }
}

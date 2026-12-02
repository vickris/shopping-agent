import test from 'node:test';
import assert from 'node:assert/strict';
import {latestDeliveryFix, sendDeliveryFix} from './deliveryLocation.ts';

const fix = (timestamp = Date.now()) => ({timestamp, coords: {latitude: -1.36, longitude: 36.91, accuracy: 10}});
const config = {server: 'https://example.test', token: 'test-session', orderId: 'order-1', trackingId: 'tracking-1'};

test('background batches use only the newest accurate, recent fix', () => {
  const now = Date.now();
  const newest = fix(now);
  assert.equal(latestDeliveryFix([fix(now - 120000), {...fix(now), coords: {...fix(now).coords, accuracy: 500}}, fix(now - 2000), newest], now), newest);
  assert.equal(latestDeliveryFix([fix(now - 120000), fix(now + 40000)], now), undefined);
});

test('background updates send only a scoped active-delivery fix with acquisition time', async () => {
  const original = globalThis.fetch;
  const location = fix();
  try {
    globalThis.fetch = async (url, options) => {
      assert.equal(url, 'https://example.test/api/rider/delivery-location');
      assert.deepEqual(JSON.parse(options?.body as string), {order_id: 'order-1', latitude: -1.36, longitude: 36.91, accuracy: 10, timestamp: location.timestamp});
      return new Response('{}', {status: 200});
    };
    assert.equal(await sendDeliveryFix(config, [location], async () => true), 'sent');
  } finally {globalThis.fetch = original;}
});

test('opt-out blocks upload; closed delivery stops; network failures retry without inventing fixes', async () => {
  const original = globalThis.fetch;
  let calls = 0;
  try {
    globalThis.fetch = async () => {calls++; return new Response('{}', {status: 409});};
    assert.equal(await sendDeliveryFix(config, [fix()], async () => false), 'stop');
    assert.equal(calls, 0);
    assert.equal(await sendDeliveryFix(config, [fix()], async () => true), 'stop');
    globalThis.fetch = async () => {throw new Error('Network unavailable');};
    assert.equal(await sendDeliveryFix(config, [fix()], async () => true), 'retry');
    assert.equal(await sendDeliveryFix(config, [fix(Date.now() - 120000)], async () => true), 'ignored');
  } finally {globalThis.fetch = original;}
});

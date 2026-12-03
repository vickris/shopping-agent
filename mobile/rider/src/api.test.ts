import test from 'node:test';
import assert from 'node:assert/strict';
import {liveOffers, unannouncedOffers, serverURL, request, APIError, acknowledgeOffers, matchingMessage} from './api.ts';
import type {Offer} from './api.ts';

test('offers ping once, expire locally, and invalid dates never become offers', () => {
  const make = (id: string, expires_at: string) => ({id, expires_at} as Offer);
  const now = Date.parse('2026-11-30T10:00:00Z');
  const offers = [make('live', '2026-11-30T10:00:30Z'), make('old', '2026-11-30T09:00:00Z'), make('bad', 'invalid')];
  const seen = new Set<string>();
  assert.deepEqual(unannouncedOffers(offers, seen, now).map(o => o.id), ['live']);
  assert.deepEqual(unannouncedOffers(offers, seen, now), []);
  assert.deepEqual(liveOffers(offers, now + 30000), []);
});

test('server addresses reject embedded credentials and insecure public servers', () => {
  assert.equal(serverURL('https://deal-agent-beta.onrender.com/'), 'https://deal-agent-beta.onrender.com');
  assert.equal(serverURL('http://192.168.1.5:4000'), 'http://192.168.1.5:4000');
  for (const address of ['http://public.example', 'https://user:pass@example.com', 'https://example.com/path', 'https://example.com?token=secret']) assert.throws(() => serverURL(address));
});

test('API credentials stay in headers and authorization failure is explicit', async () => {
  const original = globalThis.fetch;
  try {
    globalThis.fetch = async (url, options) => {
      assert.equal(url, 'https://example.test/api/rider/offers');
      assert.equal((options?.headers as Record<string,string>).Authorization, 'Bearer private-session');
      assert.equal(options?.redirect, 'error');
      return new Response('{}', {status: 401});
    };
    await assert.rejects(request({server: 'https://example.test', token: 'private-session'}, '/offers'), (error: unknown) => error instanceof APIError && error.status === 401);
  } finally { globalThis.fetch = original; }
});

test('waiting reasons explain missing store points and simulator distance', () => {
  assert.match(matchingMessage({reason: 'pickup_required', nearest_pickup_km: null}), /pickup location/);
  assert.match(matchingMessage({reason: 'outside_radius', nearest_pickup_km: 14800}), /14800 km/);
  assert.match(matchingMessage({reason: 'location_required', nearest_pickup_km: null}), /fresh location/);
  assert.match(matchingMessage(), /Waiting for a nearby order/);
});

test('offer receipts retry failures and acknowledge each offer once', async () => {
  const original = globalThis.fetch;
  const receipts = new Set<string>();
  const offers = [{id: 'offer-1'} as Offer];
  let calls = 0;
  try {
    globalThis.fetch = async (url, options) => {
      assert.equal(url, 'https://example.test/api/rider/offers/offer-1/seen');
      assert.equal(options?.method, 'POST');
      calls++;
      return new Response('{}', {status: calls === 1 ? 503 : 200});
    };
    const session = {server: 'https://example.test', token: 'session'};
    await acknowledgeOffers(session, offers, receipts);
    assert.equal(receipts.has('offer-1'), false);
    await acknowledgeOffers(session, offers, receipts);
    assert.equal(receipts.has('offer-1'), true);
    await acknowledgeOffers(session, offers, receipts);
    assert.equal(calls, 2);
  } finally {globalThis.fetch = original;}
});

test('job actions surface server approval requirements without exposing session data', async () => {
  const original = globalThis.fetch;
  try {
    globalThis.fetch = async (url, options) => {
      assert.equal(url, 'https://example.test/api/rider/jobs/job-1/advance');
      assert.equal(options?.method, 'POST');
      assert.deepEqual(JSON.parse(options?.body as string), {status: 'out_for_delivery', confirmed: true});
      return new Response(JSON.stringify({error: 'counter_approval_pending'}), {status: 409});
    };
    await assert.rejects(request({server: 'https://example.test', token: 'private-session'}, '/jobs/job-1/advance', 'POST', {status: 'out_for_delivery', confirmed: true}), (error: unknown) => error instanceof APIError && /customer to approve/.test(error.message) && !error.message.includes('private-session'));
  } finally {globalThis.fetch = original;}
});

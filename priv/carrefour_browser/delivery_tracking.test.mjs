import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
const source = await readFile(new URL('../../assets/js/delivery_tracking.js', import.meta.url), 'utf8');
const {DeliveryCountdown, DeliveryDestination, RiderDeliveryTracking} = await import('data:text/javascript,' + encodeURIComponent(source));

function element() {
  const listeners = {};
  return {textContent: '', disabled: false, listeners,
    addEventListener: (name, fn) => {listeners[name] = fn},
    removeEventListener: name => {delete listeners[name]},
  };
}

test('countdown accounts for browser clock differences and pauses for stale GPS', () => {
  const original = Date.now;
  let clock = 1000000;
  Date.now = () => clock;
  const ctx = {el: {dataset: {now: '0', arrival: '90000', stale: '120000'}}, tick() {DeliveryCountdown.tick.call(this)}};
  try {
    DeliveryCountdown.updated.call(ctx);
    assert.equal(ctx.el.textContent, '1m 30s');
    clock += 1000; ctx.tick();
    assert.equal(ctx.el.textContent, '1m 29s');
    clock += 90000; ctx.tick();
    assert.match(ctx.el.textContent, /awaiting delivery confirmation/);
    clock += 30000; ctx.tick();
    assert.match(ctx.el.textContent, /paused/);
  } finally {Date.now = original;}
});

test('destination GPS is requested only on explicit click and rejects approximate fixes', () => {
  const previous = Object.getOwnPropertyDescriptor(globalThis, 'navigator');
  let success, requested = 0;
  Object.defineProperty(globalThis, 'navigator', {configurable: true, value: {geolocation: {getCurrentPosition: done => {requested++; success = done}}}});
  const button = element(), status = element(), events = [];
  const ctx = {el: {querySelector: selector => selector === '[data-destination-location]' ? button : status}, pushEvent: (...args) => events.push(args)};
  try {
    DeliveryDestination.mounted.call(ctx);
    assert.equal(requested, 0);
    button.listeners.click();
    success({coords: {latitude: -1.3, longitude: 36.8, accuracy: 300}});
    assert.equal(events.length, 0);
    button.listeners.click();
    success({coords: {latitude: -1.3, longitude: 36.8, accuracy: 10}});
    assert.equal(events[0][0], 'delivery-destination');
    assert.equal(events[0][1].latitude, -1.3);
    DeliveryDestination.destroyed.call(ctx);
    success({coords: {latitude: 0, longitude: 0, accuracy: 10}});
    assert.equal(events.length, 1);
  } finally {if (previous) Object.defineProperty(globalThis, 'navigator', previous); else delete globalThis.navigator;}
});

test('web rider location sharing stops when page hides or hook is destroyed', () => {
  const previous = Object.getOwnPropertyDescriptor(globalThis, 'navigator');
  const oldDocument = globalThis.document;
  let success, cleared = 0;
  Object.defineProperty(globalThis, 'navigator', {configurable: true, value: {geolocation: {watchPosition: done => {success = done; return 7}, clearWatch: id => {assert.equal(id, 7); cleared++}}}});
  globalThis.document = {hidden: false, addEventListener() {}, removeEventListener() {}};
  const button = element(), status = element(), events = [];
  const ctx = {el: {querySelector: selector => selector === 'button' ? button : status}, pushEvent: (...args) => events.push(args), stop() {RiderDeliveryTracking.stop.call(this)}};
  try {
    RiderDeliveryTracking.mounted.call(ctx);
    button.listeners.click();
    success({coords: {latitude: -1.3, longitude: 36.8, accuracy: 10}});
    assert.equal(events[0][0], 'rider-delivery-location');
    document.hidden = true; ctx.visibility();
    assert.equal(cleared, 1);
    success({coords: {latitude: -1.3, longitude: 36.8, accuracy: 10}});
    assert.equal(events.filter(event => event[0] === 'rider-delivery-location').length, 1);
    assert.equal(events.at(-1)[0], 'rider-delivery-stop');
    RiderDeliveryTracking.destroyed.call(ctx);
  } finally {globalThis.document = oldDocument; if (previous) Object.defineProperty(globalThis, 'navigator', previous); else delete globalThis.navigator;}
});

import test from 'node:test'
import assert from 'node:assert/strict'
import {readFile} from 'node:fs/promises'

const source = (await readFile(new URL('../../assets/js/location_picker.js', import.meta.url), 'utf8')).replace('import L from "leaflet"', 'const L = {}')
const {LocationPicker, validPoint} = await import(`data:text/javascript;base64,${Buffer.from(source).toString('base64')}`)
const chosen = {latitude: -1.36, longitude: 36.92, accuracy: 0}

function setup(dataset = {}) {
  const nodes = new Map(), events = new Map(), sent = [], dispatched = []
  let closed = 0
  const makeNode = () => ({attributes: new Map(), setAttribute(k,v) {this.attributes.set(k,v)}, removeAttribute(k) {this.attributes.delete(k)}, contains() {return false}, click() {this.listeners.get('click')?.()}, listeners: new Map(), children: [], value: '', textContent: '', disabled: false,
    addEventListener(name, fn) { this.listeners.set(name, fn) },
    removeEventListener(name) { this.listeners.delete(name) },
    replaceChildren() { this.children = [] }, appendChild(child) { this.children.push(child) }, focus() {},
  })
  const node = selector => { if (!nodes.has(selector)) nodes.set(selector, makeNode()); return nodes.get(selector) }
  globalThis.document = {createElement: makeNode, querySelector: () => ({click: () => closed++})}
  globalThis.window = {dispatchEvent: event => dispatched.push(event.type)}
  const hook = {...LocationPicker, el: {dataset: {autocomplete: "false", ...dataset}, querySelector: node, addEventListener() {}, removeEventListener() {}},
    handleEvent: (name, fn) => events.set(name, fn),
    pushEvent: (name, payload, callback) => sent.push({name, payload, callback})}
  hook.mounted()
  return {hook, node, sent, events, dispatched, closed: () => closed}
}

test('draft selections are local until confirmation, and the confirmed snapshot cannot change in flight', () => {
  const {hook, sent, dispatched, closed} = setup()
  hook.choose(chosen, 'Syokimau')
  assert.equal(sent.length, 0)
  hook.submit()
  assert.equal(sent[0].name, 'confirm-location')
  assert.deepEqual(sent[0].payload.coordinates, chosen)
  hook.choose({latitude: 0, longitude: 0, accuracy: 0}, 'Different place')
  sent[0].callback({accepted: true})
  assert.deepEqual(hook.confirmed.coordinates, chosen)
  assert.equal(closed(), 1)
  assert.deepEqual(dispatched, ['store-location-started'])
  hook.destroyed()
})

test('search only runs on submission; late GPS cannot overwrite a newly chosen pin', () => {
  const {hook, node, sent, events} = setup()
  node('[data-location-query]').value = 'Syokimau'
  assert.equal(sent.length, 0)
  hook.search({preventDefault() {}})
  assert.deepEqual(sent[0].payload, {location_query: 'Syokimau'})
  events.get('location-picker:results')({places: [{...chosen, label: 'Syokimau'}]})
  node('[data-search-results]').children[0].listeners.get('click')()
  assert.deepEqual(hook.draft, chosen)
  assert.equal(sent.length, 1)
  let success
  const original = Object.getOwnPropertyDescriptor(globalThis, 'navigator')
  Object.defineProperty(globalThis, 'navigator', {configurable: true, value: {geolocation: {getCurrentPosition: fn => { success = fn }}}})
  try {
    hook.gps()
    hook.choose(chosen, 'Manually chosen')
    success({coords: {latitude: -1.28, longitude: 36.81, accuracy: 10}})
    assert.deepEqual(hook.draft, chosen)
    assert.equal(hook.label, 'Manually chosen')
  } finally {
    if (original) Object.defineProperty(globalThis, 'navigator', original)
    else delete globalThis.navigator
    hook.destroyed()
  }
})

test('invalid coordinates are rejected by the client', () => {
  assert.equal(validPoint(chosen), true)
  assert.equal(validPoint({...chosen, latitude: NaN}), false)
  assert.equal(validPoint({...chosen, latitude: 91}), false)
  assert.equal(validPoint({...chosen, accuracy: -1}), false)
})


test('autocomplete debounces typing, rejects stale replies and supports keyboard selection', async () => {
  const {hook, node, sent, events} = setup()
  hook.el.dataset.autocomplete = "true"
  hook.query.value = 'Syo'
  hook.typing()
  hook.query.value = 'Syokimau'
  hook.typing()
  await new Promise(resolve => setTimeout(resolve, 500))
  assert.equal(sent.length, 1)
  assert.equal(sent[0].name, 'suggest-location')
  const id = sent[0].payload.request_id
  events.get('location-picker:suggestions')({request_id: id - 1, places: [{...chosen, label:'Stale'}]})
  assert.equal(node('[data-search-results]').children.length, 0)
  events.get('location-picker:suggestions')({request_id:id, places:[{...chosen, label:'Syokimau'}]})
  assert.equal(hook.query.attributes.get('aria-expanded'), 'true')
  hook.keys({key:'ArrowDown', preventDefault() {}})
  assert.equal(hook.query.attributes.get('aria-activedescendant'), 'location-option-0')
  hook.keys({key:'Enter', preventDefault() {}})
  assert.equal(hook.label, 'Syokimau')
  assert.equal(sent.length, 1)
  assert.equal(hook.query.attributes.get('aria-expanded'), 'false')
  hook.destroyed()
})

test('submitted-only mode never sends autocomplete requests', async () => {
  const {hook, sent} = setup()
  hook.query.value = 'Syokimau'
  hook.typing()
  await new Promise(resolve => setTimeout(resolve, 500))
  assert.equal(sent.length, 0)
  hook.destroyed()
})


test('confirmed locations survive a reload; drafts and rejected selections are not saved', () => {
  const saved = new Map()
  globalThis.localStorage = {getItem:k=>saved.get(k) || null, setItem:(k,v)=>saved.set(k,v), removeItem:k=>saved.delete(k)}
  try {
    const first = setup()
    first.hook.choose(chosen, 'Saved entrance')
    assert.equal(saved.size, 0)
    first.hook.submit()
    first.sent[0].callback({accepted:false})
    assert.equal(saved.size, 0)
    first.hook.submit()
    first.sent[1].callback({accepted:true})
    first.hook.destroyed()
    const separateCustomer = setup({locationStorageKey:'deal-agent:location:v1:another-customer'})
    assert.equal(separateCustomer.sent.length, 0)
    separateCustomer.hook.destroyed()
    const next = setup()
    assert.equal(next.sent[0].name, 'restore-location')
    assert.deepEqual(next.sent[0].payload.coordinates, chosen)
    next.sent[0].callback({accepted:true, location:{coordinates:chosen, label:'Saved entrance'}})
    assert.equal(next.hook.confirmed.label, 'Saved entrance')
    next.hook.destroyed()
    saved.set('deal-agent:location:v2:browser', '{bad json')
    const corrupt = setup()
    assert.equal(corrupt.sent.length, 0)
    corrupt.hook.destroyed()
  } finally { delete globalThis.localStorage }
})

test('store preferences survive reloads, stay with their pin and ignore late events for another location', () => {
  const saved = new Map()
  globalThis.localStorage = {getItem:k=>saved.get(k) || null, setItem:(k,v)=>saved.set(k,v), removeItem:k=>saved.delete(k)}
  try {
    const first = setup()
    first.hook.choose(chosen, 'Home')
    first.hook.submit()
    first.sent[0].callback({accepted:true})
    const stores = {quickmart:{label:'Quickmart Syokimau', branch:'Syokimau'}}
    first.events.get('location-picker:stores')({location:{coordinates:chosen,label:'Home',stores}})
    first.hook.destroyed()
    const next = setup()
    assert.deepEqual(next.sent[0].payload.stores, stores)
    next.sent[0].callback({accepted:true,location:{coordinates:chosen,label:'Home',stores}})
    next.events.get('location-picker:stores')({location:{coordinates:{...chosen,latitude:0},label:'Elsewhere',stores:{naivas:{label:'Wrong store'}}}})
    assert.deepEqual(JSON.parse(saved.get('deal-agent:location:v2:browser')).stores, stores)
    next.hook.choose({...chosen,latitude:-1.28}, 'New home')
    next.hook.submit()
    next.sent[1].callback({accepted:true})
    assert.deepEqual(JSON.parse(saved.get('deal-agent:location:v2:browser')).stores, {})
    next.hook.destroyed()
  } finally { delete globalThis.localStorage }
})

test('migrates legacy guest preferences and keeps them when the account changes', () => {
  const stores = {carrefour:{label:'Previously selected Carrefour'}}
  const saved = new Map([['deal-agent:location:v1:guest', JSON.stringify({coordinates:chosen,label:'Home',stores})]])
  globalThis.localStorage = {getItem:k=>saved.get(k)||null,setItem:(k,v)=>saved.set(k,v),removeItem:k=>saved.delete(k)}
  try {
    const first = setup({legacyLocationStorageKey:'deal-agent:location:v1:customer-one'})
    assert.deepEqual(first.sent[0].payload.stores, stores)
    first.sent[0].callback({accepted:true,location:{coordinates:chosen,label:'Home',stores}})
    first.hook.destroyed()
    const next = setup({legacyLocationStorageKey:'deal-agent:location:v1:customer-two'})
    assert.deepEqual(next.sent[0].payload.stores, stores)
    next.hook.destroyed()
  } finally { delete globalThis.localStorage }
})

test('a server-restored pin retains cached store choices only when the pins match', () => {
  const stores = {quickmart:{label:'Quickmart Syokimau'}}
  const saved = new Map([['deal-agent:location:v2:browser',JSON.stringify({coordinates:chosen,label:'Home',stores})]])
  globalThis.localStorage = {getItem:k=>saved.get(k)||null,setItem:(k,v)=>saved.set(k,v),removeItem:k=>saved.delete(k)}
  try {
    const same = setup({currentLocation:JSON.stringify({coordinates:chosen,label:'Server home'})})
    assert.deepEqual(same.sent[0].payload.stores, stores)
    same.hook.destroyed()
    const other = setup({currentLocation:JSON.stringify({coordinates:{...chosen,latitude:-1.28},label:'New server pin'})})
    assert.deepEqual(other.sent[0].payload.stores, {})
    other.hook.destroyed()
  } finally { delete globalThis.localStorage }
})

test('fast store confirmations arriving before the restore reply are retained', () => {
  const saved = new Map([['deal-agent:location:v2:browser',JSON.stringify({coordinates:chosen,label:'Home'})]])
  globalThis.localStorage = {getItem:k=>saved.get(k)||null,setItem:(k,v)=>saved.set(k,v),removeItem:k=>saved.delete(k)}
  try {
    const current = setup()
    const stores = {naivas:{label:'Naivas Syokimau'}}
    current.events.get('location-picker:stores')({location:{coordinates:chosen,label:'Home',stores}})
    current.sent[0].callback({accepted:true,location:{coordinates:chosen,label:'Home',stores:{}}})
    assert.deepEqual(JSON.parse(saved.get('deal-agent:location:v2:browser')).stores, stores)
    current.hook.destroyed()
  } finally { delete globalThis.localStorage }
})

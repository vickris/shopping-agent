import test from 'node:test'
import assert from 'node:assert/strict'
import {readFile} from 'node:fs/promises'

const source = await readFile(new URL('../../assets/js/location.js', import.meta.url), 'utf8')
const {StoreReadiness} = await import(`data:text/javascript;base64,${Buffer.from(source).toString('base64')}`)

test('store countdown unlocks early, keeps waiting after its estimate and preserves assistant busy state', () => {
  const original = {window: globalThis.window, document: globalThis.document, now: Date.now, interval: globalThis.setInterval, clear: globalThis.clearInterval}
  let now = 0
  let cleared = false
  let tick
  const nodes = new Map()
  const node = selector => {
    if (!nodes.has(selector)) nodes.set(selector, {})
    return nodes.get(selector)
  }
  const listeners = new Map()
  globalThis.window = {addEventListener: (name, fn) => listeners.set(name, fn), removeEventListener: name => listeners.delete(name)}
  globalThis.document = {querySelector: node}
  Date.now = () => now
  globalThis.setInterval = fn => { tick = fn; return 1 }
  globalThis.clearInterval = () => { cleared = true }
  const hook = {...StoreReadiness, el: {dataset: {state: 'locating', busy: 'false', estimateSeconds: '45'}, querySelector: node}}
  try {
    hook.mounted()
    assert.equal(node('#chat_message').disabled, true)
    assert.equal(node('[data-readiness-countdown]').textContent, '00:45')
    now = 1000
    tick()
    assert.equal(node('[data-readiness-countdown]').textContent, '00:44')
    now = 12000
    tick()
    assert.equal(node('[data-readiness-countdown]').textContent, '00:33')
    hook.updated()
    assert.equal(node('[data-readiness-countdown]').textContent, '00:33')
    hook.el.dataset.state = 'ready'
    hook.updated()
    assert.equal(node('#chat_message').disabled, false)
    assert.equal(node('[data-readiness-title]').textContent, 'Ready to shop')
    assert.equal(node('[data-readiness-icon]').hidden, true)
    hook.el.dataset.state = 'locating'
    listeners.get('store-location-started')()
    assert.equal(node('#chat_message').disabled, true)
    now += 45000
    hook.renderReadiness()
    assert.equal(node('#chat_message').disabled, true)
    assert.equal(node('[data-readiness-countdown]').textContent, '00:00')
    assert.match(node('[data-readiness-detail]').textContent, /Taking a little longer/)
    hook.el.dataset.state = 'catalogue'
    hook.el.dataset.busy = 'true'
    hook.updated()
    assert.equal(node('#chat_message').disabled, true)
    hook.el.dataset.busy = 'false'
    hook.updated()
    assert.equal(node('#chat_message').disabled, false)
    assert.match(node('[data-readiness-detail]').textContent, /retry/)
    hook.destroyed()
    assert.equal(cleared, true)
    assert.equal(listeners.size, 0)
  } finally {
    Date.now = original.now
    globalThis.window = original.window
    globalThis.document = original.document
    globalThis.setInterval = original.interval
    globalThis.clearInterval = original.clear
  }
})

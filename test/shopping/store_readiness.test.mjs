import test from 'node:test'
import assert from 'node:assert/strict'
import {readFile} from 'node:fs/promises'

const source = await readFile(new URL('../../assets/js/location.js', import.meta.url), 'utf8')
const {StoreReadiness} = await import(`data:text/javascript;base64,${Buffer.from(source).toString('base64')}`)

test('store countdown unlocks early, falls back after 30s and preserves assistant busy state', () => {
  const original = {window: globalThis.window, document: globalThis.document, now: Date.now, interval: globalThis.setInterval, clear: globalThis.clearInterval}
  let now = 0
  let cleared = false
  const nodes = new Map()
  const node = selector => {
    if (!nodes.has(selector)) nodes.set(selector, {})
    return nodes.get(selector)
  }
  const listeners = new Map()
  globalThis.window = {addEventListener: (name, fn) => listeners.set(name, fn), removeEventListener: name => listeners.delete(name)}
  globalThis.document = {querySelector: node}
  Date.now = () => now
  globalThis.setInterval = () => 1
  globalThis.clearInterval = () => { cleared = true }
  const hook = {...StoreReadiness, el: {dataset: {state: 'locating', busy: 'false'}, querySelector: node}}
  try {
    hook.mounted()
    assert.equal(node('#chat_message').disabled, true)
    assert.match(node('[data-readiness-detail]').textContent, /30 seconds/)
    now = 12000
    hook.renderReadiness()
    assert.match(node('[data-readiness-detail]').textContent, /18 seconds/)
    hook.el.dataset.state = 'ready'
    hook.updated()
    assert.equal(node('#chat_message').disabled, false)
    assert.equal(node('[data-readiness-title]').textContent, 'Ready to shop')
    assert.equal(node('[data-readiness-icon]').hidden, true)
    hook.el.dataset.state = 'locating'
    listeners.get('store-location-started')()
    assert.equal(node('#chat_message').disabled, true)
    now += 30000
    hook.renderReadiness()
    assert.equal(node('#chat_message').disabled, false)
    assert.match(node('[data-readiness-detail]').textContent, /checks continue/)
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

import { setTimeout as delay } from 'node:timers/promises'
import { EventEmitter } from 'node:events'
import { randomUUID } from 'node:crypto'
import { unsupported } from './transport.mjs'

export function checked(options, keys = []) {
  for (const k of Object.keys(options ?? {})) {
    if (options[k] !== undefined && !keys.includes(k)) unsupported('Option ' + k)
  }
}

// Playwright's runner retains its original test deadline. These polls handle
// the shorter per-operation deadline and return the last real matcher result.
export async function poll(read, accept, options = {}, assertion = false) {
  const ms = options.timeout ?? 30000
  const end = ms === 0 ? Infinity : performance.now() + ms
  const expired = Symbol('expired')
  let timer, abort, previous
  const deadline = new Promise((resolve, reject) => {
    if (ms !== 0) timer = setTimeout(() => resolve(expired), ms)
    if (options.signal) {
      abort = () => reject(options.signal.reason)
      options.signal.addEventListener('abort', abort, { once: true })
    }
  })
  try {
    while (performance.now() < end) {
      options.signal?.throwIfAborted()
      const result = await Promise.race([read(), deadline])
      // Do not accept a late response, including a synchronous operation
      // that prevented the timer from firing. A negative assertion needs
      // an explicit non-match before the same deadline as a positive one.
      if (result === expired || performance.now() >= end) break
      if (accept(result)) return result
      previous = result
      const left = Math.ceil(end - performance.now())
      await delay(Math.min(options.polling === 'raf' ? 16 : options.polling ?? 50, left),
        undefined, { signal: options.signal })
    }
    if (assertion) return { ...previous, matches: Boolean(options.isNot), timedOut: true }
    throw Error('Timeout during ' + (previous?.retry || 'page wait'))
  } finally {
    clearTimeout(timer)
    if (abort) options.signal.removeEventListener('abort', abort)
  }
}

export class Scope extends EventEmitter {
  locator(selector, options = {}) {
    if (typeof selector !== 'string') unsupported('Nested locator argument')
    const path = this._selector ? this._selector + ' >> ' + selector : selector
    return new Locator(this.page(), path).filter(options)
  }
  getByRole(role, options = {}) {
    checked(options, ['checked', 'disabled', 'selected', 'expanded', 'includeHidden', 'level',
      'name', 'description', 'pressed', 'exact'])
    const iso = this.page().engine.iso
    let selector = 'internal:role=' + role
    for (let [k, value] of Object.entries(options)) {
      if (value === undefined || k === 'exact') continue
      if (k === 'name' || k === 'description') value = iso.escapeForAttributeSelector(value, !!options.exact)
      if (k === 'includeHidden') k = 'include-hidden'
      selector += '[' + k + '=' + value + ']'
    }
    return this.locator(selector)
  }
  _attr(key, value, options = {}) {
    checked(options, ['exact'])
    const escaped = this.page().engine.iso.escapeForAttributeSelector(value, !!options.exact)
    return this.locator('internal:attr=[' + key + '=' + escaped + ']')
  }
  getByPlaceholder(text, options) { return this._attr('placeholder', text, options) }
  getByTitle(text, options) { return this._attr('title', text, options) }
  getByAltText(text, options) { return this._attr('alt', text, options) }
  getByTestId(id) {
    const escaped = this.page().engine.iso.escapeForAttributeSelector(id, true)
    return this.locator('internal:testid=[data-testid=' + escaped + ']')
  }
  _text(kind, text, options = {}) {
    checked(options, ['exact'])
    return this.locator('internal:' + kind + '=' + this.page().engine.iso.escapeForTextSelector(text, !!options.exact))
  }
  getByText(text, options) { return this._text('text', text, options) }
  getByLabel(text, options) { return this._text('label', text, options) }
  _expect(expression, options) {
    const { signal, title, ...rest } = options
    const read = () => this.page().query(this._selector ?? null, 'expect', { ...rest, expression })
    return poll(read, r => r.matches !== options.isNot, options, true)
  }
}

export class Locator extends Scope {
  _apiName = 'Locator'
  constructor(page, selector) {
    super()
    this._page = page
    this._selector = selector
  }
  page() { return this._page }
  toString() { return 'locator(' + JSON.stringify(this._selector) + ')' }
  filter(options = {}) {
    checked(options, ['has', 'hasNot', 'hasText', 'hasNotText', 'visible'])
    let selector = this._selector
    for (const [k, value] of Object.entries(options)) {
      if (value === undefined) continue
      if (k === 'visible') selector += ' >> visible=' + value
      else if (k === 'hasText' || k === 'hasNotText') {
        selector += ' >> internal:' + (k === 'hasText' ? 'has-text' : 'has-not-text') + '=' +
          this.page().engine.iso.escapeForTextSelector(value, false)
      } else {
        if (value.page() !== this.page()) unsupported('Cross-page filter')
        selector += ' >> internal:' + (k === 'has' ? 'has' : 'has-not') + '=' + JSON.stringify(value._selector)
      }
    }
    return selector === this._selector ? this : new Locator(this.page(), selector)
  }
  nth(index) { return this.locator('nth=' + index) }
  first() { return this.nth(0) }
  last() { return this.nth(-1) }
  count() { return this.page().query(this._selector, 'count') }
  async all() { return Array.from({ length: await this.count() }, (_, index) => this.nth(index)) }
  _state(name) { return this.page().query(this._selector, 'state', name) }
  isVisible() { return this._state('visible') }
  isHidden() { return this._state('hidden') }
  async waitFor(options = {}) {
    checked(options, ['state', 'timeout', 'signal'])
    await poll(() => this._state(options.state ?? 'visible'), Boolean, options)
  }
  async _read(name, data, fn, options) {
    const read = () => this.page().query(this._selector, name, data, fn)
    const result = await poll(read, result => !result.retry, options)
    return result.value
  }
  evaluate(fn, arg, options) { return this._read('evaluate', arg, fn, options) }
  evaluateAll(fn, arg) { return this.page().query(this._selector, 'all', arg, fn) }
  textContent(options) { return this.evaluate(e => e.textContent, undefined, options) }
  innerText(options) { return this.evaluate(e => e.innerText, undefined, options) }
  innerHTML(options) { return this.evaluate(e => e.innerHTML, undefined, options) }
  getAttribute(name, options) { return this.evaluate((e, name) => e.getAttribute(name), name, options) }
  inputValue(options) { return this.evaluate(e => e.value, undefined, options) }
  allTextContents() { return this.evaluateAll(els => els.map(e => e.textContent)) }
  allInnerTexts() { return this.evaluateAll(els => els.map(e => e.innerText)) }
  boundingBox(options) {
    return this.evaluate(e => {
      if (!e.checkVisibility()) return null
      const { x, y, width, height } = e.getBoundingClientRect()
      return { x, y, width, height }
    }, undefined, options)
  }
  async _action(kind, states, options, text) {
    const value = await this._read('action', { kind, states, text }, undefined, options)
    if (typeof value === 'string' && value !== 'done' && value !== 'needsinput') unsupported(value)
    return value
  }
  async focus(options = {}) {
    checked(options, ['timeout', 'signal'])
    await this._action('focus', [], options)
  }
  async selectText(options = {}) {
    checked(options, ['timeout', 'signal'])
    await this._action('select', ['visible'], options)
  }
  async fill(text, options = {}) {
    checked(options, ['timeout', 'signal'])
    if (typeof text !== 'string') throw TypeError('fill expects text')
    const status = await this._action('fill', ['visible', 'enabled', 'editable'], options, text)
    if (status === 'needsinput') {
      if (text) await this.page().keyboard.insertText(text)
      else await this.page().keyboard.press('Delete')
    } else if (status !== 'done') unsupported('Unknown fill status')
  }
  clear(options) { return this.fill('', options) }
  async pressSequentially(text, options = {}) {
    checked(options, ['timeout', 'signal', 'delay'])
    await this.focus({ timeout: options.timeout, signal: options.signal })
    await this.page().keyboard.type(text, { delay: options.delay })
  }
  type(text, options) { return this.pressSequentially(text, options) }
  async press(key, options = {}) {
    checked(options, ['timeout', 'signal', 'delay'])
    await this.focus({ timeout: options.timeout, signal: options.signal })
    await this.page().keyboard.press(key, { delay: options.delay })
  }
  async _pointer(kind, options = {}) {
    checked(options, ['timeout', 'signal', 'position', 'button', 'clickCount', 'delay'])
    if (options.button && options.button !== 'left') unsupported('Non-primary pointer activation')
    if (options.clickCount && options.clickCount !== 1) unsupported('Repeated pointer activation')
    const states = kind === 'hover' ? ['visible'] : ['visible', 'enabled']
    const page = this.page()
    const serial = randomUUID()
    let previous
    const { x, y } = await poll(async () => {
      const b = await this._action(kind, states, options)
      const stable = previous && ['x', 'y', 'width', 'height'].every(k => previous[k] === b[k])
      previous = b
      if (!stable) return { retry: 'target moved' }
      const x = Math.floor(b.x + (options.position?.x ?? b.width / 2))
      const y = Math.floor(b.y + (options.position?.y ?? b.height / 2))
      if (kind === 'hover') return { x, y }
      const hit = await page.transport.request('hit', { window: page.id, arg: { x, y } })
      if (!await page.query(this._selector, 'arm', { hit, serial }))
        return { retry: 'target does not receive pointer events' }
      return { x, y }
    }, result => !result.retry, { ...options, polling: 'raf' })
    if (kind === 'hover') return page.mouse.move(x, y)
    await page.mouse.click(x, y, { button: options.button, clickCount: options.clickCount, delay: options.delay })
    // Do not let a negative assertion pass after a lost or misdirected click.
    await poll(() => page.query(null, 'clicked', serial), Boolean, options)
  }
  click(options) { return this._pointer('click', options) }
  dblclick(options) { return this._pointer('click', { ...options, clickCount: 2 }) }
  hover(options) { return this._pointer('hover', options) }
}

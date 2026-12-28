import { EventEmitter } from 'node:events'
import { randomUUID } from 'node:crypto'
import { writeFile } from 'node:fs/promises'
import { resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { setTimeout as delay } from 'node:timers/promises'
import { Transport, unsupported, event } from './transport.mjs'
import { bootstrap, loadInjected, operation } from './injected.mjs'
import { Scope, poll, checked } from './locator.mjs'

const keyNames = {
  Enter: 'Return', Escape: 'Escape', Space: 'space', ' ': 'space', Tab: 'Tab', Delete: 'Delete',
  Backspace: 'BackSpace', ArrowLeft: 'Left', ArrowRight: 'Right', ArrowDown: 'Down', ArrowUp: 'Up',
  Control: 'ctrl', ControlOrMeta: 'ctrl', Alt: 'alt', Shift: 'shift', Meta: 'super',
  PageUp: 'Prior', PageDown: 'Next', Home: 'Home', End: 'End',
}

function xkey(key) {
  return key.split('+').map(part => {
    if (Object.hasOwn(keyNames, part)) return keyNames[part]
    if (/^([a-zA-Z0-9]|F[1-9]|F1[0-2])$/.test(part)) return part
    unsupported('Key ' + part)
  }).join('+')
}

function literal(value) {
  if (value === undefined) return 'undefined'
  return JSON.stringify(value, (k, v) => {
    if (v === undefined || typeof v === 'function' || typeof v === 'bigint' ||
        typeof v === 'symbol' || (typeof v === 'number' && !Number.isFinite(v)) ||
        (v && typeof v === 'object' && !Array.isArray(v) && Object.getPrototypeOf(v) !== Object.prototype))
      unsupported('Non-JSON argument')
    return v
  })
}
function expression(fn, arg) {
  if (typeof fn === 'string') return fn
  if (typeof fn !== 'function') unsupported('Evaluation needs a function or expression')
  return '(' + fn.toString() + '\n)(' + literal(arg) + ')'
}
function wait(target, name, options) {
  if (typeof options === 'function') options = { predicate: options }
  checked(options, ['predicate', 'timeout'])
  if (!['close', 'window'].includes(name)) unsupported('Event ' + name)
  return event(target, name, options?.timeout ?? 30000, options?.predicate)
}

class Page extends Scope {
  _apiName = 'Page'
  #closed = false
  #installed
  #key = 'pair.' + randomUUID()
  #url = 'about:blank'
  constructor(transport, id, engine) {
    super()
    this.transport = transport
    this.engine = engine
    this.id = id
    this.keyboard = {
      insertText: async text => {
        // The same text-input path as an IME commit without composition.
        // The runtime dispatches beforeinput and respects cancellation.
        await this.evaluate(value => globalThis.__emoonImeCommit(value), text)
      },
      type: async (text, options = {}) => {
        checked(options, ['delay'])
        await transport.focus(this)
        transport.type(text, options.delay ?? 0)
      },
      press: async (key, options = {}) => {
        checked(options, ['delay'])
        await transport.focus(this)
        const code = xkey(key)
        if (options.delay) {
          transport.x('keydown', code)
          try { await delay(options.delay) } finally { transport.x('keyup', code) }
        } else transport.x('key', code)
      },
    }
    this.mouse = {
      move: async (x, y, options = {}) => {
        checked(options)
        const id = await transport.focus(this)
        transport.x('mousemove', '--window', id, Math.floor(x), Math.floor(y))
      },
      click: async (x, y, options = {}) => {
        checked(options, ['button', 'clickCount', 'delay'])
        const button = { left: 1, middle: 2, right: 3 }[options.button ?? 'left']
        if (!button) unsupported('Mouse button')
        await this.mouse.move(x, y)
        for (let i = 0; i < (options.clickCount ?? 1); i++) {
          transport.x('mousedown', button)
          try { await delay(options.delay ?? 0) } finally { transport.x('mouseup', button) }
        }
      },
    }
  }
  page() { return this }
  mainFrame() { return this }
  url() { return this.#url }
  title() { return this.evaluate(() => document.title) }
  isClosed() { return this.#closed }
  async bringToFront() { await this.transport.focus(this) }
  waitForEvent(name, options) { return wait(this, name, options) }
  waitForTimeout(ms) { return delay(ms) }
  async waitForLoadState(state = 'load', options = {}) {
    checked(options, ['timeout'])
    if (!['load', 'domcontentloaded'].includes(state)) unsupported('Load state ' + state)
    if (this.isClosed()) throw this.transport.failure ?? Error('Page closed')
    if (!this.bounds) await event(this, 'load', options.timeout ?? this.transport.timeout)
  }
  loaded({ url, bounds }) {
    this.#url = url
    this.bounds = bounds
    this.#installed = undefined
    this.#key = 'pair.' + randomUUID()
    this.emit('domcontentloaded')
    this.emit('load')
  }
  closed() {
    if (this.#closed) return
    this.#closed = true
    this.emit('close', this)
  }
  async close(options = {}) {
    checked(options)
    if (this.isClosed()) return
    try { await this.transport.request('close', { window: this.id }) }
    catch (err) { if (!this.isClosed()) throw err }
    if (!this.isClosed()) await this.waitForEvent('close')
  }
  async evaluate(fn, arg) {
    await this.waitForLoadState()
    return this.transport.request('renderer', { window: this.id, expression: expression(fn, arg) })
  }
  async waitForFunction(fn, arg, options = {}) {
    checked(options, ['timeout', 'polling', 'signal'])
    const source = expression(fn, arg)
    // Keep DOM values and non-serializable objects inside the renderer.
    const key = 'pair.wait.' + randomUUID()
    const slot = 'globalThis[Symbol.for(' + literal(key) + ')]'
    const attempt = 'Promise.resolve((' + source + ')).then(value => {' +
      'if (!value) return false; ' + slot + ' = value; return true })'
    await poll(() => this.evaluate(attempt), Boolean, { polling: 'raf', ...options })
    return {
      jsonValue: () => this.evaluate(slot),
      dispose: async () => { await this.evaluate('delete ' + slot) },
    }
  }
  async waitForSelector(selector, options = {}) {
    const locator = this.locator(selector)
    await locator.waitFor(options)
    return ['hidden', 'detached'].includes(options.state) ? null : locator
  }
  click(selector, options) { return this.locator(selector).click(options) }
  fill(selector, text, options) { return this.locator(selector).fill(text, options) }
  press(selector, key, options) { return this.locator(selector).press(key, options) }
  async query(selector, name, data, fn) {
    await this.waitForLoadState()
    this.#installed ??= this.evaluate(bootstrap(this.engine.source, this.#key, this.id))
    await this.#installed
    const args = [this.#key, selector, name].map(literal)
    args.push(fn ? literal(data) : JSON.stringify(data) ?? 'undefined')
    if (fn) args.push('(' + fn.toString() + '\n)')
    return this.evaluate('(' + operation.toString() + ')(' + args.join(',') + ')')
  }
  async screenshot(options = {}) {
    checked(options, ['path', 'type'])
    if (options.type && options.type !== 'png') unsupported('Non-PNG screenshot')
    await this.waitForLoadState()
    const bytes = await this.transport.screenshot(this)
    if (options.path) await writeFile(options.path, bytes)
    return bytes
  }
}

class Application extends EventEmitter {
  #pages = new Map()
  constructor(transport, engine) {
    super()
    this.transport = transport
    transport.on('window', ({ window }) => {
      const page = new Page(transport, window, engine)
      this.#pages.set(window, page)
      this.emit('window', page)
    })
    transport.on('loaded', data => this.#pages.get(data.window)?.loaded(data))
    transport.on('closed', ({ window }) => {
      const page = this.#pages.get(window)
      this.#pages.delete(window)
      page?.closed()
    })
    transport.on('close', () => {
      this.failure = transport.failure
      for (const page of this.windows()) page.closed()
      this.#pages.clear()
      this.emit('close')
    })
  }
  process() { return this.transport.child }
  windows() { return [...this.#pages.values()] }
  async firstWindow(options) {
    if (this.transport.closed) throw this.transport.failure
    return this.windows()[0] ?? this.waitForEvent('window', options)
  }
  waitForEvent(name, options) { return wait(this, name, options) }
  evaluate(fn, arg) { return this.transport.request('main', { expression: fn.toString(), arg }) }
  async browserWindow(page) {
    if (!this.windows().includes(page)) throw Error('Unknown window')
    return {
      evaluate: (fn, arg) => this.transport.request('window', { window: page.id, expression: fn.toString(), arg }),
    }
  }
  close() { return this.transport.close() }
}

export function validateLaunchOptions(options) {
  checked(options, ['args', 'cwd', 'env', 'executablePath', 'timeout', 'standaloneCore'])
  const standaloneCore = options.standaloneCore
  if (standaloneCore !== undefined && typeof standaloneCore !== 'boolean')
    unsupported('Option standaloneCore must be boolean')
  if (standaloneCore === true &&
      resolve(options.cwd ?? process.cwd()) !== resolve(fileURLToPath(new URL('../', import.meta.url))))
    unsupported('Standalone Playwright core is reserved for the repository synthetic fixture')
  return standaloneCore === true
}

export async function launch(bin, options, onLog) {
  const standaloneCore = validateLaunchOptions(options)
  const engine = loadInjected(options.cwd ?? process.cwd(), standaloneCore)
  const transport = new Transport(bin, options, onLog)
  const app = new Application(transport, engine)
  try {
    await transport.ready()
    return app
  } catch (error) {
    await transport.close().catch(() => {})
    throw error
  }
}

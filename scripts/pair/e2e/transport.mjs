import { EventEmitter } from 'node:events'
import { spawn, execFileSync } from 'node:child_process'
import { resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { setTimeout as delay } from 'node:timers/promises'
import { PNG } from 'pngjs'
import { decodeXwd, stopGroup } from '../x11.mjs'

const driver = fileURLToPath(new URL('./pipe.cjs', import.meta.url))
const maxLine = 4 << 20
const live = new Set()
process.on('exit', () => {
  for (const p of live) {
    if (p.pid) { try { process.kill(-p.pid, 'SIGKILL') } catch {} }
  }
})

export function unsupported(what) {
  throw Error('[PAIR_UNSUPPORTED] ' + what)
}
export function infra(what) {
  throw Error('[PAIR_INFRA] ' + what)
}
export function event(target, name, timeout, predicate = () => true) {
  return new Promise((resolve, reject) => {
    const clean = () => {
      clearTimeout(timer)
      target.off(name, receive)
      target.off('close', closed)
    }
    const receive = value => {
      try {
        if (!predicate(value)) return
        clean()
        resolve(value)
      } catch (err) { clean(); reject(err) }
    }
    const closed = () => { clean(); reject(target.failure ?? Error('Closed before ' + name)) }
    const timer = setTimeout(() => {
      clean()
      reject(Error('Timed out waiting for ' + name))
    }, timeout)
    target.on(name, receive)
    if (name !== 'close') target.on('close', closed)
  })
}

export class Transport extends EventEmitter {
  #serial = 0
  #pending = new Map()
  #tail = ''
  #ready = false
  #closed = false
  constructor(bin, options, onLog) {
    super()
    const { args = [], cwd = process.cwd(), env = process.env } = options
    if (!args.length || args[0].startsWith('-')) unsupported('An unpackaged app directory is required')
    const root = resolve(cwd, args[0])
    const launch = ['--app-dir', root, '--test-driver', driver, '--', ...args.slice(1)]
    const appEnv = Object.fromEntries(Object.entries(env).filter(([k]) => !k.startsWith('PAIR_') && k !== 'NODE_OPTIONS'))
    const userDir = args.findIndex(x => x === '--user-data-dir')
    const path = args.find(x => x.startsWith('--user-data-dir='))?.slice(16) ?? (userDir > 0 ? args[userDir + 1] : null)
    if (path) appEnv.EMOON_USER_DATA_DIR = resolve(cwd, path)
    this.env = appEnv
    this.timeout = options.timeout || 30000
    const child = this.child = spawn(bin, launch, {
      cwd, env: appEnv, stdio: ['ignore', 'pipe', 'pipe', 'pipe'], detached: true,
    })
    live.add(child)
    for (const stream of [child.stdout, child.stderr]) {
      stream.setEncoding('utf8')
      stream.on('data', chunk => onLog?.(chunk))
    }
    this.pipe = child.stdio[3]
    this.pipe.setEncoding('utf8')
    this.pipe.on('data', chunk => {
      try { this.#receive(chunk) } catch (err) { this.#fail(err); void stopGroup(child) }
    })
    this.pipe.on('error', err => this.#fail(err))
    child.once('error', err => this.#fail(Error('[PAIR_INFRA] Spawn failed ' + err.code)))
    child.once('exit', (code, signal) => {
      live.delete(child)
      this.#fail(Error('emoon exited (' + (code ?? signal) + ')'))
    })
  }
  get closed() { return this.#closed }
  #fail(error) {
    if (this.#closed) return
    this.#closed = true
    this.failure = error
    for (const { reject } of this.#pending.values()) reject(error)
    this.#pending.clear()
    this.emit('close')
  }
  #receive(chunk) {
    const lines = (this.#tail + chunk).split('\n')
    this.#tail = lines.pop()
    if (Buffer.byteLength(this.#tail) > maxLine) infra('Oversize response fragment')
    for (const line of lines) {
      if (Buffer.byteLength(line) > maxLine) infra('Oversize response')
      const msg = JSON.parse(line)
      if (!this.#ready) {
        if (msg.event !== 'ready' || msg.version !== 1) infra('Incompatible test transport')
        this.#ready = true
        this.emit('ready')
      } else if (msg.event) {
        if (!['window', 'closed', 'loaded'].includes(msg.event) || !Number.isSafeInteger(msg.window))
          infra('Unrecognized window event')
        this.emit(msg.event, msg)
      } else {
        const request = this.#pending.get(msg.id)
        if (!request) infra('Unexpected reply')
        this.#pending.delete(msg.id)
        if (msg.error) request.reject(Error(msg.error))
        else request.resolve(msg.value)
      }
    }
  }
  async ready() {
    if (this.closed) throw this.failure
    if (!this.#ready) await event(this, 'ready', this.timeout)
  }
  request(op, payload = {}, timeout = this.timeout) {
    if (this.closed) return Promise.reject(this.failure)
    const id = ++this.#serial
    const json = JSON.stringify({ op, ...payload, id, timeout })
    if (Buffer.byteLength(json) > maxLine) unsupported('Request exceeds pipe limit')
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        this.#fail(Error('Timed out during ' + op))
        void stopGroup(this.child)
      }, timeout + 100)
      this.#pending.set(id, {
        resolve: value => { clearTimeout(timer); resolve(value) },
        reject: err => { clearTimeout(timer); reject(err) },
      })
      this.pipe.write(json + '\n')
    })
  }
  async close() {
    if (this.closed) return
    const closed = event(this, 'close', 5000)
    this.request('quit', {}, 4900).catch(() => {})
    try { await closed } finally { if (!this.closed) await stopGroup(this.child) }
  }
  #tool(command, args, input) {
    try {
      return execFileSync(command, args.map(String), {
        input, env: this.env, stdio: 'pipe', timeout: 5000, maxBuffer: 80 << 20,
      })
    } catch (err) {
      if (command === 'xdotool' && args[0] === 'search' && err.status === 1) return Buffer.alloc(0)
      infra(command + ' failed (' + (err.code ?? err.status ?? err.signal) + ')')
    }
  }
  x(...args) { return this.#tool('xdotool', args).toString().trim() }
  geometry(id) {
    const info = Object.fromEntries(this.x('getwindowgeometry', '--shell', id).split('\n').map(s => s.split('=')))
    return [+info.WIDTH, +info.HEIGHT]
  }
  async xid(page) {
    for (let attempt = 0; attempt < 20; attempt++) {
      if (page.isClosed()) throw Error('Window closed')
      const ids = this.x('search', '--onlyvisible', '--pid', this.child.pid).split('\n').filter(Boolean)
      // Re-check the binding even when one native window is visible. A
      // different window can be the same size, or an XID can be reused.
      const bound = ids.filter(id => {
        const key = this.#tool('xprop', ['-id', id, '_EMOON_BROWSER_WINDOW_ID']).toString()
        return Number(/\(CARDINAL\) = (\d+)\s*$/.exec(key)?.[1]) === page.id
      })
      if (bound.length > 1) unsupported('Ambiguous native windows')
      if (bound.length === 1) return bound[0]
      await delay(25)
    }
    unsupported('Cannot identify visible native window')
  }
  async focus(page) {
    const id = await this.xid(page)
    this.x('windowraise', id, 'windowfocus', id)
    return id
  }
  async screenshot(page) {
    const id = await this.xid(page)
    const data = this.#tool('xwd', ['-silent', '-id', id])
    return PNG.sync.write(decodeXwd(data, this.geometry(id)))
  }
  type(text, ms) {
    if (/[^\x20-\x7e]/.test(text)) unsupported('X11 typing needs printable ASCII')
    if (text) this.#tool('xdotool', ['type', '--delay', Math.max(0, ms), '--file', '-'], text)
  }
}

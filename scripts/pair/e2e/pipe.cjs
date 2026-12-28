// Loaded only by the explicit, unpackaged --test-driver option. This is trusted
// test code with the same privileges as the application main process. No TCP,
// filesystem mailbox, renderer binding, preload patch or stdout protocol.
'use strict'
const { Socket } = require('node:net')
const { randomBytes } = require('node:crypto')
const { setTimeout: delay } = require('node:timers/promises')
const { runInThisContext } = require('node:vm')

module.exports = (electron, evalJson, hitTest) => {
  const pipe = new Socket({ fd: 3, readable: true, writable: true })
  const limit = 4 << 20
  const send = (message) => {
    const line = JSON.stringify(message)
    if (Buffer.byteLength(line) > limit) throw Error('Test reply too large')
    if (!pipe.destroyed) pipe.write(line + '\n')
  }
  const windows = () => electron.BrowserWindow.getAllWindows()
  const lookup = (id) => {
    const win = windows().find(w => w.id === id && !w.isDestroyed())
    if (!win) throw Error('Window closed')
    return win
  }
  electron.app.on('browser-window-created', (_, win) => {
    const window = win.id
    send({ event: 'window', window })
    win.webContents.on('did-finish-load', () => {
      send({ event: 'loaded', window, url: win.webContents.getURL(), bounds: win.getBounds() })
    })
    win.once('closed', () => send({ event: 'closed', window }))
  })

  // Return to the owner loop between polls. A promise may need a timer,
  // renderer -> main -> renderer IPC or a native input before it can settle.
  async function evaluate(window, expression, timeout) {
    const win = lookup(window)
    const url = win.webContents.getURL()
    const slot = JSON.stringify('__pair_' + randomBytes(16).toString('hex'))
    const start = `(() => {
      const slot = ${slot}
      const record = { pending: true }
      Object.defineProperty(globalThis, slot, { configurable: true, value: record })
      const done = (value) => {
        try {
          const json = JSON.stringify({ value })
          if (value !== undefined && json === '{}') throw Error('Unsupported serialization')
          record.result = { json }
        } catch { record.result = { error: 'Unsupported serialization' } }
      }
      const fail = (error) => { record.result = { error: String(error?.stack || error).slice(0, 2048) } }
      try {
        const value = (${expression}\n)
        if (value && typeof value.then === 'function') Promise.resolve(value).then(done, fail)
        else done(value)
      } catch (error) { fail(error) }
      if (record.result) { delete globalThis[slot]; return record.result }
      return { pending: true }
    })()`
    const poll = `(() => {
      const record = globalThis[${slot}]
      if (!record) return { error: 'Document changed during evaluation' }
      if (!record.result) return { pending: true }
      delete globalThis[${slot}]
      return record.result
    })()`
    const end = Date.now() + timeout
    let reply = evalJson(window, start)
    while (reply.pending) {
      await delay(12)
      if (lookup(window) !== win || win.webContents.getURL() !== url) throw Error('Document changed')
      if (Date.now() >= end) {
        evalJson(window, 'delete globalThis[' + slot + ']')
        throw Error('Renderer promise timed out')
      }
      reply = evalJson(window, poll)
    }
    if (reply.error) throw Error(reply.error)
    return JSON.parse(reply.json).value
  }
  async function dispatch({ op, window, expression, timeout, arg }) {
    if (op === 'quit') return electron.app.quit()
    if (op === 'close') return lookup(window).close()
    if (op === 'hit') {
      lookup(window)
      return hitTest(window, arg.x, arg.y)
    }
    if (typeof expression !== 'string' || Buffer.byteLength(expression) > 1 << 20)
      throw Error('Invalid test expression')
    if (op === 'renderer') return evaluate(window, expression, timeout)
    if (op !== 'main' && op !== 'window') throw Error('Unknown test operation')
    const fn = runInThisContext('(' + expression + '\n)', { filename: '<upstream-test>' })
    return fn(op === 'main' ? electron : lookup(window), arg)
  }
  let tail = ''
  pipe.setEncoding('utf8')
  pipe.on('data', chunk => {
    const lines = (tail + chunk).split('\n')
    tail = lines.pop()
    if (Buffer.byteLength(tail) > limit) return pipe.destroy()
    for (const line of lines) {
      let command
      try { command = JSON.parse(line) } catch { return pipe.destroy() }
      const id = command?.id
      if (!Number.isSafeInteger(id) || id < 1 || Buffer.byteLength(line) > limit) return pipe.destroy()
      dispatch(command).then(value => send({ id, value }))
        .catch(error => send({ id, error: String(error?.message ?? error).slice(0, 2048) }))
    }
  })
  pipe.on('error', () => pipe.destroy())
  pipe.on('close', () => electron.app.exit(1))
  pipe.unref()
  send({ event: 'ready', version: 1 })
}

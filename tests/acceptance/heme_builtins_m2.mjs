#!/usr/bin/env node
// Minimal acceptance test for M2 Node builtins on heme standalone
// (crypto, fs/promises, Buffer, assert, os, child_process, process.env spread).
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { mkdtempSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'

const args = process.argv.slice(2)
const binIdx = args.indexOf('--binary')
const binary = resolve(binIdx >= 0 ? args[binIdx + 1] : args[0])
const workDir = mkdtempSync(join(tmpdir(), 'emoon-heme-builtins-'))

const probe = `
const assert = require('node:assert/strict')
const crypto = require('node:crypto')
const fs = require('node:fs')
const fsp = require('node:fs/promises')
const os = require('node:os')
const path = require('node:path')

;(async () => {
  // crypto.createHash('sha256') NIST vector for "abc"
  const hash = crypto.createHash('sha256').update('abc').digest('hex')
  assert.equal(hash, 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad')

  // crypto.randomBytes + randomUUID
  const rb = crypto.randomBytes(16)
  assert.equal(Buffer.isBuffer(rb), true)
  assert.equal(rb.length, 16)
  assert.match(crypto.randomUUID(), /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/)

  // Buffer round-trips
  const b = Buffer.from('hello-heme', 'utf8')
  assert.equal(Buffer.from(b.toString('base64'), 'base64').toString('utf8'), 'hello-heme')
  assert.equal(Buffer.from(b.toString('hex'), 'hex').toString('utf8'), 'hello-heme')
  assert.equal(Buffer.concat([Buffer.from('ab'), Buffer.from('cd')]).toString('utf8'), 'abcd')

  // process.env spread & os.platform/arch
  const envCopy = { ...process.env }
  assert.equal(envCopy.EMOON_TEST_WORK_DIR, process.env.EMOON_TEST_WORK_DIR)
  assert.ok(os.platform() === 'linux' || os.platform() === 'darwin')
  assert.ok(os.arch() === 'x64' || os.arch() === 'arm64')

  // fs + fs/promises
  const root = process.env.EMOON_TEST_WORK_DIR
  const sub = path.join(root, 'a', 'b')
  await fsp.mkdir(sub, { recursive: true })
  const f1 = path.join(sub, 'one.txt')
  const f2 = path.join(sub, 'two.txt')
  await fsp.writeFile(f1, 'line1\\n')
  fs.appendFileSync(f1, 'line2\\n')
  const st = await fsp.stat(f1)
  assert.equal(st.isFile(), true)
  assert.equal(st.size, 12)
  fs.accessSync(f1, fs.constants.F_OK)
  await fsp.rename(f1, f2)
  assert.equal(fs.existsSync(f1), false)
  assert.equal(await fsp.readFile(f2, 'utf8'), 'line1\\nline2\\n')
  await fsp.rm(path.join(root, 'a'), { recursive: true, force: true })
  assert.equal(fs.existsSync(path.join(root, 'a')), false)

  // M2: global === globalThis, process EventEmitter, hrtime, timer.unref()
  assert.equal(global, globalThis)
  let evCount = 0
  process.on('emoon-test-ev', (v) => { evCount += v })
  process.emit('emoon-test-ev', 3)
  assert.equal(evCount, 3)
  assert.equal(typeof process.hrtime.bigint(), 'bigint')
  const tUnref = setTimeout(() => {}, 60000)
  tUnref.unref()
  assert.equal(tUnref.hasRef(), false)

  // M2: url.parse/format/resolve, querystring, string_decoder, stream, path.parse/format, util, net.isIP
  const url = require('node:url')
  const parsed = url.parse('https://example.com:8080/a/b?x=1&y=two#top', true)
  assert.equal(parsed.protocol, 'https:')
  assert.equal(parsed.hostname, 'example.com')
  assert.equal(parsed.port, '8080')
  assert.equal(parsed.pathname, '/a/b')
  assert.equal(parsed.query.x, '1')
  assert.equal(parsed.query.y, 'two')
  assert.equal(url.resolve('https://example.com/a/b', '../c'), 'https://example.com/c')

  const qs = require('node:querystring')
  assert.equal(qs.stringify({ a: '1', b: 'two' }), 'a=1&b=two')
  assert.equal(qs.parse('a=1&b=two').b, 'two')

  const { StringDecoder } = require('node:string_decoder')
  assert.equal(new StringDecoder('utf8').write(Buffer.from('ok')), 'ok')

  const { PassThrough } = require('node:stream')
  const pt = new PassThrough()
  const chunks = []
  pt.on('data', (c) => chunks.push(String(c)))
  pt.write('abc')
  pt.end()
  assert.equal(chunks.join(''), 'abc')

  const pInfo = path.parse('/tmp/demo/file.txt')
  assert.equal(pInfo.dir, '/tmp/demo')
  assert.equal(pInfo.name, 'file')
  assert.equal(pInfo.ext, '.txt')
  assert.equal(path.format(pInfo), '/tmp/demo/file.txt')

  const util = require('node:util')
  function Base() {}
  Base.prototype.ping = () => 'pong'
  function Sub() {}
  util.inherits(Sub, Base)
  assert.equal(new Sub().ping(), 'pong')

  const net = require('node:net')
  assert.equal(net.isIP('127.0.0.1'), 4)
  assert.equal(net.isIP('::1'), 6)
  assert.equal(net.isIP('not-an-ip'), 0)

  // M2: worker_threads (Electron Fiddle real-trace), async_hooks, diagnostics_channel, stream/promises
  const wt = require('node:worker_threads')
  assert.equal(wt.isMainThread, true)
  assert.equal(wt.threadId, 0)
  assert.equal(wt.parentPort, null)
  wt.setEnvironmentData('k', 'v')
  assert.equal(wt.getEnvironmentData('k'), 'v')
  const mc = new wt.MessageChannel()
  const mcMsg = await new Promise((res) => { mc.port2.on('message', res); mc.port1.postMessage('ping-wt') })
  assert.equal(mcMsg, 'ping-wt')
  mc.port1.close(); mc.port2.close()
  assert.throws(() => new wt.Worker('x.js'))

  const { AsyncLocalStorage } = require('node:async_hooks')
  const als = new AsyncLocalStorage()
  assert.equal(als.run('ctx-1', () => als.getStore()), 'ctx-1')
  assert.equal(als.getStore(), undefined)

  const dc = require('node:diagnostics_channel')
  const ch = dc.channel('emoon:test')
  let dcVal = null
  ch.subscribe((m) => { dcVal = m })
  ch.publish('hello-dc')
  assert.equal(dcVal, 'hello-dc')

  // M2: tls.TLSSocket._handle._parentWrap (Electron Fiddle http2-wrapper real-trace),
  // http.Agent, util.promisify.custom, util.inspect.custom, events.once, fs.mkdtempSync
  const tls = require('node:tls')
  const sock = new tls.TLSSocket(new PassThrough())
  assert.equal(typeof sock._handle._parentWrap.constructor, 'function')
  const http = require('node:http')
  assert.equal(http.globalAgent instanceof http.Agent, true)
  assert.equal(typeof util.promisify.custom, 'symbol')
  assert.equal(typeof util.inspect.custom, 'symbol')
  const customFn = () => {}
  customFn[util.promisify.custom] = async () => 'custom-ok'
  assert.equal(await util.promisify(customFn)(), 'custom-ok')
  const EventEmitter = require('node:events')
  const ee = new EventEmitter()
  setTimeout(() => ee.emit('ping', 7), 0)
  const [evVal] = await EventEmitter.once(ee, 'ping')
  assert.equal(evVal, 7)
  const tmpMk = fs.mkdtempSync(path.join(root, 'mkd-'))
  assert.equal(fs.existsSync(tmpMk), true)
  fs.rmSync(tmpMk, { recursive: true, force: true })

  // M2: original-fs / original-fs/promises (Electron @electron/asar real-trace)
  const origFs = require('original-fs')
  const origFsp = require('original-fs/promises')
  assert.equal(origFs, fs)
  assert.equal(origFsp, fsp)

  // M2: CJS bundle containing literal import/export strings must NOT be corrupted by ESM transform,
  // and upward node_modules package.json main resolution must work.
  const appDir = path.join(root, 'cjs-pkg-test')
  const pkgLib = path.join(appDir, 'node_modules', 'demo-pkg', 'lib')
  await fsp.mkdir(pkgLib, { recursive: true })
  await fsp.writeFile(path.join(appDir, 'package.json'), JSON.stringify({ name: 'cjs-app' }))
  await fsp.writeFile(path.join(appDir, 'node_modules', 'demo-pkg', 'package.json'), JSON.stringify({ name: 'demo-pkg', main: 'lib/entry.js' }))
  await fsp.writeFile(path.join(pkgLib, 'entry.js'), 'module.exports = { answer: 42 };\\n')
  await fsp.writeFile(
    path.join(appDir, 'index.js'),
    'const dp = require("demo-pkg");\\n' +
    'const tmpl = ' + JSON.stringify('line1\\nimport foo from "nonexistent"\\nexport default 1') + ';\\n' +
    'module.exports = { answer: dp.answer, hasImport: tmpl.includes("import foo") };\\n'
  )
  const loaded = require(path.join(appDir, 'index.js'))
  assert.equal(loaded.answer, 42)
  assert.equal(loaded.hasImport, true)

  // M2 review P1/P2 regressions: require.cache plain object, Stream.pipeline error+return,
  // async Transform/Writable end ordering, fs.createWriteStream error propagation, events.default
  assert.equal(EventEmitter.default, EventEmitter)
  const resolvedIdx = require.resolve(path.join(appDir, 'index.js'))
  assert.equal(require.cache instanceof Map, false)
  assert.equal(require.cache[resolvedIdx].exports, loaded)
  delete require.cache[resolvedIdx]
  assert.equal(Object.prototype.hasOwnProperty.call(require.cache, resolvedIdx), false)

  const stream = require('node:stream')
  const asyncChunks = []
  const asyncTx = new stream.Transform({
    transform(chunk, _enc, cb) {
      setTimeout(() => cb(null, String(chunk).toUpperCase()), 5)
    },
  })
  asyncTx.on('data', (c) => asyncChunks.push(String(c)))
  await new Promise((res, rej) => {
    asyncTx.on('error', rej)
    asyncTx.write('hi')
    asyncTx.end((e) => (e ? rej(e) : res()))
  })
  assert.equal(asyncChunks.join(''), 'HI')

  const srcErr = new stream.Readable()
  const dstSink = new stream.PassThrough()
  let dstClosed = false
  dstSink.on('close', () => { dstClosed = true })
  let pipeErr = null
  const pipeRet = stream.pipeline(srcErr, dstSink, (e) => { pipeErr = e })
  assert.equal(pipeRet, dstSink)
  srcErr.destroy(new Error('boom-upstream'))
  assert.ok(pipeErr && pipeErr.message === 'boom-upstream')
  assert.equal(dstClosed, true)

  const badWs = fs.createWriteStream(path.join(root, 'no-such-dir', 'x.txt'))
  let wsEndErr = null
  let wsClosed = false
  badWs.on('error', () => {})
  badWs.on('close', () => { wsClosed = true })
  badWs.end('data', (e) => { wsEndErr = e })
  assert.ok(wsEndErr instanceof Error)
  assert.equal(wsClosed, true)

  // Calling end(cb) again on already-finished Writable must invoke cb
  let secondEndCalled = false
  badWs.end(() => { secondEndCalled = true })
  assert.equal(secondEndCalled, true)

  // Throwing module must NOT poison require.cache
  const badModPath = path.join(appDir, 'throws.js')
  await fsp.writeFile(badModPath, 'exports.partial = 1; throw new Error("init-fail");\\n')
  assert.throws(() => require(badModPath))
  assert.equal(Object.prototype.hasOwnProperty.call(require.cache, badModPath), false)
  assert.throws(() => require(badModPath))

  // Stream.pipeline with empty stream list invokes callback and cleans error listeners on success
  let emptyPipeCalled = false
  stream.pipeline((e) => { emptyPipeCalled = !e })
  assert.equal(emptyPipeCalled, true)
  const closeStream = new stream.Readable()
  let finishedOnClose = false
  stream.finished(closeStream, () => { finishedOnClose = true })
  closeStream.destroy()
  assert.equal(finishedOnClose, true)

  // M2: AbortController / AbortSignal (Electron ClientRequest real-trace)
  const ac = new AbortController()
  assert.equal(ac.signal.aborted, false)
  let abortEventCount = 0
  ac.signal.addEventListener('abort', () => { abortEventCount++ })
  ac.abort(new Error('cancelled'))
  ac.abort(new Error('second-ignored'))
  assert.equal(ac.signal.aborted, true)
  assert.equal(abortEventCount, 1)
  assert.equal(ac.signal.reason.message, 'cancelled')
  assert.throws(() => ac.signal.throwIfAborted())
  const preAborted = AbortSignal.abort('already')
  assert.equal(preAborted.aborted, true)
  assert.equal(preAborted.reason, 'already')

  process.stdout.write(JSON.stringify({ ok: true, platform: os.platform(), arch: os.arch() }) + '\\n')
})().catch((e) => {
  process.stderr.write(String(e && e.stack ? e.stack : e) + '\\n')
  process.exit(1)
})
`

try {
  const r = spawnSync(binary, ['-e', probe], {
    env: {
      PATH: '/nonexistent',
      ELECTRON_RUN_AS_NODE: '1',
      EMOON_TEST_WORK_DIR: workDir,
    },
    encoding: 'utf8',
    timeout: 15000,
  })
  assert.ifError(r.error)
  assert.equal(r.status, 0, `stderr:\n${r.stderr}\nstdout:\n${r.stdout}`)
  const out = JSON.parse(r.stdout.trim())
  assert.equal(out.ok, true)
  console.log('heme_builtins_m2 PASS:', out.platform, out.arch)
} finally {
  rmSync(workDir, { recursive: true, force: true })
}

// Opt-in native regression. Use an unpackaged, locally built runtime. No
// user project is launched. The supplied dependency root contributes only
// its pinned Playwright package.
import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { execFileSync, spawnSync } from 'node:child_process'
import { closeSync, existsSync, mkdirSync, openSync, readFileSync, realpathSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { pathToFileURL } from 'node:url'
import { PNG } from 'pngjs'
import { until, withDisplay } from '../x11.mjs'
import { launch } from '../e2e/driver.mjs'

const { EMOON_BIN, EMOON_PAIR_PW_ROOT, EMOON_PAIR_LIB_DIR, EMOON_PAIR_BIN_DIR, EMOON_PAIR_SETUP, EMOON_PAIR_STANDALONE_CORE } = process.env
if (!EMOON_BIN || !EMOON_PAIR_PW_ROOT) throw Error('Set EMOON_BIN and EMOON_PAIR_PW_ROOT')
const bin = realpathSync(EMOON_BIN)
const root = realpathSync(EMOON_PAIR_PW_ROOT)
const config = { locale: 'C.UTF-8', steps: [{ size: [800, 600] }] }

await withDisplay(config, EMOON_PAIR_LIB_DIR, async ({ home, env }) => {
  if (EMOON_PAIR_BIN_DIR) env.PATH = realpathSync(EMOON_PAIR_BIN_DIR) + ':' + env.PATH
  if (EMOON_PAIR_SETUP) {
    const { setup } = await import(pathToFileURL(realpathSync(EMOON_PAIR_SETUP)))
    await setup({ home, env, app: root })
  }
  const dir = join(home, 'fixture')
  mkdirSync(dir)
  const driver = ['--test-driver', join(dir, 'must-not-load.cjs')]
  const application = ['--app-dir', dir]
  for (const [args, extra, message] of [
    [driver, {}, /requires an unpackaged/],
    [[...application, ...driver], { EMOON_PACKAGED_APP_DIR: dir }, /requires an unpackaged/],
    [[...application, ...driver, '--self-test'], {}, /requires an unpackaged/],
    [[...application, '--test-driver', 'relative.cjs'], {}, /requires an absolute/],
  ]) {
    const result = spawnSync(bin, args, { env: { ...env, ...extra }, encoding: 'utf8', timeout: 5000 })
    assert.equal(result.status, 1)
    assert.match(result.stdout, message)
  }
  // The driver module body must never execute without a connected local FD3.
  const marker = join(dir, 'driver-loaded')
  writeFileSync(join(dir, 'must-not-load.cjs'), "require('node:fs').writeFileSync(" + JSON.stringify(marker) + ", 'bad')")
  const regularFd = openSync(join(dir, 'not-a-socket'), 'w')
  try {
    for (const stdio of [['ignore','pipe','pipe'], ['ignore','pipe','pipe',regularFd]]) {
      const result = spawnSync(bin, [...application, ...driver], { env, stdio, encoding: 'utf8', timeout: 5000 })
      assert.equal(result.status, 1)
      assert.match(result.stdout, /requires a connected local FD3/)
      assert.equal(existsSync(marker), false)
    }
  } finally { closeSync(regularFd) }
  const write = (name, contents) => writeFileSync(join(dir, name), contents)
  write('package.json', JSON.stringify({ name: 'pair-fixture', version: '1.0.0', main: 'main.cjs' }))
  write('main.cjs', [
    "const { app, BrowserWindow, ipcMain, session } = require('electron')",
    "const { join } = require('node:path')",
    "const { writeFileSync } = require('node:fs')",
    "app.whenReady().then(async () => {",
    "  session.defaultSession.registerPreloadScript({ type: 'frame', filePath: join(__dirname, 'first.cjs') })",
    "  ipcMain.handle('save', (event, text) => {",
    "    writeFileSync(join(app.getPath('userData'), 'note.txt'), text)",
    "    return text.length",
    "  })",
    "  for (const name of ['first', 'second']) {",
    "    const win = new BrowserWindow({ title: 'Sample', width: 500, height: 320,",
    "      webPreferences: { preload: join(__dirname, 'window.cjs'), sandbox: true, contextIsolation: true } })",
    "    await win.loadFile('page.html', { query: { x: 'a b' }, hash: name })",
    "  }",
    "})",
  ].join('\n'))
  write('first.cjs', "globalThis.boot = process.sandboxed && process.contextIsolated && process.type === 'renderer'")
  write('window.cjs', [
    "const { contextBridge, ipcRenderer } = require('electron')",
    "contextBridge.exposeInMainWorld('bridge', { boot: globalThis.boot,",
    "  save: text => ipcRenderer.invoke('save', text) })",
  ].join('\n'))
  write('page.html', '<html><body><input placeholder="Note"><script type="module" src="./page.js"></script></body></html>')
  write('page.js', [
    "import { a } from './a.js'",
    "import('./b.mjs').then(({ b }) => { document.title = a + b; window.moduleURL = import.meta.url })",
  ].join('\n'))
  write('a.js', "export const a = 'ready'")
  write('b.mjs', "export const b = '!'")
  const app = await launch(bin, { cwd: root, args: [dir, '--probe'], env, standaloneCore: EMOON_PAIR_STANDALONE_CORE === '1' })
  try {
    await until('two windows', 20000, () => app.windows().length === 2)
    const [first, second] = app.windows()
    for (const page of [first, second]) {
      await page.waitForLoadState()
      await page.waitForFunction(() => document.title === 'ready!')
      assert.equal(await page.evaluate(() => window.bridge.boot), true)
      assert.equal(await page.evaluate(() => new URL(window.moduleURL).pathname.endsWith('/fixture/page.js')), true)
      assert.deepEqual(await page.evaluate(() => [typeof require, typeof process, typeof __emoonTestDriver]),
        ['undefined', 'undefined', 'undefined'])
    }
    assert.equal(await app.evaluate(() => process.argv.at(-1)), '--probe')
    assert.equal(await first.evaluate(() => location.search), '?x=a+b')
    assert.equal(await first.evaluate(() => location.hash), '#first')
    assert.equal(await second.evaluate(() => location.hash), '#second')
    const ids = await Promise.all([first.transport.xid(first), second.transport.xid(second)])
    assert.notEqual(ids[0], ids[1])
    const stack = () => execFileSync('xwininfo', ['-root', '-tree'], { encoding: 'utf8', env, stdio: 'pipe' })
    const order = () => {
      const windows = stack().split('\n').map(s => s.trim().split(/\s+/)[0])
      const indices = ids.map(id => windows.indexOf('0x' + Number(id).toString(16)))
      assert.ok(indices.every(i => i >= 0))
      return indices[0] < indices[1]
    }
    await (await app.browserWindow(second)).evaluate(win => win.moveTop())
    assert.equal(order(), false)
    await (await app.browserWindow(first)).evaluate(win => win.moveTop())
    assert.equal(order(), true)
    const note = first.getByPlaceholder('Note')
    await note.fill('initial')
    await note.press('Control+a')
    await first.keyboard.type('abc')
    await first.waitForFunction(() => document.querySelector('input').value === 'abc')
    await first.keyboard.press('Shift+ArrowLeft')
    try {
      await first.waitForFunction(() => {
        const input = document.querySelector('input')
        return input.selectionStart === 2 && input.selectionEnd === 3 && input.selectionDirection === 'backward'
      }, undefined, { timeout: 5000 })
    } catch (err) {
      const state = await first.evaluate(() => {
        const input = document.querySelector('input')
        return { value: input.value, start: input.selectionStart, end: input.selectionEnd, direction: input.selectionDirection, active: document.activeElement?.getAttribute('placeholder') ?? null }
      })
      throw new Error('Shift+ArrowLeft did not extend the selection before text input: ' + JSON.stringify(state) + ' (' + err.message + ')')
    }
    await first.keyboard.insertText('d')
    await first.waitForFunction(() => document.querySelector('input').value === 'abd')
    assert.equal(await second.getByPlaceholder('Note').inputValue(), '')
    const saved = await first.evaluate(() => window.bridge.save(document.querySelector('input').value))
    assert.equal(saved, 3)
    assert.equal(readFileSync(join(env.EMOON_USER_DATA_DIR, 'note.txt'), 'utf8'), 'abd')
    const digest = await first.evaluate(async () => {
      const input = new TextEncoder().encode('!abc?').subarray(1, 4)
      return Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256', input)))
    })
    assert.deepEqual(digest, [...createHash('sha256').update('abc').digest()])
    const png = PNG.sync.read(await first.screenshot())
    assert.deepEqual([png.width, png.height], [500, 320])
    await second.close()
    assert.deepEqual(app.windows(), [first])
  } finally { await app.close() }
})
console.log('Native paired-test transport, two windows, input, IPC and file roundtrip passed')

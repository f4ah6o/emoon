// Optional, independent measurements on trusted synthetic fixture content.
// A passing upstream assertion says nothing about pixel or rectangle parity.
import { mkdirSync, writeFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { join } from 'node:path'
import { setTimeout as delay } from 'node:timers/promises'
import { PNG } from 'pngjs'
import { until } from '../x11.mjs'
import { launch } from './driver.mjs'
import { playwrightAt } from './injected.mjs'
import { sha256 } from './results.mjs'

export function pixels(left, right) {
  const { width, height } = left
  if (width !== right.width || height !== right.height) return { sameSize: false, exact: false }
  let changed = 0
  let max = 0
  let sum = 0
  for (let i = 0; i < width * height * 4; i += 4) {
    let different = false
    for (let c = 0; c < 4; c++) {
      const d = Math.abs(left.data[i+c] - right.data[i+c])
      if (d) different = true
      if (c < 3) { max = Math.max(max, d); sum += d }
    }
    if (different) changed++
  }
  return { sameSize: true, exact: changed === 0, total: width * height, changed, maxRGB: max,
    meanAbsoluteRGB: sum / (3 * width * height) }
}

// Run identical code for both engines. Keep text, URLs, file names and
// form values inside the disposable profile, except for their digests.
async function readDOM(page, selectors) {
  const items = await page.evaluate(selectors => selectors.map(selector => {
    const nodes = document.querySelectorAll(selector)
    if (nodes.length !== 1) return { count: nodes.length }
    const e = nodes[0]
    const r = e.getBoundingClientRect()
    return {
      count: 1, rect: [r.x, r.y, r.width, r.height],
      scroll: [e.scrollLeft, e.scrollTop, e.scrollWidth, e.scrollHeight, e.clientWidth, e.clientHeight],
      text: e.textContent ?? '', value: typeof e.value === 'string' ? e.value : '',
    }
  }), selectors)
  return items.map(({ count, rect, scroll, text, value }) => {
    if (count !== 1) return { count }
    if (![...rect, ...scroll].every(Number.isFinite)) throw Error('Missing DOM measurement')
    return { count, rect, scroll, text: sha256(text), value: sha256(value) }
  })
}

function monitor() {
  const counts = { bytes: 0, ipcRequests: 0, ipcReplies: 0, ipcNotifications: 0, handlerErrors: 0 }
  let rest = ''
  function log(chunk) {
    counts.bytes += Buffer.byteLength(chunk)
    const lines = (rest + chunk).split('\n')
    rest = lines.pop().slice(-4096)
    for (const line of lines) {
      if (line.startsWith('emoon: ipc stage ')) counts.ipcRequests++
      if (line.startsWith('emoon: ipc reply ')) counts.ipcReplies++
      if (line.startsWith('emoon: ipc notify-delivered ')) counts.ipcNotifications++
      if (line.startsWith('emoon: ipc main-handler-done ') && line.includes(' ok=false')) counts.handlerErrors++
    }
  }
  return { log, counts }
}

async function measure(opts, side, run, desktop, save) {
  const { env, home, x, geometry, focus, frame } = desktop
  const config = opts.fixture.capture
  const ref = side === 'reference'
  const { log, counts } = monitor()
  if (!ref) env.EMOON_IPC_DIAGNOSTICS = '1'
  const args = [opts.app, ...config.args.map(value => value === '$USERDATA' ? join(home, 'userdata') : value)]
  const options = { cwd: opts.app, args, env, timeout: 30000 }
  // Resolve before the clock starts, just as the upstream helpers do.
  const electron = playwrightAt(opts.app).runner('playwright')._electron
  options.executablePath = createRequire(join(opts.app, 'package.json'))('electron')
  const started = performance.now()
  const elapsed = () => Math.round(performance.now() - started)
  const app = ref ? await electron.launch(options) : await launch(opts.bin, options, log)
  const times = { launchMs: elapsed() }
  const frames = []
  try {
    const page = await app.firstWindow({ timeout: 30000 })
    times.windowMs = elapsed()
    await page.waitForLoadState('domcontentloaded', { timeout: 30000 })
    times.domMs = elapsed()
    for (const [index, view] of config.views.entries()) {
      for (const action of view.actions ?? []) {
        const target = page.locator(action.selector)
        if (action.op === 'fill') await target.fill(action.text)
        else if (action.op === 'click') await target.click()
        else if (action.op === 'press') await target.press(action.key)
        else throw Error('Unknown capture operation')
      }
      await page.locator(view.ready).waitFor({ state: 'visible', timeout: 30000 })
      if (!index) times.readyMs = elapsed()
      const handle = await app.browserWindow(page)
      const size = await handle.evaluate(win => {
        const { width, height } = win.getBounds()
        return [width, height]
      })
      // Linux x64 BrowserWindow returns an X11 handle. Resolve the same
      // logical window in emoon from the host binding, never its title.
      const id = ref
        ? String(await handle.evaluate(win => win.getNativeWindowHandle().readUInt32LE(0)))
        : await page.transport.xid(page)
      await handle.dispose?.()
      await until('visible native window', 5000, () =>
        x('search', '--onlyvisible', '--pid', app.process().pid).split('\n').includes(id) &&
        geometry(id).every((n, i) => n === size[i]))
      focus(id)
      await delay(300)
      const dom = await readDOM(page, view.selectors)
      const shot = frame(id, { size, masks: [] })
      const bytes = PNG.sync.write(shot)
      const file = side + '-' + run + '-' + (index + 1) + '.png'
      save(file, bytes)
      const title = sha256(await page.title())
      frames.push({ file, size, dom, title, windows: app.windows().length,
        rgba: sha256(shot.data), png: sha256(bytes), captureMs: elapsed(), shot })
    }
  } finally {
    // Some upstream fixtures explicitly terminate the process to avoid
    // unsaved-document prompts. Use that policy for both sides, and only
    // in this independent visual probe.
    if (config.shutdown === 'exit') await app.evaluate(({ app }) => app.exit(0)).catch(() => {})
    await app.close()
    times.closedMs = elapsed()
  }
  return { times, ...(ref ? {} : { diagnostics: counts }), frames }
}

export async function capture(opts, meta, display) {
  const target = join(opts.out, 'capture')
  mkdirSync(target, { mode: 0o700 })
  const save = (file, data) => writeFileSync(join(target, file), data, { mode: 0o600 })
  const result = {
    schema: 1, metadata: meta, method: 'Xwd, RGBA equality, no masks', settleMs: 300,
    shutdown: opts.fixture.capture.shutdown ?? 'close',
    runs: [], status: 'NOT RUN',
  }
  for (let run = 1; run <= opts.repeat; run++) {
    const pair = {}
    for (const side of ['reference', 'candidate']) {
      console.log('[%d/%d] capture %s', run, opts.repeat, side)
      try {
        pair[side] = await display(opts, desktop => measure(opts, side, run, desktop, save))
      } catch (e) {
        const message = String(e.message)
        pair[side] = { frames: [], error: message.includes('[PAIR_UNSUPPORTED]') ? 'UNSUPPORTED' : 'INFRA' }
        console.error('Capture failed on %s: %s', side, message.slice(0, 160))
      }
    }
    const { reference, candidate } = pair
    pair.views = reference.frames.map((a, i) => {
      const b = candidate.frames[i]
      if (!b) return { status: 'INFRA' }
      const pixel = pixels(a.shot, b.shot)
      const dom = a.dom.every((item, n) => item.count === 1 && JSON.stringify(item) === JSON.stringify(b.dom[n]))
      const exact = pixel.exact && dom && a.title === b.title && a.windows === b.windows
      return { status: exact ? 'PASS' : 'DIFF', pixel, dom, title: a.title === b.title, windows: a.windows === b.windows }
    })
    for (const f of [...reference.frames, ...candidate.frames]) delete f.shot
    result.runs.push(pair)
    const statuses = result.runs.flatMap(p => [p.reference.error, p.candidate.error, ...p.views.map(v => v.status)])
    result.status = ['INFRA', 'UNSUPPORTED', 'DIFF', 'PASS'].find(status => statuses.includes(status)) ?? 'INFRA'
    result.stability = Object.fromEntries(['reference', 'candidate'].map(side => [side,
      opts.fixture.capture.views.map((_, i) => {
        const hashes = result.runs.map(p => p[side].frames[i]?.rgba)
        return hashes.length < 2 || hashes.includes(undefined) ? null : new Set(hashes).size === 1
      }),
    ]))
    if (result.status === 'PASS' && Object.values(result.stability).flat().includes(false)) result.status = 'FLAKY'
    save('result.json', JSON.stringify(result, null, 2) + '\n')
  }
  console.log('Capture %s', result.status)
  return result.status === 'PASS' ? 0 : ['DIFF', 'FLAKY'].includes(result.status) ? 1 : 2
}

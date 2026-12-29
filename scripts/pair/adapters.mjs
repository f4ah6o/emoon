import { spawn } from 'node:child_process'
import { setTimeout as delay } from 'node:timers/promises'
import { _electron } from 'playwright-core'
import { selectBoxes, traceConfig, requestsFor } from './scenario.mjs'
import { stopGroup, until } from './x11.mjs'

export const equalPair = (a, b) => a?.[0] === b[0] && a?.[1] === b[1]
export const prefix = 'emoon: frame '

// Decode chunks incrementally. Ignore all application output, including partial
// layout logs from other diagnostics. Never return an earlier frame as fresh.
export function frameReader() {
  const frames = new Map()
  let tail = '',
    failure
  function feed(chunk) {
    if (failure) return
    try {
      const lines = (tail + chunk).split('\n')
      tail = lines.pop()
      if (tail.length > 8 << 20) throw Error('Oversize emoon output line')
      for (const line of lines) {
        if (!line.startsWith(prefix)) continue
        const f = JSON.parse(line.slice(prefix.length))
        const previous = frames.get(f.window)
        // Older binaries do not advertise click acknowledgements. Once
        // advertised, the counter must remain present and monotonic.
        if (f.clicks !== undefined || f.lastClick !== undefined || previous?.clicks !== undefined) {
          if (!Number.isSafeInteger(f.clicks) || f.clicks < (previous?.clicks ?? 0) ||
              (f.clicks === 0 ? f.lastClick !== null :
                !Array.isArray(f.lastClick) || f.lastClick.length !== 2 || !f.lastClick.every(Number.isFinite)) ||
              (previous?.clicks === f.clicks && f.clicks > 0 && !equalPair(f.lastClick, previous.lastClick)))
            throw Error('Malformed or out-of-order emoon click frame')
        }
        if (
          f.version !== 1 ||
          typeof f.window !== 'string' ||
          !/^[1-9]\d*$/.test(f.window) ||
          !Number.isSafeInteger(f.serial) ||
          f.serial <= (frames.get(f.window)?.serial ?? 0) ||
          !Number.isSafeInteger(f.wheels) ||
          f.wheels < (frames.get(f.window)?.wheels ?? 0) ||
          ![f.viewport, f.scroll].every((p) => Array.isArray(p) && p.length === 2 && p.every(Number.isFinite)) ||
          !Array.isArray(f.boxes)
        )
          throw Error('Malformed or out-of-order emoon frame')
        frames.set(f.window, f)
      }
    } catch (e) {
      failure = e instanceof SyntaxError ? Error('Invalid frame JSON') : e
    }
  }
  return {
    feed,
    get() {
      if (failure) throw failure
      return frames
    },
  }
}

export async function withEmoon({ bin, app, s, d, onStderr }, run) {
  const reader = frameReader(),
    selected = new Map()
  const child = spawn('stdbuf', ['-oL', '-eL', bin, '--app-dir', app], {
    cwd: d.home,
    env: { ...d.env, EMOON_TEST_FRAMES: traceConfig(s) },
    detached: true,
    stdio: ['ignore', 'pipe', onStderr ? 'pipe' : 'ignore'],
  })
  let failure
  child.on('error', (e) => {
    failure = e
  })
  child.stdout.setEncoding('utf8')
  child.stdout.on('data', reader.feed)
  if (onStderr) {
    child.stderr.setEncoding('utf8')
    child.stderr.on('data', onStderr)
  }
  function live() {
    if (failure) throw failure
    if (child.exitCode !== null || child.signalCode)
      throw Error('emoon exited (' + (child.exitCode ?? child.signalCode) + ')')
    return reader.get()
  }
  async function open(step, timeout) {
    const id = await until(
      'emoon window ' + step.window + ' ' + step.size.join('x') + ' (check EMOON_TEST_FRAMES support)',
      timeout,
      () => {
        const frames = live()
        const current = selected.get(step.window)
        const hits = [...frames.values()].filter(
          (f) =>
            equalPair(f.viewport, step.size) &&
            (current ? f.window === current : ![...selected.values()].includes(f.window)),
        )
        if (!hits.length) return
        if (hits.length > 1) throw Error('Ambiguous emoon surfaces at ' + step.size.join('x'))
        const xid = d.find(child.pid, step.size)
        if (!xid) return
        selected.set(step.window, hits[0].window)
        return xid
      },
    )
    const sample = async () => {
      const f = live().get(selected.get(step.window))
      if (!f || !equalPair(f.viewport, step.size)) return
      const scrollers = {}
      const result = selectBoxes(f.boxes, s.probes, step.observe, (key, row) => {
        if (!('offsets' in row || 'client' in row || 'extent' in row)) return
        if (![row.offsets, row.client, row.extent].every(
          (v) => Array.isArray(v) && v.length === 2 && v.every(Number.isFinite),
        )) throw Error('Malformed emoon scroll metrics for ' + key)
        scrollers[key] = { offset: row.offsets, client: row.client, extent: row.extent }
      })
      return {
        window: f.window,
        scroll: f.scroll,
        wheels: f.wheels,
        lastWheel: f.lastWheel,
        ...(f.clicks === undefined ? {} : { clicks: f.clicks, lastClick: f.lastClick }),
        ...(f.scrollMetrics || Object.keys(scrollers).length ? { scrollers } : {}),
        ...result,
      }
    }
    return { id, sample }
  }
  try {
    return await run({ open })
  } finally {
    await stopGroup(child)
  }
}

// Passive wheel accounting. No synthetic events, scrollTo, CSS or DOM edits.
// Only requested rectangles and explicitly requested label text cross the wire.
function observeDocument() {
  const data = { wheels: 0, lastWheel: null }
  window.addEventListener(
    'wheel',
    (e) => {
      data.wheels++
      data.lastWheel = [e.clientX, e.clientY, e.deltaX, e.deltaY]
    },
    { capture: true, passive: true },
  )
  return data
}

function domSample(data, requests) {
  const rows = []
  for (const p of requests) {
    let candidates
    if (p.id === '@editor') candidates = document.querySelectorAll('[contenteditable="true"]')
    else if (p.id.startsWith('@testid:'))
      candidates = document.querySelectorAll('[data-testid="' + CSS.escape(p.id.slice(8)) + '"]')
    else if (p.id.startsWith('@tag:')) candidates = document.getElementsByTagName(p.id.slice(5))
    else if (p.id.startsWith('@class:')) {
      const suffix = p.id.slice(7)
      candidates = [...document.querySelectorAll('[class]')].filter((e) =>
        [...e.classList].some((c) => c.endsWith(suffix)),
      )
    } else {
      candidates = document.querySelectorAll(
        '#' + CSS.escape(p.id) + ',[data-vrt-probe="' + CSS.escape(p.id) + '"]',
      )
    }
    for (const e of candidates) {
      if (!e.checkVisibility({ opacityProperty: true, visibilityProperty: true })) continue
      const { x, y, width, height } = e.getBoundingClientRect()
      if (width <= 0 || height <= 0) continue
      const style = getComputedStyle(e)
      rows.push({
        port: [style.overflowX, style.overflowY].some((v) => ['scroll', 'auto', 'hidden'].includes(v)),
        id: p.id,
        x,
        y,
        width,
        height,
        ...(p.text ? { text: e.textContent } : {}),
        offsets: [e.scrollLeft, e.scrollTop],
        extent: [e.scrollWidth, e.scrollHeight],
        client: [e.clientWidth, e.clientHeight],
      })
    }
  }
  return {
    viewport: [innerWidth, innerHeight],
    scroll: [scrollX, scrollY],
    wheels: data.wheels,
    lastWheel: data.lastWheel,
    ready: document.readyState === 'complete' && document.fonts.status === 'loaded',
    rows,
  }
}

export async function withElectron({ bin, app, s, d }, run) {
  const electron = await _electron.launch({
    executablePath: bin,
    cwd: d.home,
    env: d.env,
    args: ['--disable-gpu', '--force-device-scale-factor=1', '--ozone-platform=x11', app],
    timeout: s.settle.timeoutMs,
  })
  const selected = new Map()
  async function open(step, timeout) {
    const key = step.window
    let entry = selected.get(key)
    if (!entry || entry.page.isClosed()) {
      const filter = s.windows[key].urlIncludes
      const page = await until('Electron window ' + key, timeout, async () => {
        const matches = []
        for (const pg of electron.windows()) {
          if (pg.isClosed() || pg.url() === 'about:blank' || (filter && !pg.url().includes(filter))) continue
          const handle = await electron.browserWindow(pg)
          if (await handle.evaluate((w) => w.isVisible())) matches.push(pg)
        }
        if (matches.length > 1) throw Error('Ambiguous Electron windows for ' + key + ' (set urlIncludes)')
        return matches[0]
      })
      const win = await electron.browserWindow(page)
      const id = await win.evaluate((w, size) => {
        w.setMenuBarVisibility(false)
        w.setContentSize(...size)
        w.setPosition(0, 0)
        return w.getNativeWindowHandle().readUInt32LE()
      }, step.size)
      entry = { page, id, listener: null }
      page.on('framenavigated', (frame) => {
        if (frame === page.mainFrame()) entry.listener = null
      })
      selected.set(key, entry)
    }
    const requests = requestsFor(s.probes, step.observe)
    const sample = async () => {
      const page = entry.page
      if (page.isClosed()) throw Error('Electron window closed')
      try {
        entry.listener ??= await page.evaluateHandle(observeDocument)
        const f = await entry.listener.evaluate(domSample, requests)
        if (!f.ready || !equalPair(f.viewport, step.size)) return
        const scrollers = {}
        const result = selectBoxes(f.rows, s.probes, step.observe, (k, row) => {
          if (row.port || row.extent.some((v, i) => v > row.client[i])) {
            scrollers[k] = { offset: row.offsets, client: row.client, extent: row.extent }
          }
        })
        return { window: key, wheels: f.wheels, lastWheel: f.lastWheel, scroll: f.scroll, scrollers, ...result }
      } catch (e) {
        if (/context was destroyed|navigation|disposed/i.test(e.message)) {
          entry.listener = null
          return
        }
        throw e
      }
    }
    return { id: entry.id, sample }
  }
  try {
    return await run({ open })
  } finally {
    const child = electron.process()
    // A before-quit dialog in an arbitrary app must not hang the suite.
    let timer
    try {
      await Promise.race([
        electron.close().catch(() => {}),
        new Promise((resolve) => {
          timer = setTimeout(resolve, 2500)
        }),
      ])
    } finally {
      clearTimeout(timer)
      if (child.exitCode === null && !child.signalCode) {
        child.kill('SIGKILL')
        await delay(100)
      }
    }
  }
}

import { _electron } from 'playwright'
import { createHash } from 'node:crypto'
import { createInterface } from 'node:readline'
import { mkdirSync, readFileSync, readdirSync, readlinkSync, statSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { performance } from 'node:perf_hooks'
import { setTimeout as delay } from 'node:timers/promises'
import { fixture, listen } from './d05-model.mjs'
import { createKeyDiagnostics, diffPixels, hasDisplayDelta } from './d05-diag.mjs'
import { evaluateQuitOutcome, parseChildExitLine, verifyHostChildLifecycle, verifyHostChildSnapshot } from './d05-host-child.mjs'
import { verifyIsolation } from './d05-isolation.mjs'
import { frame, prepare, until, withDisplay } from './desktop.mjs'

const {
  DSH_ROOT: root,
  VRT_ELECTRON_BIN: electronBin,
  EMOON_BIN: bin,
  EMOON_PACKED_MODE,
  EMOON_EXPECT_HOST_HELPER_SHA256: expectHostSha,
  EMOON_EXPECT_HOST_FLAG: expectHostFlag,
  D05_RESULT_DIR: resultDir,
} = process.env
const packedMode = EMOON_PACKED_MODE === '1'
const app = root ? join(root, 'apps/desktop') : ''
const width = 1280, height = 820

// Only inside the private PID namespace. Count live descendants even if reparented.
function live() {
  return readdirSync('/proc').filter(pid => {
    if (!/^[0-9]+$/.test(pid)) return false
    try {
      return !/^State:\s+Z/m.test(readFileSync(`/proc/${pid}/status`, 'utf8'))
    } catch (e) { if (e.code !== 'ENOENT') throw e; return false }
  })
}

// Sample aggregate VmRSS (kB) across all non-baseline live processes in the private PID namespace.
function sampleTreeRssKb(baseline) {
  let totalKb = 0
  let processCount = 0
  for (const pid of live()) {
    if (baseline.has(pid)) continue
    try {
      const status = readFileSync(`/proc/${pid}/status`, 'utf8')
      const m = /^VmRSS:\s+(\d+)\s+kB/m.exec(status)
      if (m) {
        totalKb += Number(m[1])
        processCount += 1
      }
    } catch (e) {
      if (e.code !== 'ENOENT' && e.code !== 'ESRCH') throw e
    }
  }
  return { totalKb, processCount }
}

// Hash the live file/inode directly (never cache by path string alone) so
// replacing a binary at the same path between initial launch and restart is caught.
function sha256LiveFile(path) {
  return createHash('sha256').update(readFileSync(path)).digest('hex')
}

function inspectHostChild(phase, engine, expectedParentPid = null) {
  if (engine === 'Electron') return null
  const pids = live()
  const candidates = []
  for (const pid of pids) {
    try {
      const cmdline = readFileSync(`/proc/${pid}/cmdline`, 'utf8').split('\0').filter(Boolean)
      const status = readFileSync(`/proc/${pid}/status`, 'utf8')
      const ppidMatch = /^PPid:\s+(\d+)/m.exec(status)
      const ppid = ppidMatch ? Number(ppidMatch[1]) : -1
      const exe = readlinkSync(`/proc/${pid}/exe`)
      const exeSha256 = sha256LiveFile(`/proc/${pid}/exe`)
      const parentExe = ppid > 0 ? readlinkSync(`/proc/${ppid}/exe`) : ''
      const parentSha256 = parentExe ? sha256LiveFile(`/proc/${ppid}/exe`) : ''
      candidates.push({
        pid: Number(pid),
        ppid,
        exe,
        exeSha256,
        parentExe,
        parentSha256,
        cmdline,
      })
    } catch (e) {
      if (e.code === 'ENOENT' || e.code === 'ESRCH') continue
      throw e
    }
  }
  const expectedParentSha256 = bin ? sha256LiveFile(bin) : ''
  const proof = verifyHostChildSnapshot({
    phase,
    hostRuntimeMode: expectHostSha ? 'node-mbt' : 'libnode',
    expectedParentPid,
    expectedParentSha256,
    expectedHostSha256: expectHostSha ?? '',
    expectedHostFlag: expectHostFlag ?? '',
    candidates,
  })
  console.log('D05_HOST_PROOF', engine, JSON.stringify(proof))
  return proof
}

async function reference({ env, run }, step) {
  const electron = await _electron.launch({ executablePath: electronBin, chromiumSandbox: true, env, cwd: env.HOME,
    args: ['--disable-gpu', '--force-device-scale-factor=1', '--ozone-platform=x11', app], timeout: 45000 })
  const proc = electron.process()
  const procStderr = []
  proc.stderr?.on('data', chunk => {
    procStderr.push(String(chunk))
    while (procStderr.join('').length > 4096 && procStderr.length > 1) procStderr.shift()
  })
  let skipped = false
  const page = await step('Workspace', () => until('Workspace', async () => {
    const windows = electron.windows()
    const welcome = windows.find(w => w.url().includes('welcome.html'))
    if (welcome && !skipped) {
      await welcome.locator('#api-key').click()
      await welcome.locator('#skip-key').click()
      skipped = true
    }
    return windows.find(w => w.url().startsWith('dsh-app://app/'))
  }))
  const pageErrors = []
  const consoleIssues = []
  const wsStatusFrames = []
  page.on('pageerror', err => { pageErrors.push(String(err?.message ?? err).slice(0, 200)) })
  page.on('console', msg => {
    const t = msg.type()
    if (t === 'error' || t === 'warning') {
      consoleIssues.push({ type: t, text: msg.text().slice(0, 240) })
      if (consoleIssues.length > 40) consoleIssues.shift()
    }
  })
  page.on('websocket', ws => {
    ws.on('framereceived', frame => {
      const payload = typeof frame.payload === 'string' ? frame.payload : ''
      if (payload.includes('api-session/status') || payload.includes('session/cancel') || payload.includes('"running"')) {
        wsStatusFrames.push({ t: Math.round(performance.now()), dir: 'rx', payload: payload.slice(0, 320) })
        if (wsStatusFrames.length > 40) wsStatusFrames.shift()
      }
    })
    ws.on('framesent', frame => {
      const payload = typeof frame.payload === 'string' ? frame.payload : ''
      if (payload.includes('session/cancel') || payload.includes('api-session')) {
        wsStatusFrames.push({ t: Math.round(performance.now()), dir: 'tx', payload: payload.slice(0, 320) })
        if (wsStatusFrames.length > 40) wsStatusFrames.shift()
      }
    })
  })
  const window = await electron.browserWindow(page)
  await window.evaluate((win, size) => win.setContentSize(...size), [width, height])
  const editor = page.locator('[contenteditable=true]').first()
  // A fresh Desktop may render a workspace picker when no workspace is open yet.
  const picker = page.locator('[data-input-scroll] [aria-haspopup="menu"]').first()
  await step('composer or workspace picker', () => editor.or(picker).first().waitFor())
  if (!await editor.isVisible()) {
    try {
      await editor.waitFor({ state: 'visible', timeout: 5000 })
    } catch {
      // Fall through to picker selection when composer did not auto-mount.
    }
  }
  if (!await editor.isVisible() && await picker.isVisible()) {
    await step('select default workspace', async () => {
      const pickerText = await picker.innerText().catch(() => '')
      console.log('Electron workspace picker diag', JSON.stringify({ pickerText, url: page.url() }))
      await picker.click()
      const defaultItem = page.getByText(/^(デフォルトワークスペース|Default workspace|默认工作区|default-workspace)$/).last()
      const dialog = page.locator('[role="dialog"]').first()
      await defaultItem.or(dialog).first().waitFor({ state: 'visible', timeout: 15000 })
      if (await dialog.isVisible()) {
        // Empty workspace list opens the in-app directory chooser rooted at $HOME.
        // Navigate Documents -> deepseek-harness -> default-workspace and confirm.
        const openDir = async (name, nextName) => {
          const row = dialog.getByText(name, { exact: true }).first()
          await row.waitFor({ state: 'visible', timeout: 10000 })
          await row.click()
          if (nextName) {
            try {
              await dialog.getByText(nextName, { exact: true }).first().waitFor({ state: 'visible', timeout: 1500 })
            } catch {
              await row.dblclick()
              await dialog.getByText(nextName, { exact: true }).first().waitFor({ state: 'visible', timeout: 10000 })
            }
          }
        }
        await openDir('Documents', 'deepseek-harness')
        await openDir('deepseek-harness', 'default-workspace')
        const targetRow = dialog.getByText('default-workspace', { exact: true }).first()
        await targetRow.waitFor({ state: 'visible', timeout: 10000 })
        await targetRow.click()
        const openBtn = dialog.getByRole('button', { name: /^(開く|Open|打开)$/ }).first()
        if (await openBtn.isDisabled().catch(() => false)) {
          await targetRow.dblclick()
        }
        await openBtn.click({ timeout: 10000 })
      } else {
        await defaultItem.click({ timeout: 15000 })
      }
    })
  }
  await step('editable composer', () => editor.waitFor())
  const panel = page.locator('[class*=_mainPanel]').first()
  await electron.evaluate(({ BrowserWindow }) => {
    globalThis.__d05BeforeInputLog = []
    for (const win of BrowserWindow.getAllWindows()) {
      win.webContents.on('before-input-event', (_event, input) => {
        if (input && (input.key === 'Escape' || input.code === 'Escape')) {
          globalThis.__d05BeforeInputLog.push({
            t: Date.now(),
            type: input.type,
            key: input.key,
            code: input.code,
            isAutoRepeat: Boolean(input.isAutoRepeat),
            isComposing: Boolean(input.isComposing),
            shift: Boolean(input.shift),
            control: Boolean(input.control),
            alt: Boolean(input.alt),
            meta: Boolean(input.meta),
          })
        }
      })
    }
  }).catch(() => {})
  await page.evaluate(() => {
    globalThis.__d05EscLog = []
    globalThis.__d05ResetLog = []
    globalThis.__d05DesktopKeyboardLog = []
    const recordReset = (kind, e) => {
      globalThis.__d05ResetLog.push({
        t: Math.round(performance.now()),
        kind,
        targetTag: e?.target?.tagName ?? null,
        key: e?.key ?? null,
      })
      if (globalThis.__d05ResetLog.length > 80) globalThis.__d05ResetLog.shift()
    }
    for (const kind of ['compositionstart', 'compositionend', 'focusin', 'pointerdown']) {
      document.addEventListener(kind, e => recordReset(kind, e), true)
    }
    globalThis.addEventListener('blur', e => recordReset('window.blur', e))
    if (typeof globalThis.dshDesktop?.keyboard?.subscribe === 'function') {
      try {
        globalThis.dshDesktop.keyboard.subscribe(evt => {
          globalThis.__d05DesktopKeyboardLog.push({ t: Math.round(performance.now()), evt })
        })
      } catch {}
    }
    const recordEsc = (phase, e) => {
      if (e.code === 'Escape' || e.key === 'Escape') {
        const el = e.target instanceof Element ? e.target : document.activeElement
        const occ = el?.closest?.('[data-conversation-session]')
        const reg = el?.closest?.('[data-conversation-region]')
        globalThis.__d05EscLog.push({
          phase,
          t: Math.round(performance.now()),
          code: e.code,
          key: e.key,
          keyCode: e.keyCode,
          repeat: e.repeat,
          isComposing: e.isComposing,
          isTrusted: e.isTrusted,
          ctrl: e.ctrlKey,
          alt: e.altKey,
          shift: e.shiftKey,
          meta: e.metaKey,
          altGraph: e.getModifierState?.('AltGraph') ?? false,
          defaultPrevented: e.defaultPrevented,
          targetTag: el?.tagName ?? null,
          occContainsReg: Boolean(occ && reg && occ.contains(reg)),
          sessionId: occ?.dataset?.conversationSession ?? null,
          region: reg?.dataset?.conversationRegion ?? null,
          blockedAncestor: Boolean(el?.closest?.('[data-approval-key], iframe, .xterm, [inert]')),
        })
      }
    }
    globalThis.addEventListener('keydown', e => recordEsc('capture', e), true)
    globalThis.addEventListener('keydown', e => recordEsc('bubble', e), false)
  }).catch(() => {})
  return { proc,
    diagnostics: async () => {
      const beforeInputLog = await electron.evaluate(() => globalThis.__d05BeforeInputLog ?? []).catch(() => [])
      const pageDiag = await page.evaluate((errs) => {
      const el = document.activeElement
      const occ = el?.closest?.('[data-conversation-session]')
      const reg = el?.closest?.('[data-conversation-region]')
      const mainPanel = document.querySelector('[class*=_mainPanel]')
      const sessionRows = [...document.querySelectorAll('[class*=_sessionRow]')].map(n => (n.textContent ?? '').trim().slice(0, 80))
      const modalNodes = [...document.querySelectorAll('[role="dialog"][aria-modal="true"], [data-menu-popup], [role="menu"]')]
      const allButtons = [...document.querySelectorAll('button')].map(b => ({
        text: (b.textContent ?? '').trim().slice(0, 40),
        ariaLabel: b.getAttribute('aria-label') ?? null,
        title: b.getAttribute('title') ?? null,
        disabled: b.disabled,
        sending: b.getAttribute('data-sending'),
        cls: String(b.className ?? '').slice(0, 48),
      }))
      const buttons = allButtons.filter(b => /停止|Stop|Cancel|中断|Esc/i.test(`${b.text} ${b.ariaLabel ?? ''} ${b.title ?? ''}`)).slice(0, 8)
      return {
        platform: document.documentElement.dataset.platform ?? null,
        hasFocus: document.hasFocus(),
        visibilityState: document.visibilityState,
        hasDesktopKeyboard: Boolean(globalThis.dshDesktop?.keyboard),
        desktopKeyboardKeys: globalThis.dshDesktop?.keyboard ? Object.keys(globalThis.dshDesktop.keyboard) : [],
        activeTag: el?.tagName ?? null,
        activeEditable: Boolean(el?.isContentEditable),
        inSession: Boolean(occ),
        inRegion: Boolean(reg),
        occContainsReg: Boolean(occ && reg && occ.contains(reg)),
        sessionDataset: occ ? { ...occ.dataset } : null,
        regionDataset: reg ? { ...reg.dataset } : null,
        sessionId: occ?.dataset?.conversationSession ?? null,
        region: reg?.dataset?.conversationRegion ?? null,
        blockedAncestor: Boolean(el?.closest?.('[data-approval-key], iframe, .xterm, [inert]')),
        modals: modalNodes.length,
        modalSamples: modalNodes.slice(0, 4).map(n => n.outerHTML.slice(0, 120)),
        stopButtons: buttons,
        allButtons: allButtons.slice(0, 30),
        escLog: globalThis.__d05EscLog ?? [],
        resetLog: (globalThis.__d05ResetLog ?? []).slice(-30),
        desktopKeyboardLog: globalThis.__d05DesktopKeyboardLog ?? [],
        pageErrors: errs.slice(-10),
        sessionRows,
        panelTail: (mainPanel?.innerText ?? '').slice(-512),
      }
    }, pageErrors).catch(() => null)
      const extras = {
        beforeInputLog,
        consoleIssues: consoleIssues.slice(-20),
        wsStatusFrames: wsStatusFrames.slice(-20),
        procStderrTail: procStderr.join('').slice(-1024),
      }
      return pageDiag ? { ...pageDiag, ...extras } : extras
    },
    project: () => page.locator('[class*=_projectRow]').first().innerText({ timeout: 3000 }),
    text: () => panel.innerText({ timeout: 3000 }),
    draft: () => editor.innerText({ timeout: 3000 }),
    async type(text) { await editor.click(); await page.keyboard.type(text) },
    key: key => page.keyboard.press(key),
    async doubleEscape(attempt = 1, hooks = null) {
      const sendKey = async (seq, fn) => {
        hooks?.onStart?.(seq)
        try {
          await fn()
          hooks?.onDelivered?.(seq, true)
        } catch (err) {
          hooks?.onDelivered?.(seq, false)
          throw err
        }
      }
      await window.evaluate(win => win.focus()).catch(() => {})
      if (attempt === 1) {
        await editor.click()
      } else {
        await editor.focus()
      }
      const hasFocus = await page.evaluate(() => document.hasFocus()).catch(() => null)
      const wins = run('xdotool', 'search', '--onlyvisible', '--pid', String(proc.pid)).toString().trim().split('\n').filter(Boolean)
      const winId = wins.at(-1)
      if (winId) {
        await sendKey(1, () => run('xdotool', 'windowfocus', '--sync', winId, 'key', 'Escape'))
        await delay(120)
        await sendKey(2, () => run('xdotool', 'windowfocus', '--sync', winId, 'key', 'Escape'))
        return { method: 'xdotool.key(Escape)', hasFocus, fallbackUsed: attempt > 1, syntheticDomEvent: false }
      }
      await sendKey(1, () => page.keyboard.press('Escape'))
      await delay(120)
      await sendKey(2, () => page.keyboard.press('Escape'))
      return { method: 'playwright.keyboard.press(no-x11-win)', hasFocus, fallbackUsed: true, syntheticDomEvent: false }
    },
    async reopen(hint) {
      const rows = page.locator('[class*=_sessionRow]')
      await rows.first().waitFor({ state: 'visible', timeout: 15000 })
      const matching = hint ? rows.filter({ hasText: hint }).first() : null
      if (matching && await matching.isVisible().catch(() => false)) {
        await matching.click()
      } else {
        await rows.first().click()
      }
    },
  }
}

async function candidate({ env, run, start }, step) {
  Object.assign(env, { EMOON_TEST_LAYOUT: '1', EMOON_TEST_CLASS_TEXT: '1', EMOON_TEST_CHILD_EXIT: '1',
    EMOON_INPUT_DIAGNOSTICS: '1',
    EMOON_TEST_CLASS_SUFFIXES: '_mainPanel,_sessionRow,_projectRow', EMOON_COLOR_SCHEME: 'light' })
  const cmdArgs = packedMode ? ['-oL', '-eL', bin] : ['-oL', '-eL', bin, '--app-dir', app]
  if (packedMode) delete env.DSH_ROOT
  const t0 = performance.now()
  let errors = ''
  let stdoutTail = ''
  const proc = start('stdbuf', cmdArgs, chunk => { errors = (errors + chunk).slice(-4096) })
  let rows = [], welcome = [], main
  let layoutCount = 0, lastLayoutMs = -1, lastLayoutLineLen = 0
  const childExits = []
  const keyDiagnostics = createKeyDiagnostics()
  const prefix = 'emoon: layout '
  const rl = createInterface({ input: proc.stdout })
  const stdoutClosed = new Promise(resolve => rl.once('close', resolve))
  rl.on('line', line => {
    if (keyDiagnostics.observe(line, Number((performance.now() - t0).toFixed(1)))) return
    stdoutTail = (stdoutTail + line + '\n').slice(-4096)
    const childExit = parseChildExitLine(line)
    if (childExit) {
      childExits.push(childExit)
      return
    }
    if (!line.startsWith(prefix)) return
    const boxes = JSON.parse(line.slice(prefix.length))
    if (boxes.some(r => ['api-key','skip-key'].includes(r.id))) welcome = boxes
    if (boxes.some(r => r.id === 'root')) {
      rows = boxes
      layoutCount++
      lastLayoutMs = Number((performance.now() - t0).toFixed(1))
      lastLayoutLineLen = line.length
    }
  })
  const x = (...args) => run('xdotool', ...args).toString().trim()
  const find = id => rows.find(r => r.id === id && r.width > 0 && r.height > 0)
  const findAll = id => rows.filter(r => r.id === id && r.width > 0 && r.height > 0)
  const click = (win, b) => x('windowfocus', '--sync', win, 'mousemove', '--window', win,
    String(Math.round(b.x+b.width/2)), String(Math.round(b.y+b.height/2)), 'click', '1')
  let skipped = false
  try {
    await step('Workspace', () => until('Workspace', async () => {
      if (proc.exitCode !== null || proc.signalCode) throw Error()
      const wins = x('search', '--onlyvisible', '--pid', String(proc.pid)).split('\n').filter(Boolean)
      const window = size => wins.find(w => x('getwindowgeometry', w).includes(`Geometry: ${size}`))
      const intro = window('600x700')
      if (intro && !skipped) {
        for (const id of ['api-key','skip-key']) {
          const box = await until(id, () => welcome.find(r => r.id === id && r.width > 0 && r.height > 0))
          click(intro, box)
        }
        skipped = true
      }
      main = window(`${width}x${height}`)
      return main && find('@editor') && frame(run, main, width, height)
    }))
  } catch (error) {
    // Preserve the child's stderr (e.g. DesktopHostFatalError) in the D05 log
    // and summary so a startup failure is diagnosable from uploaded artifacts.
    const stderrTail = errors.slice(-2048)
    console.error('D05_DIAG', 'emoon-packed', JSON.stringify({
      stage: 'Workspace',
      stderrTail,
      stdoutTail,
      keyDiagnostics: keyDiagnostics.snapshot(),
      procExit: proc.exitCode,
      procSignal: proc.signalCode,
    }))
    if (!error.message) {
      error.message = stderrTail || `process exited without a workspace window (code=${proc.exitCode}, signal=${proc.signalCode})`
    }
    throw error
  }
  return { proc, childExits, stdoutClosed,
    keyDiagnostics: () => keyDiagnostics.snapshot(),
    diagnostics: () => {
      const panelBox = find('@class:_mainPanel')
      return {
        keyDiagnostics: keyDiagnostics.snapshot(),
        errors: errors.slice(-1024),
        stdoutTail: stdoutTail.slice(-1024),
        layoutCount,
        lastLayoutMs,
        lastLayoutLineLen,
        draftRaw: JSON.stringify(find('@editor')?.text ?? ''),
        draftLength: find('@editor')?.text?.length ?? -1,
        panelBox: panelBox ? { x: panelBox.x, y: panelBox.y, width: panelBox.width, height: panelBox.height } : null,
        panelLength: panelBox?.text?.length ?? -1,
        panelTail: panelBox?.text?.slice(-512) ?? '',
        sessionRows: findAll('@class:_sessionRow').map(r => ({
          x: r.x, y: r.y, width: r.width, height: r.height, text: (r.text ?? '').slice(0, 80),
        })),
      }
    },
    panelBox: () => {
      const b = find('@class:_mainPanel')
      return b ? { x: b.x, y: b.y, width: b.width, height: b.height } : null
    },
    project: () => find('@class:_projectRow')?.text ?? '',
    text: () => find('@class:_mainPanel')?.text ?? '',
    draft: () => find('@editor')?.text ?? '',
    type(text) { click(main, find('@editor')); x('type','--delay','30',text) },
    key: k => x('windowfocus', '--sync', main, 'key', k === 'Enter' ? 'Return' : k.replace('Control+', 'ctrl+')),
    async doubleEscape(_attempt = 1, hooks = null) {
      for (const seq of [1, 2]) {
        if (seq === 2) await delay(120)
        hooks?.onStart?.(seq)
        try {
          x('windowfocus', '--sync', main, 'key', 'Escape')
          hooks?.onDelivered?.(seq, true)
        } catch (err) {
          hooks?.onDelivered?.(seq, false)
          throw err
        }
      }
      return { method: 'xdotool.key(Escape)', hasFocus: true, fallbackUsed: false, syntheticDomEvent: false }
    },
    async reopen(hint) {
      const row = await until('saved session row', () => {
        const all = findAll('@class:_sessionRow')
        if (!all.length) return null
        if (hint) {
          const matched = all.find(r => (r.text ?? '').includes(hint))
          if (matched) return matched
        }
        return all[0]
      }, 15000)
      click(main, row)
    },
    paint: () => frame(run, main, width, height)?.data,
  }
}

async function exercise(ctx, engine, step, model, workspace, summary) {
  const baseline = new Set(live())
  const remaining = () => live().filter(pid => !baseline.has(pid))
  const launch = engine === 'Electron' ? reference : candidate
  let ui
  const wait = (name, check) => step(name, () => until(name, async () => {
    if (model.failed || ui.proc.exitCode !== null || ui.proc.signalCode) throw Error()
    return check()
  }, 30000))
  const previouslyQuitHostPids = new Set()
  async function quit(hostProof = null, phaseName = 'initial') {
    const requireHostChildExit = engine !== 'Electron'
    await step('Ctrl+Q', () => ui.key('Control+q'))
    let hostChildExit = null
    try {
      await step('normal exit', () => until('exit', () => ui.proc.exitCode !== null || ui.proc.signalCode, 15000))
      if (ui.stdoutClosed) {
        await Promise.race([ui.stdoutClosed, delay(3000)])
      }
      await step('no live descendants', () => until('drain', () => !remaining().length, 5000))
      if (hostProof && Array.isArray(ui.childExits)) {
        const matched = ui.childExits.filter(r => r.pid === hostProof.hostPid)
        hostChildExit = matched.length === 1 ? matched[0] : (matched.length > 1 ? matched : null)
      }
    } finally {
      console.log(engine, {
        exit: ui.proc.exitCode,
        signal: ui.proc.signalCode,
        liveBeforeCleanup: remaining().length,
        hostChildExit,
      })
    }
    const outcome = evaluateQuitOutcome({
      parentExitCode: ui.proc.exitCode,
      parentSignal: ui.proc.signalCode,
      liveDescendants: remaining().length,
      requireHostChildExit,
      expectedParentPid: ui.proc.pid,
      expectedHostPid: hostProof?.hostPid ?? null,
      hostChildExit: Array.isArray(hostChildExit) ? null : hostChildExit,
      hostChildExits: Array.isArray(ui.childExits) ? ui.childExits : null,
      previouslyQuitHostPids,
    })
    summary.childExit[phaseName] = {
      ok: outcome.ok,
      failures: outcome.failures,
      parentPid: ui.proc.pid,
      parentExitCode: ui.proc.exitCode,
      parentSignal: ui.proc.signalCode,
      liveDescendants: remaining().length,
      expectedHostPid: hostProof?.hostPid ?? null,
      hostChildExit,
    }
    if (!outcome.ok) {
      throw Error(`Quit verification failed: ${outcome.failures.join('; ')}`)
    }
    if (hostProof?.hostPid) previouslyQuitHostPids.add(hostProof.hostPid)
  }
  async function send(n, prompt) {
    await step(`type ${n}`, () => ui.type(prompt))
    await wait(`draft ${n}`, async () => (await ui.draft()).trim() === prompt)
    await step(`Enter ${n}`, () => ui.key('Enter'))
    try {
      await wait(`provider turn ${n}`, () => model.turns === n)
    } catch (error) {
      console.error(engine, { requests: model.requests, turns: model.turns, rejected: model.failed,
        exit: ui.proc.exitCode, sseTrace: model.trace, ...(await ui.diagnostics?.()) })
      throw error
    }
  }
  async function display(name, marker, before) {
    try {
      await wait(name, async () => {
        if (!(await ui.text()).includes(marker)) return false
        if (!ui.paint) return true
        const image = ui.paint()
        return Boolean(image && hasDisplayDelta(image, before, width, height, ui.panelBox?.()))
      })
    } catch (error) {
      const currentText = await Promise.resolve().then(() => ui.text()).catch(() => '<error>')
      const currentPaint = ui.paint ? ui.paint() : null
      const pixelDiff = ui.paint ? diffPixels(currentPaint, before, width, height, ui.panelBox?.()) : null
      console.error('D05_DIAG', engine, JSON.stringify({
        stage: name,
        marker,
        textContainsMarker: typeof currentText === 'string' && currentText.includes(marker),
        textLength: typeof currentText === 'string' ? currentText.length : -1,
        textTail: typeof currentText === 'string' ? currentText.slice(-512) : currentText,
        pixelDiff,
        model: {
          turns: model.turns,
          requests: model.requests,
          failed: model.failed,
          disconnected: model.disconnected,
          sseTrace: model.trace,
        },
        proc: { exitCode: ui.proc.exitCode, signalCode: ui.proc.signalCode },
        uiDiag: await ui.diagnostics?.() ?? null,
      }))
      throw error
    }
  }
  ui = await step('startup', () => launch(ctx, step))
  summary.rssKb.startup = sampleTreeRssKb(baseline)
  let startupHostProof = null
  if (engine !== 'Electron') {
    startupHostProof = await step('verify host runtime (startup)', () => inspectHostChild('startup', engine, ui.proc.pid))
  }
  const initial = ui.paint?.()
  await send(1, model.first)
  const project = await step('workspace label', () => ui.project())
  if (!project.trim()) throw Error()
  await display('partial rendered before release', model.partial, initial)
  let conversationHostProof = null
  if (engine !== 'Electron') {
    conversationHostProof = await step('verify host runtime (conversation)', () => inspectHostChild('conversation', engine, ui.proc.pid))
    verifyHostChildLifecycle({ startupProof: startupHostProof, conversationProof: conversationHostProof })
  }
  const partial = ui.paint?.()
  if ((await ui.text()).includes(model.final)) throw Error()
  model.release()
  await display('final rendered', model.final, partial)
  summary.rssKb.turn1 = sampleTreeRssKb(baseline)
  try {
    await wait('ready after final', async () => !(await ui.draft()).trim())
  } catch (error) {
    console.error('D05_DIAG', engine, JSON.stringify({
      stage: 'ready after final',
      draft: await Promise.resolve().then(() => ui.draft()).catch(() => '<error>'),
      uiDiag: await ui.diagnostics?.() ?? null,
    }))
    throw error
  }
  const completed = ui.paint?.()
  await send(2, model.second)
  await display('held response visible', model.held, completed)
  summary.rssKb.turn2 = sampleTreeRssKb(baseline)
  // Keep model.stopping=false during pre-Escape dwell so any natural disconnect fails.
  await delay(250)
  if (model.failed || model.disconnected) {
    throw Error('Premature turn-2 disconnect during pre-Escape dwell')
  }
  if (engine === 'Electron' && ui.diagnostics) {
    const preEscDiag = await ui.diagnostics()
    console.log('D05_PRE_ESC_DIAG', engine, JSON.stringify({
      hasFocus: preEscDiag?.hasFocus ?? null,
      activeTag: preEscDiag?.activeTag ?? null,
      activeEditable: preEscDiag?.activeEditable ?? null,
      inSession: preEscDiag?.inSession ?? null,
      inRegion: preEscDiag?.inRegion ?? null,
      occContainsReg: preEscDiag?.occContainsReg ?? null,
      sessionId: preEscDiag?.sessionId ?? null,
      region: preEscDiag?.region ?? null,
      blockedAncestor: preEscDiag?.blockedAncestor ?? null,
      modals: preEscDiag?.modals ?? null,
      stopButtons: preEscDiag?.stopButtons ?? [],
      allButtons: preEscDiag?.allButtons ?? [],
      wsStatusFrames: preEscDiag?.wsStatusFrames ?? [],
      consoleIssues: preEscDiag?.consoleIssues ?? [],
    }))
  }
  const escMeta = await step('stop via Esc Esc', () => ui.doubleEscape(1, {
    onStart: seq => model.recordEscapeStart(seq, { attempt: 1 }),
    onDelivered: (seq, ok) => model.recordEscapeDelivered(seq, { attempt: 1, ok }),
  }))
  summary.escInput = {
    ...(escMeta ?? { method: 'unknown', hasFocus: null, fallbackUsed: false, syntheticDomEvent: false }),
    attempt: 1,
    retryCount: 0,
  }
  try {
    await wait('mock disconnected', () => model.disconnected)
  } catch (error) {
    // Allow at most 1 bounded retry (attempt 2) when attempt 1 completed cleanly
    // but the UI had not yet finished arming the abort shortcut.
    const retryDiag = []
    if (!model.failed && !model.abortSequenceInvalid && ui.proc.exitCode === null && !ui.proc.signalCode) {
      const attempt = 2
      try {
        const retryMeta = await ui.doubleEscape(attempt, {
          onStart: seq => model.recordEscapeStart(seq, { attempt }),
          onDelivered: (seq, ok) => model.recordEscapeDelivered(seq, { attempt, ok }),
        })
        const waitUntil = Date.now() + 10000
        while (Date.now() < waitUntil) {
          if (model.disconnected || model.failed || ui.proc.exitCode !== null || ui.proc.signalCode) break
          await delay(100)
        }
        retryDiag.push({ attempt, disconnected: model.disconnected, failed: model.failed })
        if (model.disconnected && !model.failed) {
          summary.escInput = {
            ...(retryMeta ?? { method: 'unknown', hasFocus: null, fallbackUsed: true, syntheticDomEvent: false }),
            attempt,
            retryCount: attempt - 1,
          }
          summary.steps.push({ name: 'mock disconnected (retry)', ok: true, durationMs: 0 })
          console.log(engine, 'mock disconnected (retry attempt 2) OK')
        }
      } catch (retryErr) {
        retryDiag.push({ attempt, error: String(retryErr?.message ?? retryErr) })
      }
    }
    if (!model.disconnected || model.failed) {
      console.error('D05_DIAG', engine, JSON.stringify({
        stage: 'mock disconnected',
        abortKeys: model.abortKeys,
        abortRequestedAt: model.abortRequestedAt,
        retryDiag,
        model: { turns: model.turns, requests: model.requests, failed: model.failed, disconnected: model.disconnected, sseTrace: model.trace },
        uiDiag: await ui.diagnostics?.() ?? null,
      }))
      throw error
    }
  }
  if (ui.keyDiagnostics) {
    console.log('D05_CANCEL_DIAG', engine, JSON.stringify({
      abortKeys: model.abortKeys,
      keyDiagnostics: ui.keyDiagnostics(),
    }))
  }
  await step('response stable', async () => {
    await delay(500)
    const deadline = Date.now() + 10000
    let prev = await ui.text()
    let stableTicks = 0
    while (stableTicks < 6) {
      await delay(250)
      const curr = await ui.text()
      if (model.failed || model.turns !== 2) {
        console.error('D05_DIAG', engine, JSON.stringify({
          stage: 'response stable',
          reason: 'model state changed',
          model: { turns: model.turns, requests: model.requests, failed: model.failed, disconnected: model.disconnected },
          prevTail: prev.slice(-256),
          currTail: curr.slice(-256),
        }))
        throw Error(`model state changed during stability check (failed=${model.failed} turns=${model.turns})`)
      }
      if (curr === prev) {
        stableTicks++
      } else {
        if (Date.now() >= deadline) {
          console.error('D05_DIAG', engine, JSON.stringify({
            stage: 'response stable',
            reason: 'text kept changing after abort',
            prevTail: prev.slice(-256),
            currTail: curr.slice(-256),
          }))
          throw Error('response text did not stabilize after abort')
        }
        prev = curr
        stableTicks = 0
      }
    }
  })
  // Scenarios 11-13: edit after stop, actually re-send Turn 3, and verify completed response
  const postCancelPaint = ui.paint?.()
  await step('edit after stop', () => ui.type(model.third))
  await wait('draft after stop', async () => (await ui.draft()).trim() === model.third)
  await step('Enter 3 (post-cancel resend)', () => ui.key('Enter'))
  await wait('provider turn 3', () => model.turns === 3)
  await display('resumed response rendered', model.resumed, postCancelPaint)
  await wait('ready after resume', async () => model.turn3Finished && !(await ui.draft()).trim())
  summary.postCancelResend = { ok: true, turn3Finished: model.turn3Finished }
  summary.turnEventMs = { ...model.turnReceivedAtMs }
  await quit(conversationHostProof ?? startupHostProof, 'initial')
  const count = model.requests
  ui = await step('restart', () => launch(ctx, step))
  summary.rssKb.restart = sampleTreeRssKb(baseline)
  let restartHostProof = null
  if (engine !== 'Electron') {
    restartHostProof = await step('verify host runtime (restart)', () => inspectHostChild('restart', engine, ui.proc.pid))
    verifyHostChildLifecycle({ startupProof: startupHostProof, conversationProof: conversationHostProof, restartProof: restartHostProof })
  }
  const restored = async () => {
    const text = await ui.text()
    return [model.first, model.partial, model.final, model.second, model.third, model.resumed].every(s => text.includes(s))
  }
  if (!await restored()) await step('open saved session', () => ui.reopen(`title${model.first.slice(5)}`))
  try {
    await wait('restored conversation', restored)
  } catch (error) {
    const text = await Promise.resolve().then(() => ui.text()).catch(() => '<error>')
    console.error('D05_DIAG', engine, JSON.stringify({
      stage: 'restored conversation',
      present: {
        first: typeof text === 'string' && text.includes(model.first),
        partial: typeof text === 'string' && text.includes(model.partial),
        final: typeof text === 'string' && text.includes(model.final),
        second: typeof text === 'string' && text.includes(model.second),
        third: typeof text === 'string' && text.includes(model.third),
        resumed: typeof text === 'string' && text.includes(model.resumed),
      },
      model: { turns: model.turns, requests: model.requests, failed: model.failed },
      uiDiag: await ui.diagnostics?.() ?? null,
    }))
    throw error
  }
  await step('same workspace', async () => {
    if (await ui.project() !== project) throw Error()
    if (!statSync(workspace).isDirectory() || readFileSync(join(workspace, 'AGENTS.md'), 'utf8') !== model.folder) throw Error()
  })
  await quit(restartHostProof, 'restart')
  await step('no replay', () => { if (model.requests !== count || model.failed) throw Error() })
  summary.noReplay = { ok: true, requestsBeforeRestart: count, requestsAfterRestart: model.requests }
  summary.hostProof = {
    startup: startupHostProof,
    conversation: conversationHostProof,
    restart: restartHostProof,
  }
}

export async function smoke(engine, id) {
  verifyIsolation()
  let stage = 'Xvfb'
  const summary = {
    engine,
    ok: false,
    failedStage: null,
    error: null,
    steps: [],
    escInput: null,
    postCancelResend: null,
    turnEventMs: null,
    noReplay: null,
    hostProof: null,
    rssKb: { startup: null, turn1: null, turn2: null, restart: null },
    childExit: { initial: null, restart: null },
  }
  const step = async (name, fn) => {
    stage = name
    const t0 = Date.now()
    const result = await fn()
    const durationMs = Date.now() - t0
    summary.steps.push({ name, ok: true, durationMs })
    console.log(engine, name, 'OK', `${durationMs}ms`)
    return result
  }
  try {
    await withDisplay(async ctx => {
      const { env } = ctx
      const isPacked = packedMode || engine === 'emoon-packed'
      const project = isPacked
        ? null
        : await step('DesktopHost project', () => prepare(root, app, env))
      const model = fixture(id)
      const workspace = join(env.HOME, 'Documents/deepseek-harness/default-workspace')
      mkdirSync(workspace, { recursive: true })
      writeFileSync(join(workspace, 'AGENTS.md'), model.folder, { flag: 'wx' })
      const mock = await step('loopback', () => listen(model))
      try {
        Object.assign(env, { LANG: 'ja_JP.UTF-8', ...(project ? { DSH_DESKTOP_DSH_DIR: project } : {}),
          DSH_AGENTS_HOME: join(env.HOME, '.agents'), DEEPSEEK_API_KEY: 'd05-dummy-only', DEEPSEEK_BASE_URL: mock.url })
        await exercise(ctx, engine, step, model, workspace, summary)
      } finally { mock.close() }
    })
    summary.ok = true
  } catch (error) {
    summary.ok = false
    summary.failedStage = stage
    summary.error = error.message?.slice(0, 512) ?? String(error)
    console.error(engine, 'FAILED at', stage, summary.error)
    process.exitCode = 1
  } finally {
    summary.childExitOk = engine === 'Electron'
      ? Boolean(summary.childExit.initial?.ok && summary.childExit.restart?.ok)
      : Boolean(
          summary.childExit.initial?.ok &&
          summary.childExit.restart?.ok &&
          summary.childExit.initial?.hostChildExit?.shutdownComplete === true &&
          summary.childExit.restart?.hostChildExit?.shutdownComplete === true
        )
    console.log('D05_SUMMARY', engine, JSON.stringify(summary))
    if (resultDir) {
      try {
        mkdirSync(resultDir, { recursive: true })
        writeFileSync(join(resultDir, `d05-${engine}.json`), JSON.stringify(summary, null, 2) + '\n')
      } catch {}
    }
  }
}

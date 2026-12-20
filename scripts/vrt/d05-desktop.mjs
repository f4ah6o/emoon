import { _electron } from 'playwright'
import { createInterface } from 'node:readline'
import { mkdirSync, readFileSync, readdirSync, statSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { setTimeout as delay } from 'node:timers/promises'
import { fixture, listen } from './d05-model.mjs'
import { verifyIsolation } from './d05-isolation.mjs'
import { frame, prepare, until, withDisplay } from './desktop.mjs'

const { DSH_ROOT: root, VRT_ELECTRON_BIN: electronBin, EMOON_BIN: bin, EMOON_PACKED_MODE } = process.env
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

async function reference({ env }, step) {
  const electron = await _electron.launch({ executablePath: electronBin, chromiumSandbox: true, env, cwd: env.HOME,
    args: ['--disable-gpu', '--force-device-scale-factor=1', '--ozone-platform=x11', app], timeout: 45000 })
  const proc = electron.process()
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
  const window = await electron.browserWindow(page)
  await window.evaluate((win, size) => win.setContentSize(...size), [width, height])
  const editor = page.locator('[contenteditable=true]').first()
  // A fresh Desktop may present a workspace picker in place of an editable composer.
  const picker = page.locator('[data-input-scroll] [aria-haspopup="menu"]').first()
  await step('composer or workspace picker', () => editor.or(picker).first().waitFor())
  if (!await editor.isVisible() && await picker.isVisible()) {
    await step('select default workspace', async () => {
      await picker.click()
      await page.getByText(/^(デフォルトワークスペース|Default workspace|默认工作区|default-workspace)$/).last().click()
    })
  }
  await step('editable composer', () => editor.waitFor())
  const panel = page.locator('[class*=_mainPanel]').first()
  return { proc,
    project: () => page.locator('[class*=_projectRow]').first().innerText({ timeout: 3000 }),
    text: () => panel.innerText({ timeout: 3000 }),
    draft: () => editor.innerText({ timeout: 3000 }),
    async type(text) { await editor.click(); await page.keyboard.type(text) },
    key: key => page.keyboard.press(key),
    async reopen() { await page.locator('[class*=_sessionRow]').first().click() },
  }
}

async function candidate({ env, run, start }, step) {
  Object.assign(env, { EMOON_TEST_LAYOUT: '1', EMOON_TEST_CLASS_TEXT: '1',
    EMOON_TEST_CLASS_SUFFIXES: '_mainPanel,_sessionRow,_projectRow', EMOON_COLOR_SCHEME: 'light' })
  const cmdArgs = packedMode ? ['-oL', '-eL', bin] : ['-oL', '-eL', bin, '--app-dir', app]
  if (packedMode) delete env.DSH_ROOT
  let errors = ''
  const proc = start('stdbuf', cmdArgs, chunk => { errors = (errors + chunk).slice(-4096) })
  let rows = [], welcome = [], main
  const prefix = 'emoon: layout '
  createInterface({ input: proc.stdout }).on('line', line => {
    if (!line.startsWith(prefix)) return
    const boxes = JSON.parse(line.slice(prefix.length))
    if (boxes.some(r => ['api-key','skip-key'].includes(r.id))) welcome = boxes
    if (boxes.some(r => r.id === 'root')) rows = boxes
  })
  const x = (...args) => run('xdotool', ...args).toString().trim()
  const find = id => rows.find(r => r.id === id && r.width > 0 && r.height > 0)
  const click = (win, b) => x('windowfocus', win, 'mousemove', '--window', win,
    String(Math.round(b.x+b.width/2)), String(Math.round(b.y+b.height/2)), 'click', '1')
  let skipped = false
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
  return { proc,
    diagnostics: () => ({ errors, draftLength: find('@editor')?.text?.length,
      panel: find('@class:_mainPanel')?.text?.slice(-1024) }),
    project: () => find('@class:_projectRow')?.text ?? '',
    text: () => find('@class:_mainPanel')?.text ?? '',
    draft: () => find('@editor')?.text ?? '',
    type(text) { click(main, find('@editor')); x('type','--delay','30',text) },
    key: k => x('windowfocus',main,'key',k === 'Enter' ? 'Return' : k.replace('Control+', 'ctrl+')),
    reopen() { click(main, find('@class:_sessionRow')) },
    paint: () => frame(run, main, width, height)?.data,
  }
}

async function exercise(ctx, engine, step, model, workspace) {
  const baseline = new Set(live())
  const remaining = () => live().filter(pid => !baseline.has(pid))
  const launch = engine === 'Electron' ? reference : candidate
  let ui
  const wait = (name, check) => step(name, () => until(name, async () => {
    if (model.failed || ui.proc.exitCode !== null || ui.proc.signalCode) throw Error()
    return check()
  }, 30000))
  async function quit() {
    await step('Ctrl+Q', () => ui.key('Control+q'))
    try {
      await step('normal exit', () => until('exit', () => ui.proc.exitCode !== null || ui.proc.signalCode, 15000))
      await step('no live descendants', () => until('drain', () => !remaining().length, 5000))
    } finally {
      console.log(engine, { exit: ui.proc.exitCode, signal: ui.proc.signalCode, liveBeforeCleanup: remaining().length })
    }
    if (ui.proc.exitCode !== 0) throw Error()
  }
  async function send(n, prompt) {
    await step(`type ${n}`, () => ui.type(prompt))
    await wait(`draft ${n}`, async () => (await ui.draft()).trim() === prompt)
    await step(`Enter ${n}`, () => ui.key('Enter'))
    try {
      await wait(`provider turn ${n}`, () => model.turns === n)
    } catch (error) {
      console.error(engine, { requests: model.requests, turns: model.turns, rejected: model.failed,
        exit: ui.proc.exitCode, ...ui.diagnostics?.() })
      throw error
    }
  }
  async function display(name, marker, before) {
    await wait(name, async () => {
      if (!(await ui.text()).includes(marker)) return false
      if (!ui.paint) return true
      const image = ui.paint()
      return image && !image.equals(before)
    })
  }
  ui = await step('startup', () => launch(ctx, step))
  const initial = ui.paint?.()
  await send(1, model.first)
  const project = await step('workspace label', () => ui.project())
  if (!project.trim()) throw Error()
  await display('partial rendered before release', model.partial, initial)
  const partial = ui.paint?.()
  if ((await ui.text()).includes(model.final)) throw Error()
  model.release()
  await display('final rendered', model.final, partial)
  await wait('ready after final', async () => !(await ui.draft()).trim())
  const completed = ui.paint?.()
  await send(2, model.second)
  await display('held response visible', model.held, completed)
  model.stopping = true
  await step('stop via Esc Esc', async () => { await ui.key('Escape'); await ui.key('Escape') })
  await wait('mock disconnected', () => model.disconnected)
  await step('response stable', async () => {
    await delay(500)
    const stopped = await ui.text()
    for (let n = 0; n < 6; n++) {
      await delay(250)
      if ((await ui.text()) !== stopped || model.failed || model.turns !== 2) throw Error()
    }
  })
  await step('edit after stop', () => ui.type('ready'))
  await wait('draft after stop', async () => (await ui.draft()).trim() === 'ready')
  await quit()
  const count = model.requests
  ui = await step('restart', () => launch(ctx, step))
  const restored = async () => {
    const text = await ui.text()
    return [model.first, model.partial, model.final, model.second].every(s => text.includes(s))
  }
  if (!await restored()) await step('open saved session', () => ui.reopen())
  await wait('restored conversation', restored)
  await step('same workspace', async () => {
    if (await ui.project() !== project) throw Error()
    if (!statSync(workspace).isDirectory() || readFileSync(join(workspace, 'AGENTS.md'), 'utf8') !== model.folder) throw Error()
  })
  await quit()
  await step('no replay', () => { if (model.requests !== count || model.failed) throw Error() })
}

export async function smoke(engine, id) {
  verifyIsolation()
  let stage = 'Xvfb'
  const step = async (name, fn) => {
    stage = name
    const t0 = Date.now()
    const result = await fn()
    const durationMs = Date.now() - t0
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
        await exercise(ctx, engine, step, model, workspace)
      } finally { mock.close() }
    })
  } catch (error) {
    console.error(engine, 'FAILED at', stage, error.message?.slice(0, 512))
    process.exitCode = 1
  }
}

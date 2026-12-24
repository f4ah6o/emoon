// Real Desktop comparison: same unpackaged upstream tree, separate disposable profiles.
import { execFileSync, spawn } from 'node:child_process'
import { randomBytes } from 'node:crypto'
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join, resolve } from 'node:path'
import { setTimeout as delay } from 'node:timers/promises'
import { _electron } from 'playwright'
import { PNG } from 'pngjs'
import { layout, save } from './compare.mjs'

const version = dir => JSON.parse(readFileSync(join(dir, 'package.json'))).version
function environment(home) {
  for (const dir of ['Documents', 'config', 'run', 'tmp']) mkdirSync(join(home, dir), { recursive: true, mode: 0o700 })
  writeFileSync(join(home, 'config/user-dirs.dirs'), 'XDG_DOCUMENTS_DIR="$HOME/Documents"\n')
  return {
    PATH: `${dirname(process.execPath)}:/usr/bin:/bin`, HOME: home, LANG: 'C.UTF-8', TZ: 'UTC',
    TMPDIR: join(home, 'tmp'), XDG_CONFIG_HOME: join(home, 'config'), XDG_RUNTIME_DIR: join(home, 'run'),
    XDG_DATA_HOME: join(home, 'data'), XDG_STATE_HOME: join(home, 'state'), XDG_CACHE_HOME: join(home, 'cache'),
    DSH_HOME: join(home, '.dsh'), DSH_DESKTOP_PRIMARY_RUNTIME_DIR: join(home, 'primary'),
    EMOON_USER_DATA_DIR: join(home, 'userdata'), DSH_DESKTOP_OPEN_DEVTOOLS: '0',
    DSH_PRODUCT_ANALYTICS_OTLP_URL: 'http://127.0.0.1:9/v1/logs', DSH_TELEMETRY_DISABLED: '1',
    ...(process.env.EMOON_REQUIRE_CHILD_RUNTIME_HANDOFF
      ? { EMOON_REQUIRE_CHILD_RUNTIME_HANDOFF: process.env.EMOON_REQUIRE_CHILD_RUNTIME_HANDOFF }
      : {}),
  }
}

// Use the upstream launcher helper, but never write .desktop-build in the source checkout.
export function prepare(root, app, env) {
  const projectDir = join(env.HOME, 'project')
  const options = {
    projectDir, target: 'linux-x64', cliDir: join(root, 'apps/cli'), hostDir: join(root, 'apps/desktop-host'),
    dependencyDir: join(root, 'node_modules/.pnpm/node_modules'),
    release: { schemaVersion: 1, version: version(app), hostProtocolVersion: 5, nodeVersion: '24.22.3',
      pnpmVersion: version(join(app, 'node_modules/pnpm')) },
  }
  const script = join(env.HOME, 'prepare.ts')
  writeFileSync(script, `import {prepareDevelopmentProject} from ${JSON.stringify(join(app, 'scripts/development-project.ts'))}\nprepareDevelopmentProject(${JSON.stringify(options)})`)
  execFileSync(join(root, 'node_modules/.bin/tsx'), [script], { env, cwd: env.HOME, timeout: 30000 })
  return projectDir
}

export async function until(label, check, timeout = 60000) {
  const end = Date.now() + timeout
  do {
    const result = await check()
    if (result) return result
    await delay(150)
  } while (Date.now() < end)
  throw Error(`Desktop timed out: ${label}`)
}

async function display(env, run, start) {
  const cookie = randomBytes(16).toString('hex')
  env.XAUTHORITY = join(env.HOME, 'auth')
  writeFileSync(env.XAUTHORITY, '', { mode: 0o600 })
  // Server reads the cookie irrespective of its display number. Clients require the chosen number.
  run('xauth', 'add', ':0', '.', cookie)
  const server = start(process.env.VRT_XVFB_BIN || 'Xvfb', ['-displayfd', '1', '-auth', env.XAUTHORITY,
    '-nolisten', 'tcp', '-noreset', '-screen', '0', '1366x900x24', '-dpi', '96'])
  await until('Xvfb display number', () => /^\d+\n$/.test(server.stdoutText), 10000)
  env.DISPLAY = `:${server.stdoutText.trim()}`
  run('xauth', 'add', env.DISPLAY, '.', cookie)
  run('xdotool', 'mousemove', '1', '1')
}

const pluginLabels = {
  _panelTitle: 'プラグイン', _pageTitle: 'プラグイン', _addPrimary: 'プラグインを追加',
  _groupTitle: '組み込みプラグイン設定', _cardOpen: 'サブエージェント',
}

async function stableFrame(label, sample) {
  let previous, matches = 0
  return until(label, async () => {
    const next = await sample()
    matches = next && previous && next.equals(previous) ? matches + 1 : 0
    previous = next
    return matches >= 2 && next
  }, 15000)
}

async function reference(app, env, caseId, width, height) {
  const electron = await _electron.launch({ executablePath: process.env.VRT_ELECTRON_BIN || join(app, 'node_modules/electron/dist/electron'),
    args: ['--disable-gpu', '--force-device-scale-factor=1', '--ozone-platform=x11', app], env, cwd: env.HOME, timeout: 45000 })
  try {
    const welcome = await until('Electron Welcome', () => electron.windows().find(w => w.url().includes('welcome.html')))
    await welcome.locator('#api-key').waitFor()
    let page = welcome
    if (caseId !== 'D01') {
      await welcome.locator('#api-key').click()
      await welcome.locator('#key-input').waitFor()
      if (caseId === 'D03' || caseId === 'D04') {
        await welcome.locator('#skip-key').click()
        page = await until('Electron Workspace', () => electron.windows().find(w => w.url().startsWith('dsh-app://app/')))
        await page.locator('[contenteditable=true]').first().waitFor({ timeout: 45000 })
      }
    }
    // Match web content dimensions rather than Electron's platform-dependent menu height.
    const window = await electron.browserWindow(page)
    await window.evaluate((win, size) => win.setContentSize(...size), [width, height])
    await page.waitForFunction(([w,h]) => innerWidth === w && innerHeight === h, [width, height], { timeout: 5000 })
    await page.evaluate(() => document.fonts.ready.then(() => true))
    await page.mouse.move(0, 0)
    let editor
    if (caseId === 'D03') {
      const field = page.locator('[contenteditable=true]').first()
      editor = await field.boundingBox()
      await field.click()
      await page.keyboard.type('emoon')
      if (await field.textContent() !== 'emoon') throw Error('Electron draft mismatch')
    }
    const screenshot = () => page.screenshot({ animations: 'disabled', caret: 'hide' })
    if (caseId === 'D04') {
      const button = name => page.getByRole('button', {name, exact:true})
      const group = page.getByRole('heading', {name:pluginLabels._groupTitle, exact:true})
      const open = async () => {
        await button(pluginLabels._panelTitle).click()
        await group.waitFor()
      }
      await open()
      await page.getByRole('treeitem',{name:'新しいセッション',exact:true}).first().click()
      await group.waitFor({state:'hidden'})
      await page.locator('[contenteditable=true]').first().waitFor()
      await open()
      await page.mouse.move(0, 0)
      await page.evaluate(() => document.fonts.ready.then(() => true))
      const png = await stableFrame('Electron plugins paint', screenshot)
      const boxes = await page.evaluate(labels => Object.entries(labels).map(([suffix,text]) => {
        const el = [...document.querySelectorAll(`[class$="${suffix}"],[class*="${suffix} "]`)]
          .find(node => node.textContent.trim() === text && node.checkVisibility({opacityProperty:true,visibilityProperty:true}))
        if (!el) throw Error(`Missing Electron plugins label ${suffix}`)
        const {x,y,width,height} = el.getBoundingClientRect()
        if (!(width>0 && height>0 && x<innerWidth && y<innerHeight && x+width>0 && y+height>0))
          throw Error(`Offscreen Electron plugins label ${suffix}`)
        return {id:'@class:'+suffix,region:suffix==='_panelTitle'?'sidebar':'main',x,y,width,height,text,required:true}
      }), pluginLabels)
      return {png, boxes}
    }
    const png = await screenshot()
    const image = PNG.sync.read(png)
    if (image.width !== width || image.height !== height) throw Error(`Electron viewport ${image.width}x${image.height}, expected ${width}x${height}`)
    const selectors = caseId==='D01' ? ['#api-key'] : caseId==='D02' ? ['#key-input','#skip-key'] : ['[contenteditable=true]']
    const boxes = await Promise.all(selectors.map(selector => page.locator(selector).first().evaluate(el => {
      const {x,y,width,height} = el.getBoundingClientRect()
      return {id:el.isContentEditable?'@editor':el.id,region:el.isContentEditable?'editor':'target',x,y,width,height,text:el.textContent.trim(),required:true}
    })))
    if (caseId==='D03') {
      boxes.push(...await page.evaluate(()=>{
        const result=[]
        for (const [suffix,region] of [['_mainPanel','main'],['_sidebarCol','sidebar']]) {
          const el=document.querySelector(`[class$="${suffix}"],[class*="${suffix} "]`)
          if (!el || !el.checkVisibility({opacityProperty:true,visibilityProperty:true})) continue
          const {x,y,width,height}=el.getBoundingClientRect()
          if(width>0 && height>0 && x<innerWidth && y<innerHeight && x+width>0 && y+height>0)
            result.push({id:'@class:'+suffix,region,x,y,width,height,text:'',required:true})
        }
        return result
      }))
    }
    return {png, editor, boxes}
  } finally { await electron.close() }
}

export function frame(run, id, width, height) {
  const data = run('xwd', '-silent', '-id', id)
  const u32 = n => data.readUInt32BE(n)
  if (u32(16) !== width || u32(20) !== height || u32(28) !== 0 || u32(44) !== 32) throw Error('Unexpected Xvfb window format')
  const offset = u32(0) + u32(76) * 12
  const png = new PNG({ width, height })
  let ink = 0
  for (let y = 0; y < height; ++y) for (let x = 0; x < width; ++x) {
    const p = offset + y * u32(48) + 4 * x
    const i = (y * width + x) * 4
    png.data[i] = data[p + 2]; png.data[i + 1] = data[p + 1]; png.data[i + 2] = data[p]; png.data[i + 3] = 255
    if (data[p] !== data[offset] || data[p+1] !== data[offset+1] || data[p+2] !== data[offset+2]) ink++
  }
  return ink > 500 && png
}

async function candidate(app, bin, caseId, run, start, editor, operations, boxes) {
  const proc = start('stdbuf', ['-oL', '-eL', bin, '--app-dir', app])
  // Welcome and Workspace can render concurrently. Keep complete lines by
  // surface; a Workspace pre-load frame must not replace Welcome geometry.
  const surfaces = new Map()
  let pending = ''
  let committedClicks = 0
  const prefix = 'emoon: layout '
  proc.stdout.setEncoding('utf8')
  proc.stdout.on('data', chunk => {
    const lines = (pending + chunk).split('\n')
    pending = lines.pop()
    for (const line of lines) {
      if (line.startsWith('emoon: dispatched click ')) committedClicks++
      if (!line.startsWith(prefix)) continue
      const rows = JSON.parse(line.slice(prefix.length))
      if (rows.some(r => r.id === 'api-key' || r.id === 'skip-key')) surfaces.set('welcome', rows)
      if (rows.some(r => r.id === 'root' || r.id === '@editor' || r.id === '@class:_panelTitle')) surfaces.set('workspace', rows)
    }
  })
  const latest = () => surfaces.get(caseId === 'D03' || caseId === 'D04' ? 'workspace' : 'welcome') ?? []
  const capture = image => {
    boxes.push(...latest())
    return PNG.sync.write(image)
  }
  const window = (w, h) => until(`emoon ${w}x${h}`, () => {
    if (proc.exitCode !== null || proc.signalCode) throw Error(`emoon exited before ${w}x${h} (${proc.exitCode ?? proc.signalCode})`)
    const ids = run('xdotool', 'search', '--onlyvisible', '--pid', String(proc.pid)).toString().trim().split('\n').filter(Boolean)
    return ids.find(id => run('xdotool', 'getwindowgeometry', id).includes(`Geometry: ${w}x${h}`))
  })
  const id = await window(600, 700)
  await until('Welcome renderer', () => proc.stdoutText.includes('path=lib/welcome/welcome.js'))
  const click = async (name, y) => {
    run('xdotool', 'windowraise', id, 'mousemove', '--window', id, '300', String(y), 'click', '1', 'mousemove', '1', '1')
    await until(`emoon ${name}`, () => proc.stdoutText.includes(`target=${name}`), 5000)
  }
  const first = await until('Welcome paint', () => frame(run, id, 600, 700))
  if (caseId === 'D01') return capture(first)
  await click('api-key', 596)
  const form = await until('key form paint', () => {
    const next = frame(run, id, 600, 700)
    return next && !next.data.equals(first.data) && next
  })
  if (caseId === 'D02') {
    await until('API form layout', () => latest().some(r => r.id === 'key-input' && r.width > 0))
    return capture(form)
  }
  await click('skip-key', 595)
  const main = await window(1280, 820)
  await until('Workspace paint', () => frame(run, main, 1280, 820))
  if (caseId === 'D04') {
    // Repeated suffixes (sidebar rows, groups and cards) need label identity.
    const visible = b => b.width>0 && b.height>0 && b.x<1280 && b.y<820 && b.x+b.width>0 && b.y+b.height>0
    const label = suffix => latest().find(b => b.id==='@class:'+suffix && visible(b) && b.text.trim()===pluginLabels[suffix])
    const editorReady = () => latest().some(b => b.id==='@editor' && visible(b)) && !label('_groupTitle')
    const navigate = async (name, target, ready) => {
      const b = await until(`emoon ${name} control`, target)
      const before = await until(`emoon before ${name}`, () => frame(run,main,1280,820))
      const previousClicks = committedClicks
      run('xdotool','windowfocus',main,'mousemove','--window',main,String(Math.round(b.x+b.width/2)),
        String(Math.round(b.y+b.height/2)),'click','1','mousemove','1','1')
      // Geometry is logged before ResizeObserver delivery and GPUI submission.
      // Wait for the click to commit and for X11 to leave the previous frame.
      await until(`emoon ${name}`, () => {
        if (!ready() || committedClicks === previousClicks) return false
        const after = frame(run,main,1280,820)
        return after && !after.data.equals(before.data)
      })
      operations.push({name,ok:true})
    }
    const plugins = () => label('_panelTitle')
    const opened = () => label('_pageTitle') && label('_groupTitle')
    await until('emoon initial editor', editorReady)
    await navigate('open plugins', plugins, opened)
    await navigate('leave plugins', () => latest().find(b => b.id==='@class:_sessionRow' && visible(b)), editorReady)
    await navigate('reopen plugins', plugins, opened)
    const png = await stableFrame('emoon plugins paint', () => {
      const image = opened() && frame(run,main,1280,820)
      return image && PNG.sync.write(image)
    })
    boxes.push(...Object.keys(pluginLabels).map(label).filter(Boolean))
    return png
  }
  const deadline = Date.now()+30000
  let field
  while (Date.now()<deadline && !(field=latest().find(b=>b.id==='@editor' && b.width>0 && b.height>0))) await delay(200)
  const ok = () => /editable-check id=\d+ matched=true/.test(proc.stdoutText)
  if (field) {
    run('xdotool','windowfocus',main,'mousemove','--window',main,String(Math.round(field.x+field.width/2)),String(Math.round(field.y+field.height/2)), 'click','1','type','--delay','150','emoon')
    const end = Date.now()+8000
    while (!ok() && Date.now()<end) await delay(200)
  }
  operations.push({name:'Workspace editable draft',ok:ok()})
  return capture(await until('Workspace after input', () => frame(run, main, 1280, 820)))
}

export async function desktop({ dshRoot, emoonBin, caseId, out }) {
  if (!['D01','D02','D03','D04'].includes(caseId)) throw Error(`Unknown desktop case ${caseId}`)
  const [width, height] = caseId === 'D03' || caseId === 'D04' ? [1280,820] : [600,700]
  const root = resolve(dshRoot), app = join(root, 'apps/desktop')
  return withDisplay(async ({ env, run, start }) => {
    const project = prepare(root, app, env)
    const profile = name => ({ ...environment(join(env.HOME, name)),
      LANG: caseId === 'D03' ? env.LANG : 'ja_JP.UTF-8', DISPLAY: env.DISPLAY, XAUTHORITY: env.XAUTHORITY, DSH_DESKTOP_DSH_DIR: project })
    const ref = await reference(app, profile('reference'), caseId, width, height)
    mkdirSync(out, { recursive: true })
    writeFileSync(join(out, 'reference.png'), ref.png)
    Object.assign(env, profile('candidate'))
    if (ref.editor) Object.assign(env,{EMOON_IPC_DIAGNOSTICS:'1',EMOON_TEST_EXPECT_EDITABLE:'emoon'})
    const operations = ['welcome', 'api-key', 'skip-key'].slice(0, Number(caseId.slice(1))).map(name => ({ name, ok: true }))
    env.EMOON_TEST_LAYOUT = '1'
    if (caseId==='D03') env.EMOON_TEST_CLASS_SUFFIXES = '_mainPanel,_sidebarCol'
    if (caseId==='D04') {
      env.EMOON_TEST_CLASS_SUFFIXES = [...Object.keys(pluginLabels),'_sessionRow'].join(',')
      env.EMOON_TEST_CLASS_TEXT = '1'
    }
    env.EMOON_COLOR_SCHEME = 'light'
    const boxes = []
    const actual = await candidate(app, resolve(emoonBin), caseId, run, start, ref.editor, operations, boxes)
    writeFileSync(join(out, 'candidate.png'), actual)
    save(join(out,'layout-reference.json'),ref.boxes)
    save(join(out,'layout-candidate.json'),boxes)
    return { width, height, operations, layout:boxes.length?layout(ref.boxes,boxes):null }
  })
}

export async function withDisplay(callback) {
  const base = mkdtempSync(join(tmpdir(), 'desktop-vrt-'))
  const children = []
  try {
    const env = environment(base)
    const run = (file, ...args) => {
      try { return execFileSync(file, args, { env, cwd: base, timeout: 5000, maxBuffer: 8 << 20 }) }
      catch (e) { if (file === 'xdotool' && args[0] === 'search' && e.status === 1) return Buffer.alloc(0); throw e }
    }
    const start = (file, args, diagnostic) => {
      const child = spawn(file, args, { env, cwd: env.HOME, detached: true, stdio: ['ignore','pipe', diagnostic ? 'pipe' : process.env.VRT_DEBUG ? 'inherit' : 'ignore'] })
      if (diagnostic) child.stderr.on('data',diagnostic)
      children.push(child)
      child.stdoutText = ''
      child.stdout.on('data', data => { child.stdoutText = (child.stdoutText + data).slice(-65536) })
      if (process.env.VRT_DEBUG && file === 'stdbuf') child.stdout.pipe(process.stderr, {end: false})
      child.on('error', e => { child.failed = e })
      return child
    }
    await display(env, run, start)
    return await callback({env, run, start})
  } catch (error) {
    throw children.find(child => child.failed)?.failed ?? error
  } finally {
    for (const child of children.reverse()) if (child.pid) {
      try { process.kill(-child.pid, 'SIGKILL') } catch (e) { if (e.code !== 'ESRCH') throw e }
    }
    rmSync(base, { recursive: true, force: true, maxRetries: 3 })
  }
}

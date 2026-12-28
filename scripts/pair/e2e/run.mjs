import { parseArgs } from 'node:util'
import { execFileSync, spawn } from 'node:child_process'
import { accessSync, constants, existsSync, mkdirSync, readFileSync, realpathSync, writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import { withDisplay, stopGroup } from '../x11.mjs'
import { capture } from './capture.mjs'
import { loadInjected, playwrightAt } from './injected.mjs'
import { catalog, exitCode, filters, junit, observe, report, sha256, validateSelection } from './results.mjs'

const usage = 'node e2e/run.mjs --app DIR --emoon FILE --out NEW_DIR [--case FILE[:LINE]]... ' +
  '[--fixture FILE] [--capture-only] [--repeat 1..20] [--lib-dir DIR] [--bin-dir DIR] [--setup TRUSTED.mjs]'
const read = name => JSON.parse(readFileSync(name, 'utf8'))
const hook = fileURLToPath(new URL('./hook.cjs', import.meta.url))
const steps = fileURLToPath(new URL('./steps.cjs', import.meta.url))

function flags(args) {
  const string = { type: 'string' }
  const { values: opts, tokens } = parseArgs({ args, tokens: true, options: {
    app: string, emoon: string, out: string, repeat: string, fixture: string, setup: string,
    'lib-dir': string, 'bin-dir': string, case: { ...string, multiple: true },
    'capture-only': { type: 'boolean' },
  } })
  if (tokens.filter(t => t.name !== 'case').length !== Object.keys(opts).filter(k => k !== 'case').length ||
      !opts.app || !opts.emoon || !opts.out) throw Error(usage)
  const repeat = Number(opts.repeat ?? 3)
  if (!Number.isInteger(repeat) || repeat < 1 || repeat > 20) throw Error(usage)
  const app = realpathSync(opts.app)
  const bin = realpathSync(opts.emoon)
  accessSync(bin, constants.X_OK)
  return {
    app, bin, repeat, out: resolve(opts.out), cases: opts.case ?? [],
    captureOnly: opts['capture-only'],
    fixture: opts.fixture && read(opts.fixture), setup: opts.setup && realpathSync(opts.setup),
    libraryDir: opts['lib-dir'] && realpathSync(opts['lib-dir']),
    binDir: opts['bin-dir'] && realpathSync(opts['bin-dir']),
  }
}

function pin({ app, bin, fixture }, engine) {
  const git = (...args) => execFileSync('git', ['-C', app, ...args], { encoding: 'utf8', stdio: 'pipe' }).trim()
  const metadata = {
    playwright: engine.version, injectedSha256: engine.sha, node: process.version,
    platform: process.platform, arch: process.arch, emoonSha256: sha256(readFileSync(bin)),
  }
  if (fixture) {
    const root = git('rev-parse', '--show-toplevel')
    const commit = git('rev-parse', 'HEAD')
    const tree = git('rev-parse', 'HEAD^{tree}')
    if (commit !== fixture.commit || tree !== fixture.tree || fixture.playwright !== engine.version ||
        app !== realpathSync(join(root, fixture.app)) || git('status', '--porcelain', '--untracked-files=no'))
      throw Error('Source revision, working tree, package or Playwright version differs from fixture')
    const lock = sha256(readFileSync(join(root, fixture.lock)))
    if (lock !== fixture.lockSha256) throw Error('Lockfile differs from fixture')
    const electron = read(join(app, 'node_modules/electron/package.json')).version
    if (electron !== fixture.electron) throw Error('Electron package differs from fixture')
    Object.assign(metadata, { commit, tree, lockSha256: lock, electron })
  }
  return metadata
}

function runTest(cli, env, app, args) {
  return new Promise((resolve, reject) => {
    // The raw reporter file is temporary. In particular, keep the app's
    // console, test paths, exception messages and trace archives private.
    const child = spawn(process.execPath, [cli, 'test', ...args], {
      cwd: app, env, stdio: 'ignore', detached: true,
    })
    const abort = () => { void stopGroup(child) }
    process.once('SIGINT', abort)
    process.once('SIGTERM', abort)
    child.once('error', reject)
    child.once('close', code => {
      process.off('SIGINT', abort)
      process.off('SIGTERM', abort)
      resolve(code ?? 2)
    })
  })
}

function display(opts, fn) {
  const scenario = { locale: 'C.UTF-8', steps: [{ size: [1152, 896] }] }
  return withDisplay(scenario, opts.libraryDir, async desktop => {
    const { home, env } = desktop
    if (opts.binDir) env.PATH = opts.binDir + ':' + env.PATH
    env.CI = 'true'
    env.XDG_SESSION_TYPE = 'x11'
    if (opts.setup) {
      const { setup } = await import(pathToFileURL(opts.setup).href)
      await setup({ home, env, app: opts.app })
    }
    return fn(desktop)
  })
}

async function play(opts, side, cases, list) {
  return display(opts, async ({ home, env }) => {
    const output = join(home, 'test-results')
    const raw = join(home, 'report.json')
    const proof = join(home, 'worker.ndjson')
    env.PLAYWRIGHT_JSON_OUTPUT_FILE = raw
    if (!list && side === 'candidate') {
      env.PAIR_EMOON = opts.bin
      env.PAIR_EVIDENCE = proof
      env.NODE_OPTIONS = '--require=' + JSON.stringify(hook)
    }
    const args = [list ? '--reporter=json' : '--reporter=json,' + steps,
      '--output', output, ...(list ? ['--list'] : []), ...filters(cases)]
    const status = await runTest(playwrightAt(opts.app).cli, env, opts.app, args)
    const json = existsSync(raw) ? read(raw) : null
    if (list) {
      if (status !== 0) throw Error('Upstream discovery failed')
      return catalog(json)
    }
    const events = [proof, join(home, 'steps.ndjson')].flatMap(file =>
      existsSync(file) ? readFileSync(file, 'utf8').trim().split('\n').filter(Boolean).map(JSON.parse) : [])
    const results = observe(opts.index, json, side, events, status, { requireSteps: true })
    results.launch = events.filter(e => ['loaded', 'transport'].includes(e.name) &&
      Number.isSafeInteger(e.worker) && Number.isSafeInteger(e.ms) && e.ms >= 0)
      .map(({ name, worker, ms }) => ({ name, worker, ms }))
    return results
  })
}

async function main() {
  const opts = flags(process.argv.slice(2))
  const engine = loadInjected(opts.app)
  const meta = pin(opts, engine)
  if (opts.captureOnly) {
    if (!opts.fixture?.capture?.views?.length || opts.cases.length) throw Error(usage)
    mkdirSync(opts.out, { mode: 0o700 })
    process.exitCode = await capture(opts, meta, display)
    return
  }
  if (!opts.cases.length && opts.fixture?.cases) opts.cases = opts.fixture.cases
  filters(opts.cases)
  const all = opts.index = await play(opts, 'reference', [], true)
  const selection = opts.cases.length ? await play(opts, 'reference', opts.cases, true) : all
  if (opts.fixture && (opts.fixture.tests !== all.size ||
      opts.fixture.catalogSha256 !== sha256(JSON.stringify([...all.values()]))))
    throw Error('Discovered upstream test catalog differs from fixture')
  validateSelection(all, selection, opts.cases)
  mkdirSync(opts.out, { mode: 0o700 })
  console.log('Selected %d / %d tests. Running %d pair(s).', selection.size, all.size, opts.repeat)
  const pairs = []
  for (let i = 0; i < opts.repeat; i++) {
    const pair = {}
    for (const side of ['reference', 'candidate']) {
      console.log('[%d/%d] %s', i + 1, opts.repeat, side)
      pair[side] = await play(opts, side, opts.cases, false)
      for (const id of pair[side].out.keys())
        if (!selection.has(id)) throw Error('Execution differs from selection')
    }
    pairs.push(pair)
    const result = report(all, selection, pairs, {
      ...meta, launch: pairs.map(p => p.candidate.launch), requestedRepeats: opts.repeat,
    })
    writeFileSync(join(opts.out, 'result.json'), JSON.stringify(result, null, 2) + '\n', { mode: 0o600 })
    writeFileSync(join(opts.out, 'result.xml'), junit(result), { mode: 0o600 })
    console.log(JSON.stringify(result.comparison))
    process.exitCode = exitCode(result)
  }
}

main().catch(error => {
  console.error(error.message)
  process.exitCode = 2
})

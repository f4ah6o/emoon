#!/usr/bin/env node
import { parseArgs } from 'node:util'
import { createHash } from 'node:crypto'
import { constants, accessSync, mkdirSync, readFileSync, createReadStream, realpathSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { pathToFileURL } from 'node:url'
import { execFileSync } from 'node:child_process'
import { readScenario, validate } from './scenario.mjs'
import { capture } from './capture.mjs'
import { analyze, exitCode, runDir, save, writeReport, packReport } from './report.mjs'

const usage = [
  'emoon-pair · Linux X11 · Node 22.18+',
  '  node cli.mjs check --scenario FILE',
  '  node cli.mjs run --scenario FILE --app DIR --electron FILE --emoon FILE --out NEW_DIR',
  '        [--setup TRUSTED.mjs] [--repeat 1..20] [--control electron|emoon] [--lib-dir DIR]',
  '  node cli.mjs score --input RESULT_DIR --out NEW_DIR',
  '        [--layout PX] [--motion PX] [--channel 0..255] [--pixel-ratio 0..1]',
  '  node cli.mjs pack --input RESULT_DIR --out NEW_FILE.html',
  'Exit 0 = matched, 1 = differences or instability, 2 = incomplete or invalid.',
].join('\n')
const json = (file) => JSON.parse(readFileSync(file, 'utf8'))
function flags(args, names, required) {
  const options = Object.fromEntries(names.map((key) => [key, { type: 'string' }]))
  const { values, tokens } = parseArgs({ args, options, tokens: true })
  if (tokens.length !== Object.keys(values).length) throw Error('Duplicate or invalid flags')
  for (const k of required) if (!values[k]) throw Error('Missing --' + k + '\n' + usage)
  return values
}
async function hash(file) {
  const h = createHash('sha256')
  for await (const chunk of createReadStream(file)) h.update(chunk)
  return h.digest('hex')
}
const revision = (dir) => {
  try {
    return execFileSync('git', ['-C', dir, 'rev-parse', 'HEAD'], {
      encoding: 'utf8',
      stdio: 'pipe',
      timeout: 3000,
    }).trim()
  } catch {
    return null
  } // A copied app or a source zip may have no repository.
}
function outputDir(file) {
  const dest = resolve(file)
  mkdirSync(dest, { mode: 0o700 })
  return dest
}
function finish(trace, src, dest, limits) {
  const report = analyze(trace, src, dest, limits)
  writeReport(dest, report)
  for (const run of report.runs) {
    for (const issue of run.errors) console.error('run ' + run.run + ': ' + issue)
    for (const step of run.steps) {
      const metrics = step.metrics
        ? ' RGB ' +
          (100 * step.metrics.ratio).toFixed(2) +
          '% · layout ' +
          step.maxLayout.toFixed(2) +
          'px · motion ' +
          step.maxMotion.toFixed(2) +
          'px'
        : ''
      console.log(run.run, step.id, step.status + metrics, ...step.errors)
    }
  }
  console.log(
    JSON.stringify({
      status: report.status,
      counts: report.counts,
      unstable: report.instability.length,
      report: join(dest, 'index.html'),
    }),
  )
  return exitCode(report)
}

async function run(args) {
  const opts = flags(
    args,
    ['app', 'out', 'electron', 'emoon', 'scenario', 'repeat', 'setup', 'lib-dir', 'control'],
    ['app', 'out', 'scenario'],
  )
  if (process.platform !== 'linux') throw Error('Playback requires Linux X11')
  const repeat = Number(opts.repeat ?? 1)
  if (!Number.isInteger(repeat) || repeat < 1 || repeat > 20) throw Error('Expected --repeat 1..20')
  if (opts.control !== undefined && !['electron', 'emoon'].includes(opts.control))
    throw Error('Expected --control electron or emoon')
  const engines = opts.control ? [opts.control, opts.control] : ['electron', 'emoon']
  const scenario = json(opts.scenario),
    s = validate(scenario)
  const app = realpathSync(opts.app)
  const pkg = json(join(app, 'package.json'))
  const versions = {
    runner: json(join(import.meta.dirname, 'package.json')).version,
    node: process.version,
    platform: process.platform,
    arch: process.arch,
    app: { name: pkg.name, version: pkg.version, revision: revision(app) },
    binaries: {},
  }
  const bins = {}
  for (const engine of new Set(engines)) {
    if (!opts[engine]) throw Error('Missing --' + engine)
    bins[engine] = realpathSync(opts[engine])
    accessSync(bins[engine], constants.X_OK)
    versions.binaries[engine] = await hash(bins[engine])
  }
  let setup
  if (opts.setup) {
    const file = realpathSync(opts.setup)
    versions.setup = await hash(file)
    setup = (await import(pathToFileURL(file).href)).setup
    if (typeof setup !== 'function') throw Error('Setup module must export setup({app,home,env})')
  }
  const libraryDir = opts['lib-dir'] && realpathSync(opts['lib-dir'])
  const dest = outputDir(opts.out)
  const trace = { schema: 1, scenario, versions, runs: [] }
  for (let n = 1; n <= repeat; n++) {
    const pair = {},
      dir = join(dest, runDir(n))
    mkdirSync(dir, { mode: 0o700 })
    for (const [i, side] of ['reference', 'candidate'].entries()) {
      const engine = engines[i]
      const params = { s, app, engine, bin: bins[engine], dir, side, libraryDir, setup, reference: pair.reference }
      console.error('[' + n + '/' + repeat + '] ' + side + ' (' + engine + ')')
      pair[side] = await capture({
        ...params,
        onStep: (f) => console.error('  ' + f.id + (f.complete ? '' : ' (incomplete)')),
      })
      if (pair[side].error) console.error(pair[side].error)
    }
    trace.runs.push(pair)
    save(join(dest, 'trace.json'), trace)
    // A launch failure should never create twenty identical retries.
    if (pair.reference.error || pair.candidate.error) break
  }
  return finish(trace, dest, dest)
}

export async function main([command, ...args]) {
  if (command === '--help' || command === 'help') {
    console.log(usage)
    return 0
  }
  if (command === 'check') {
    const opts = flags(args, ['scenario'], ['scenario'])
    const s = readScenario(opts.scenario)
    console.log(s.name + ' · ' + s.steps.length + ' steps')
    return 0
  }
  if (command === 'run') return run(args)
  if (command === 'pack') {
    const opts = flags(args, ['input', 'out'], ['input', 'out'])
    if (!/\.html?$/i.test(opts.out)) throw Error('Expected a new .html file')
    const src = realpathSync(opts.input),
      trace = json(join(src, 'trace.json'))
    const result = packReport(trace, src, opts.out)
    console.log(JSON.stringify({ status: result.status, file: resolve(opts.out) }))
    return exitCode(result)
  }
  if (command === 'score') {
    const opts = flags(args, ['input', 'out', 'layout', 'motion', 'channel', 'pixel-ratio'], ['input', 'out'])
    const src = realpathSync(opts.input),
      trace = json(join(src, 'trace.json'))
    const limits = {}
    for (const k of ['layout', 'motion', 'channel', 'pixel-ratio'])
      if (opts[k] !== undefined) {
        if (!opts[k].trim()) throw Error('Invalid --' + k)
        limits[k === 'pixel-ratio' ? 'pixelRatio' : k] = Number(opts[k])
      }
    validate({ ...trace.scenario, thresholds: { ...trace.scenario.thresholds, ...limits } })
    const dest = outputDir(opts.out)
    trace.scenario.thresholds = { ...trace.scenario.thresholds, ...limits }
    save(join(dest, 'trace.json'), trace)
    return finish(trace, src, dest)
  }
  throw Error(usage)
}

if (import.meta.main) {
  process.umask(0o077)
  try {
    process.exitCode = await main(process.argv.slice(2))
  } catch (e) {
    console.error(e.message)
    process.exitCode = 2
  }
}

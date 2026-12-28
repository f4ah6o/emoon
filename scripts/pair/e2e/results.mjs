// No Playwright stdout, exception strings, paths to artifacts, test data,
// commands, environment, screenshots or source snippets leave the profile.
import { createHash } from 'node:crypto'

export const statuses = ['PASS', 'DIFF', 'UNSUPPORTED', 'INFRA', 'FLAKY', 'NOT RUN']
export function sha256(input) {
  return createHash('sha256').update(input).digest('hex')
}

function* specs(suites) {
  for (const suite of suites ?? []) {
    yield* suite.specs ?? []
    yield* specs(suite.suites)
  }
}
function identity(spec, test) {
  if (!/^[a-zA-Z0-9_-]{1,128}$/.test(spec.id) || !Number.isInteger(spec.line) ||
      !Number.isInteger(spec.column) || !/^[A-Za-z0-9_.\/ -]{1,256}$/.test(spec.file) ||
      spec.file.startsWith('/') || spec.file.split('/').includes('..') ||
      !Number.isSafeInteger(test.timeout) || test.timeout < 0 ||
      !['passed', 'failed', 'skipped', 'timedOut', 'interrupted'].includes(test.expectedStatus))
    throw Error('Invalid or non-relative upstream spec')
  return {
    id: spec.id, file: spec.file, line: spec.line, column: spec.column,
    project: sha256(test.projectId ?? ''), title: sha256(spec.title),
    timeout: test.timeout, expected: test.expectedStatus,
  }
}
const key = item => item.project + ':' + item.id
export function filters(cases) {
  if (!Array.isArray(cases) || new Set(cases).size !== cases.length) throw Error('Invalid selection')
  return cases.map(value => {
    if (typeof value !== 'string' || !/^[a-zA-Z0-9_][a-zA-Z0-9_.\/-]*(?::[1-9]\d*)?$/.test(value) ||
        value.split('/').some(s => ['', '.', '..'].includes(s))) throw Error('Expected a spec file with optional line')
    const [file, line] = value.split(':')
    // Positional Playwright filters are regular expressions against absolute
    // paths. An unescaped basename may silently select a second suite.
    return '/' + file.replaceAll('.', '\\.') + '$' + (line ? ':' + line : '')
  })
}

export function validateSelection(index, selection, cases) {
  const matched = new Set()
  for (const [id, item] of selection) {
    if (JSON.stringify(item) !== JSON.stringify(index.get(id))) throw Error('Selection changed the upstream catalog')
    if (!cases.length) continue
    const matches = cases.filter(name => {
      const [file, line] = name.split(':')
      return (item.file === file || item.file.endsWith('/' + file)) && (!line || item.line === Number(line))
    })
    if (!matches.length) throw Error('Unexpected spec in selection')
    for (const match of matches) matched.add(match)
  }
  if (matched.size !== cases.length) throw Error('Some requested specs did not match')
}

export function catalog(list) {
  if (!list || list.errors?.length) throw Error('Upstream discovery failed')
  const found = new Map()
  for (const spec of specs(list.suites)) {
    for (const test of spec.tests) {
      const item = identity(spec, test)
      if (found.has(key(item))) throw Error('Ambiguous upstream test ID')
      found.set(key(item), item)
    }
  }
  if (!found.size) throw Error('No upstream tests discovered')
  return found
}

function classify(test, result, side, proof) {
  if (!result || result.status === 'skipped') return 'NOT RUN'
  if (result.status === 'interrupted') return 'INFRA'
  const text = [result.error, ...(result.errors ?? [])].map(e => e?.message ?? '').join('\n')
  if (text.includes('[PAIR_INFRA]')) return 'INFRA'
  if (side === 'candidate' && (text.includes('[PAIR_UNSUPPORTED]') ||
    /(?:page|app|locator|keyboard|mouse)\.[A-Za-z.]+ is not a function/.test(text))) return 'UNSUPPORTED'
  if (test.expectedStatus !== 'passed') return 'UNSUPPORTED'
  // Only the candidate must prove that the emoon worker intercepted launch.
  // A missing or incompatible hook must never count Electron as emoon.
  if (side === 'candidate' && !proof.has(result.workerIndex)) return 'INFRA'
  if (test.status === 'flaky') return 'FLAKY'
  if (result.status === 'passed' && test.status === 'expected') return 'PASS'
  return 'DIFF'
}

// A test can call test.setTimeout or test.skip at run time. Playwright
// reports that effective contract only after executing the spec. Preserve
// both forms and refuse parity when the two engines take different paths.
function sameSpec(listed, actual) {
  return listed && ['id', 'project', 'file', 'line', 'column', 'title'].every(k => listed[k] === actual[k])
}

function diagnosis(result, status) {
  if (status === 'PASS') return undefined
  if (status === 'NOT RUN') return 'skipped'
  if (status === 'FLAKY') return 'retry'
  const text = [result?.error, ...(result?.errors ?? [])].map(e => e?.message ?? '').join('\n')
  if (text.includes('[PAIR_INFRA]')) return 'driver-infrastructure'
  if (text.includes('[PAIR_UNSUPPORTED]')) return 'driver-operation'
  if (result?.status === 'timedOut') return 'test-timeout'
  if (/expect\(|Expected:|Expected string|Expected pattern/.test(text)) return 'assertion'
  if (/timeout|timed out/i.test(text)) return 'operation-timeout'
  if (/is not a function|is not defined/.test(text)) return 'missing-api'
  if (/closed|exited/.test(text)) return 'closed'
  return status === 'INFRA' ? 'missing-proof' : 'exception'
}

export function observe(index, raw, side, events = [], exit = 0, options = {}) {
  if (!['reference', 'candidate'].includes(side)) throw Error('Unknown engine')
  const proof = new Set(events.filter(e => e.name === 'transport' &&
    Number.isSafeInteger(e.worker) && e.worker >= 0).map(e => e.worker))
  const out = new Map()
  for (const spec of specs(raw?.suites)) {
    for (const test of spec.tests) {
      const item = identity(spec, test)
      const id = key(item)
      if (out.has(id) || !sameSpec(index.get(id), item))
        throw Error('Upstream test ID or contract changed')
      const results = test.results ?? []
      const last = results.at(-1)
      const status = classify(test, last, side, proof)
      const ms = Number.isFinite(last?.duration) && last.duration >= 0 ? Math.round(last.duration) : null
      const counts = events.filter(e => e.name === 'assertions' && e.id === item.id &&
        e.worker === last?.workerIndex && e.retry === last?.retry && Number.isSafeInteger(e.count) &&
        e.count >= 0 && /^[a-f0-9]{64}$/.test(e.hash))
      const record = { status, ms, attempts: results.length, timeout: item.timeout,
        expected: item.expected, reason: diagnosis(last, status) }
      if (counts.length === 1) {
        record.assertions = counts[0].count
        record.assertionSha256 = counts[0].hash
      } else if (options.requireSteps && status === 'PASS') {
        record.status = 'INFRA'
        record.reason = 'missing-assertion-record'
      }
      out.set(id, record)
    }
  }
  const bad = !raw || !!raw.errors?.length ||
    (exit !== 0 && ![...out.values()].some(r => ['DIFF', 'INFRA', 'FLAKY', 'UNSUPPORTED'].includes(r.status)))
  if (bad) {
    for (const [id, result] of out)
      if (result.status === 'PASS') out.set(id, { ...result, status: 'INFRA', reason: 'runner-error' })
  }
  return { out, bad }
}

export function aggregate(results) {
  if (!results.length) return 'NOT RUN'
  const observed = new Set(results.map(result => result.status))
  if (observed.size === 1) return results[0].status
  if (observed.has('INFRA') || observed.has('NOT RUN')) return 'INFRA'
  if (observed.has('UNSUPPORTED')) return 'UNSUPPORTED'
  return 'FLAKY'
}
export function compare(reference, candidate) {
  const oracle = aggregate(reference)
  const target = aggregate(candidate)
  if (target === 'NOT RUN' || oracle === 'NOT RUN') return 'NOT RUN'
  if (oracle === 'FLAKY') return 'FLAKY'
  if (oracle !== 'PASS') return oracle === 'UNSUPPORTED' ? 'UNSUPPORTED' : 'INFRA'
  if (reference.length !== candidate.length) return 'INFRA'
  if (reference.some((r, i) => r.timeout !== candidate[i].timeout || r.expected !== candidate[i].expected))
    return 'INFRA'
  if (target === 'PASS' && reference.some((r, i) => r.assertionSha256 !== candidate[i].assertionSha256 ||
    r.assertions !== candidate[i].assertions)) return 'DIFF'
  return target
}

export function counts(rows, field) {
  return Object.fromEntries(statuses.map(s => [s, rows.filter(row => row[field] === s).length]))
}

export function report(index, selection, runs, metadata) {
  const selected = new Set(selection.keys())
  if ([...selected].some(id => !index.has(id))) throw Error('Unknown selection')
  if (!runs.length || !selected.size) throw Error('No runs or selection')
  const tests = []
  for (const [id, item] of index) {
    const collect = side => selected.has(id) ? runs.map(run =>
      run[side].out.get(id) ?? { status: 'INFRA', ms: null, attempts: 0 }) : []
    const reference = collect('reference')
    const candidate = collect('candidate')
    tests.push({ ...item, reference, candidate,
      oracle: aggregate(reference), emoon: aggregate(candidate), status: compare(reference, candidate) })
  }
  const infrastructure = runs.some(r => r.reference.bad || r.candidate.bad)
  return {
    schema: 1, metadata, total: tests.length, selected: selected.size, repeat: runs.length, infrastructure,
    catalogSha256: sha256(JSON.stringify([...index.values()])),
    oracle: counts(tests, 'oracle'), emoon: counts(tests, 'emoon'), comparison: counts(tests, 'status'), tests,
  }
}

export function exitCode(result) {
  const c = result.comparison
  if (result.infrastructure || c.INFRA || c.UNSUPPORTED || c['NOT RUN'] > result.total - result.selected) return 2
  return c.PASS === result.selected ? 0 : 1
}

const esc = s => String(s).replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;')
export function junit(result) {
  const onlyReference = result.kind === 'upstream-oracle'
  const c = onlyReference ? result.oracle : result.comparison
  const title = onlyReference ? 'Upstream Electron' : 'Electron parity'
  const root = '<testsuite name="' + title + '" tests="' + result.total + '" failures="' + (c.DIFF + c.FLAKY) +
    '" errors="' + c.INFRA + '" skipped="' + (c.UNSUPPORTED + c['NOT RUN']) + '">'
  const rows = result.tests.map(test => {
    const { status } = test
    const tag = status === 'PASS' ? '' :
      status === 'INFRA' ? 'error' : ['DIFF', 'FLAKY'].includes(status) ? 'failure' : 'skipped'
    const body = tag ? '<' + tag + ' type="' + status + '" message="' + status + '"/>' : ''
    const time = (onlyReference ? test.reference : test.candidate).reduce((sum, r) => sum + (r.ms ?? 0), 0) / 1000
    return '  <testcase classname="' + esc(test.file) + '" name="' + test.id +
      '" line="' + test.line + '" time="' + time + '">' + body + '</testcase>'
  })
  return ['<?xml version="1.0" encoding="UTF-8"?>', root, ...rows, '</testsuite>', ''].join('\n')
}

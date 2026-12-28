// Convert unmodified upstream JSON reporter output into a shareable
// reference inventory. No candidate is run or scored by this command.
import { parseArgs } from 'node:util'
import { readFileSync, mkdirSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { aggregate, catalog, counts, junit, observe, sha256 } from './results.mjs'

const string = { type: 'string' }
const { values: opts } = parseArgs({ options: {
  fixture: string, list: string, report: { ...string, multiple: true }, out: string,
} })
if (!opts.fixture || !opts.list || !opts.report?.length || !opts.out)
  throw Error('Use --fixture FILE --list FILE --report FILE [--report FILE]... --out NEW_DIR')
const read = path => JSON.parse(readFileSync(path, 'utf8'))
const fixture = read(opts.fixture)
const index = catalog(read(opts.list))
const catalogSha256 = sha256(JSON.stringify([...index.values()]))
if (index.size !== fixture.tests || catalogSha256 !== fixture.catalogSha256)
  throw Error('Oracle catalog differs from the pinned fixture')
const seen = new Set()
const runs = opts.report.map(path => {
  const raw = read(path)
  const digest = sha256(JSON.stringify(raw))
  if (seen.has(digest)) throw Error('Repeated input is not an independent run')
  seen.add(digest)
  const run = observe(index, raw, 'reference')
  if (run.out.size !== index.size || run.bad) throw Error('Incomplete or invalid upstream report')
  const ms = raw.stats?.duration
  return { out: run.out, durationMs: Number.isFinite(ms) && ms >= 0 ? Math.round(ms) : null }
})
const tests = [...index].map(([key, item]) => {
  const reference = runs.map(run => run.out.get(key))
  return { ...item, reference, status: aggregate(reference) }
})
const { commit, tree, lockSha256, playwright, electron } = fixture
const result = {
  schema: 1, kind: 'upstream-oracle', fixture: { commit, tree, lockSha256, playwright, electron },
  total: index.size, catalogSha256, repeat: runs.length,
  runs: runs.map(({ out, durationMs }) => ({ durationMs, ...counts([...out.values()], 'status') })),
  oracle: counts(tests, 'status'), tests,
}
mkdirSync(opts.out, { mode: 0o700 })
writeFileSync(join(opts.out, 'oracle.json'), JSON.stringify(result, null, 2) + '\n', { mode: 0o600 })
writeFileSync(join(opts.out, 'oracle.xml'), junit(result), { mode: 0o600 })
console.log(JSON.stringify({ runs: result.runs, oracle: result.oracle }))
if (result.oracle.INFRA || result.oracle.UNSUPPORTED) process.exitCode = 2
else if (result.oracle.DIFF || result.oracle.FLAKY) process.exitCode = 1

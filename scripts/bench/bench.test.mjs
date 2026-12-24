import test from 'node:test'
import assert from 'node:assert/strict'
import { analyzeEntries, classifyPath, extractPackageName, parseReadelfSections } from './distribution.mjs'
import {
  parseKbField,
  parseSmapsRollup,
  parseStatusFields,
  parseProcStat,
  parseProcStatCpuTicks,
  sampleProcessTree,
  summarizeSamples,
} from './memory.mjs'
import { compareMetric, compareSeries, stats } from './compare.mjs'

function makeMockProcFs(tree) {
  return {
    readdirSync(path) {
      if (path === '/proc') return Object.keys(tree)
      const m = /^\/proc\/(\d+)\/fd$/.exec(path)
      if (m && tree[m[1]]?.fds !== undefined) return Array.from({ length: tree[m[1]].fds }, (_, i) => String(i))
      const err = new Error('ENOENT')
      err.code = 'ENOENT'
      throw err
    },
    readFileSync(path) {
      const m = /^\/proc\/(\d+)\/(status|smaps_rollup|stat|cmdline)$/.exec(path)
      if (m && tree[m[1]] && tree[m[1]][m[2]] !== undefined) {
        const v = tree[m[1]][m[2]]
        if (v instanceof Error) throw v
        return v
      }
      const err = new Error('ENOENT')
      err.code = 'ENOENT'
      throw err
    },
    readlinkSync(path) {
      const m = /^\/proc\/(\d+)\/exe$/.exec(path)
      if (m && tree[m[1]]?.exe !== undefined) return tree[m[1]].exe
      const err = new Error('ENOENT')
      err.code = 'ENOENT'
      throw err
    },
  }
}

test('distribution: classifyPath and extractPackageName', () => {
  assert.equal(classifyPath('resources/app/node_modules/foo/index.js'), 'javascript')
  assert.equal(classifyPath('resources/app/node_modules/foo/index.d.ts'), 'typescript-defs')
  assert.equal(classifyPath('resources/app/node_modules/foo/index.js.map'), 'sourcemaps')
  assert.equal(classifyPath('resources/app/node_modules/foo/addon.node'), 'native-addon')
  assert.equal(extractPackageName('resources/app/node_modules/@scope/pkg/lib/a.js'), '@scope/pkg')
  assert.equal(extractPackageName('resources/app/node_modules/lodash/fp.js'), 'lodash')
  assert.equal(extractPackageName('resources/runtime/node-mbt'), '<root>/resources/runtime')
})

test('distribution: analyzeEntries detects exact SHA-256 duplicates', () => {
  const entries = [
    { path: 'resources/app/node_modules/a/index.js', size: 1000, compressedLength: 400, sha256: 'aa'.repeat(32), executable: false },
    { path: 'resources/app/node_modules/b/index.js', size: 1000, compressedLength: 400, sha256: 'aa'.repeat(32), executable: false },
    { path: 'resources/app/node_modules/c/readme.md', size: 500, compressedLength: 200, sha256: 'bb'.repeat(32), executable: false },
  ]
  const res = analyzeEntries(entries)
  assert.equal(res.totalUncompressedBytes, 2500)
  assert.equal(res.totalCompressedBytes, 1000)
  assert.equal(res.uniqueContentCount, 2)
  assert.equal(res.duplicates.groupCount, 1)
  assert.equal(res.duplicates.extraFileCount, 1)
  assert.equal(res.duplicates.wastedUncompressedBytes, 1000)
  assert.equal(res.duplicates.wastedCompressedBytes, 400)
})

test('distribution: parseReadelfSections extracts sorted sections', () => {
  const sample = [
    '  [ 1] .interp           PROGBITS        0000000000000318 000318 00001c 00   A  0   0  1',
    '  [16] .text             PROGBITS        0000000000401000 401000 001000 00  AX  0   0 16',
    '  [20] .rodata           PROGBITS        0000000000501000 501000 002000 00   A  0   0 16',
  ].join('\n')
  const secs = parseReadelfSections(sample)
  assert.equal(secs.length, 3)
  assert.equal(secs[0].name, '.rodata')
  assert.equal(secs[0].bytes, 0x2000)
  assert.equal(secs[1].name, '.text')
})

test('memory: parseStatusFields, parseSmapsRollup, and parseProcStat', () => {
  const status = 'Name:\temoon\nPPid:\t12\nVmSize:\t204800 kB\nVmHWM:\t102400 kB\nVmRSS:\t90000 kB\nThreads:\t8\n'
  const st = parseStatusFields(status)
  assert.equal(st.name, 'emoon')
  assert.equal(st.ppid, 12)
  assert.equal(st.rssKb, 90000)
  assert.equal(st.vmHwmKb, 102400)
  assert.equal(st.threads, 8)

  const rollup = 'Rss:                90000 kB\nPss:                70000 kB\nPss_Anon:           60000 kB\nPss_File:           10000 kB\nPrivate_Dirty:      58000 kB\n'
  const sm = parseSmapsRollup(rollup)
  assert.equal(sm.pssKb, 70000)
  assert.equal(sm.pssAnonKb, 60000)
  assert.equal(sm.privateDirtyKb, 58000)

  const statLine = '1234 (emoon (main) v2) S 12 12 12 0 -1 4194304 100 0 0 0 250 40 0 0 20 0 8 0 987654 0'
  const parsed = parseProcStat(statLine)
  assert.equal(parsed.utimeTicks, 250)
  assert.equal(parsed.stimeTicks, 40)
  assert.equal(parsed.startTimeTicks, 987654)
  const cpu = parseProcStatCpuTicks(statLine)
  assert.equal(cpu.utimeTicks, 250)
  assert.equal(cpu.stimeTicks, 40)
})

// Negative Test 1: smaps_rollup unreadable must NEVER fall back to VmRSS
test('memory negative 1: unreadable smaps_rollup sets pssKb=null and never falls back to VmRSS', () => {
  const eacces = Object.assign(new Error('EACCES'), { code: 'EACCES' })
  const procFs = makeMockProcFs({
    100: {
      status: 'Name:\tdsh-candidate\nPPid:\t1\nVmRSS:\t90000 kB\nVmHWM:\t95000 kB\nThreads:\t4\n',
      smaps_rollup: eacces,
      stat: '100 (dsh-candidate) S 1 1 1 0 -1 0 0 0 0 0 10 5 0 0 20 0 4 0 50000 0',
      exe: '/tmp/dsh-candidate',
      cmdline: '/tmp/dsh-candidate',
      fds: 10,
    },
  })
  const snap = sampleProcessTree(100, 0, { procFs, rootIsTarget: true })
  assert.equal(snap.procs[0].rssKb, 90000)
  assert.equal(snap.procs[0].pssKb, null)
  assert.equal(snap.procs[0].pssSource, 'unavailable')
  assert.equal(snap.procs[0].smapsError, 'EACCES')
  assert.equal(snap.coverage, 'missing')
  assert.equal(snap.totalPssKb, null)
})

// Negative Test 2: partial smaps_rollup coverage must NOT fabricate complete totalPssKb
test('memory negative 2: partial smaps_rollup coverage yields coverage=partial and totalPssKb=null', () => {
  const eacces = Object.assign(new Error('EACCES'), { code: 'EACCES' })
  const procFs = makeMockProcFs({
    100: {
      status: 'Name:\tdsh-candidate\nPPid:\t1\nVmRSS:\t50000 kB\nVmHWM:\t60000 kB\nThreads:\t2\n',
      smaps_rollup: 'Rss: 50000 kB\nPss: 40000 kB\nPss_Anon: 30000 kB\nPss_File: 10000 kB\nPrivate_Dirty: 25000 kB\n',
      stat: '100 (dsh-candidate) S 1 1 1 0 -1 0 0 0 0 0 10 5 0 0 20 0 2 0 1000 0',
      exe: '/tmp/dsh-candidate',
      cmdline: '/tmp/dsh-candidate',
      fds: 5,
    },
    101: {
      status: 'Name:\tnode-mbt\nPPid:\t100\nVmRSS:\t20000 kB\nVmHWM:\t25000 kB\nThreads:\t1\n',
      smaps_rollup: eacces,
      stat: '101 (node-mbt) S 100 100 100 0 -1 0 0 0 0 0 5 2 0 0 20 0 1 0 1050 0',
      exe: '/tmp/node-mbt',
      cmdline: '/tmp/node-mbt',
      fds: 4,
    },
  })
  const snap = sampleProcessTree(100, 0, { procFs, rootIsTarget: true })
  assert.equal(snap.coverage, 'partial')
  assert.equal(snap.smapsReadableCount, 1)
  assert.equal(snap.totalPssKb, null)
  assert.equal(snap.knownPssKb, 40000)
  const summary = summarizeSamples([snap])
  assert.equal(summary.coverage, 'partial')
  assert.equal(summary.peakPssKb, null)
})

// Negative Test 3: missing kB fields return null, never 0
test('memory negative 3: missing kB fields return null instead of 0', () => {
  assert.equal(parseKbField('Rss: 100 kB\n', 'Pss'), null)
  const sm = parseSmapsRollup('Rss: 100 kB\n')
  assert.equal(sm.rssKb, 100)
  assert.equal(sm.pssKb, null)
  assert.equal(sm.privateDirtyKb, null)
  const st = parseStatusFields('Name:\tfoo\nPPid:\t1\n')
  assert.equal(st.rssKb, null)
  assert.equal(st.vmHwmKb, null)
})

// Negative Test 4: PID reuse distinguished by (pid, startTimeTicks)
test('memory negative 4: PID reuse with different startTimeTicks creates distinct processKey', () => {
  const mkFs = (startTicks) => makeMockProcFs({
    200: {
      status: 'Name:\tdsh-candidate\nPPid:\t1\nVmRSS:\t10000 kB\nVmHWM:\t10000 kB\nThreads:\t1\n',
      smaps_rollup: 'Rss: 10000 kB\nPss: 8000 kB\nPss_Anon: 7000 kB\nPss_File: 1000 kB\nPrivate_Dirty: 6000 kB\n',
      stat: `200 (dsh-candidate) S 1 1 1 0 -1 0 0 0 0 0 1 1 0 0 20 0 1 0 ${startTicks} 0`,
      exe: '/tmp/dsh-candidate',
      cmdline: '/tmp/dsh-candidate',
      fds: 3,
    },
  })
  const s1 = sampleProcessTree(200, 0, { procFs: mkFs(11111), rootIsTarget: true })
  const s2 = sampleProcessTree(200, 100, { procFs: mkFs(22222), rootIsTarget: true })
  assert.notEqual(s1.procs[0].processKey, s2.procs[0].processKey)
  assert.equal(summarizeSamples([s1, s2]).uniqueProcessKeys, 2)
})

// Negative Test 5: non-concurrent VmHWM is NOT summed as tree peak
test('memory negative 5: VmHWM is never summed across processes into tree peak', () => {
  const procFs = makeMockProcFs({
    100: {
      status: 'Name:\tdsh-candidate\nPPid:\t1\nVmRSS:\t50000 kB\nVmHWM:\t200000 kB\nThreads:\t1\n',
      smaps_rollup: 'Rss: 50000 kB\nPss: 40000 kB\nPss_Anon: 30000 kB\nPss_File: 10000 kB\nPrivate_Dirty: 25000 kB\n',
      stat: '100 (dsh-candidate) S 1 1 1 0 -1 0 0 0 0 0 1 1 0 0 20 0 1 0 100 0',
      exe: '/tmp/dsh-candidate',
      cmdline: '/tmp/dsh-candidate',
      fds: 3,
    },
    101: {
      status: 'Name:\tnode-mbt\nPPid:\t100\nVmRSS:\t30000 kB\nVmHWM:\t180000 kB\nThreads:\t1\n',
      smaps_rollup: 'Rss: 30000 kB\nPss: 25000 kB\nPss_Anon: 20000 kB\nPss_File: 5000 kB\nPrivate_Dirty: 15000 kB\n',
      stat: '101 (node-mbt) S 100 100 100 0 -1 0 0 0 0 0 1 1 0 0 20 0 1 0 120 0',
      exe: '/tmp/node-mbt',
      cmdline: '/tmp/node-mbt',
      fds: 3,
    },
  })
  const snap = sampleProcessTree(100, 0, { procFs, rootIsTarget: true })
  assert.equal(snap.maxProcessVmHwmKb, 200000) // max, NOT 380000 sum
  assert.equal(snap.totalRssKb, 80000)
  assert.equal(snap.totalPssKb, 65000)
})

// Negative Test 6: Scope 1 (target emoon+node-mbt) isolated from Scope 2 (node d05.mjs + Xvfb)
test('memory negative 6: Scope 1 isolates emoon+child from d05 harness and Xvfb', () => {
  const procFs = makeMockProcFs({
    10: {
      status: 'Name:\tnode\nPPid:\t1\nVmRSS:\t500000 kB\nVmHWM:\t1200000 kB\nThreads:\t8\n',
      smaps_rollup: 'Rss: 500000 kB\nPss: 460000 kB\nPss_Anon: 450000 kB\nPss_File: 10000 kB\nPrivate_Dirty: 440000 kB\n',
      stat: '10 (node) S 1 1 1 0 -1 0 0 0 0 0 1 1 0 0 20 0 8 0 100 0',
      exe: '/usr/bin/node',
      cmdline: 'node scripts/vrt/d05.mjs',
      fds: 20,
    },
    11: {
      status: 'Name:\tXvfb\nPPid:\t10\nVmRSS:\t40000 kB\nVmHWM:\t40000 kB\nThreads:\t1\n',
      smaps_rollup: 'Rss: 40000 kB\nPss: 35000 kB\nPss_Anon: 30000 kB\nPss_File: 5000 kB\nPrivate_Dirty: 30000 kB\n',
      stat: '11 (Xvfb) S 10 10 10 0 -1 0 0 0 0 0 1 1 0 0 20 0 1 0 101 0',
      exe: '/usr/bin/Xvfb',
      cmdline: 'Xvfb :99',
      fds: 10,
    },
    12: {
      status: 'Name:\tdsh-candidate\nPPid:\t10\nVmRSS:\t300000 kB\nVmHWM:\t320000 kB\nThreads:\t12\n',
      smaps_rollup: 'Rss: 300000 kB\nPss: 280000 kB\nPss_Anon: 250000 kB\nPss_File: 30000 kB\nPrivate_Dirty: 240000 kB\n',
      stat: '12 (dsh-candidate) S 10 10 10 0 -1 0 0 0 0 0 1 1 0 0 20 0 12 0 102 0',
      exe: '/work/dist/dsh-candidate',
      cmdline: '/work/dist/dsh-candidate',
      fds: 30,
    },
    13: {
      status: 'Name:\tnode-mbt\nPPid:\t12\nVmRSS:\t20000 kB\nVmHWM:\t22000 kB\nThreads:\t4\n',
      smaps_rollup: 'Rss: 20000 kB\nPss: 18000 kB\nPss_Anon: 15000 kB\nPss_File: 3000 kB\nPrivate_Dirty: 14000 kB\n',
      stat: '13 (node-mbt) S 12 12 12 0 -1 0 0 0 0 0 1 1 0 0 20 0 4 0 103 0',
      exe: '/cache/resources/runtime/node-mbt',
      cmdline: '/cache/resources/runtime/node-mbt --node-mbt-compat=dsh',
      fds: 12,
    },
  })
  const snap = sampleProcessTree(10, 0, { procFs, targetBin: '/work/dist/dsh-candidate' })
  assert.equal(snap.scopes.target.processCount, 2)
  assert.equal(snap.scopes.target.totalPssKb, 298000)
  assert.equal(snap.scopes.target.totalRssKb, 320000)
  assert.equal(snap.scopes.harness.processCount, 2)
  assert.equal(snap.scopes.harness.totalPssKb, 495000)
  assert.equal(snap.scopes.full.processCount, 4)
  assert.equal(snap.scopes.full.totalPssKb, 793000)
})

// Negative Test 7: empty sample set yields coverage=missing and null peaks (never 0)
test('memory negative 7: empty sample set returns null peaks and coverage=missing', () => {
  const sum = summarizeSamples([])
  assert.equal(sum.sampleCount, 0)
  assert.equal(sum.coverage, 'missing')
  assert.equal(sum.peakPssKb, null)
  assert.equal(sum.peakRssKb, null)
})

// Negative Test 8 & 9: compareSeries refuses deltaPct on partial/missing coverage
test('compare negative 8 & 9: compareSeries refuses improvement % when coverage is partial or missing', () => {
  const baseRuns = [{ memory: { coverage: 'complete', peakPssKb: 1000000, peakPrivateDirtyKb: 900000, scopes: { target: { coverage: 'complete', peakPssKb: 600000, peakPrivateDirtyKb: 500000, peakRssKb: 650000 } } } }]
  const candPartial = [{ memory: { coverage: 'partial', peakPssKb: 500000, peakPrivateDirtyKb: 450000, scopes: { target: { coverage: 'missing', peakPssKb: null, peakPrivateDirtyKb: null, peakRssKb: 550000 } } } }]
  const rows = compareSeries(baseRuns, candPartial)
  const fullPss = rows.find((r) => r.name === 'Peak PSS (smaps_rollup)')
  const targetPss = rows.find((r) => r.name === 'Scope 1 Target Peak PSS')
  assert.equal(fullPss.deltaPct, null)
  assert.equal(fullPss.invalidReason, 'incomplete_coverage')
  assert.equal(targetPss.deltaPct, null)
  assert.equal(targetPss.invalidReason, 'incomplete_coverage')
})

// Negative Test 10: omitted coverage field must be treated as missing, never complete
test('compare negative 10: omitted coverage field is treated as missing and blocks deltaPct', () => {
  const legacyBase = [{ memory: { peakPssKb: 1000000, scopes: { target: { peakPssKb: 600000 } } } }]
  const legacyCand = [{ memory: { peakPssKb: 800000, scopes: { target: { peakPssKb: 500000 } } } }]
  const rows = compareSeries(legacyBase, legacyCand)
  const fullPss = rows.find((r) => r.name === 'Peak PSS (smaps_rollup)')
  const targetPss = rows.find((r) => r.name === 'Scope 1 Target Peak PSS')
  assert.equal(fullPss.baseCoverage, 'missing')
  assert.equal(fullPss.candCoverage, 'missing')
  assert.equal(fullPss.deltaPct, null)
  assert.equal(fullPss.invalidReason, 'incomplete_coverage')
  assert.equal(targetPss.baseCoverage, 'missing')
  assert.equal(targetPss.deltaPct, null)
  assert.equal(targetPss.invalidReason, 'incomplete_coverage')
})

// Negative Test 11: harness wrapper passing --target-bin in cmdline must stay in Scope 2
test('memory negative 11: harness passing --target-bin in cmdline is NOT misclassified as Scope 1 target', () => {
  const procFs = makeMockProcFs({
    50: {
      status: 'Name:\tnode\nPPid:\t1\nVmRSS:\t80000 kB\nVmHWM:\t90000 kB\nThreads:\t4\n',
      smaps_rollup: 'Rss: 80000 kB\nPss: 70000 kB\nPss_Anon: 60000 kB\nPss_File: 10000 kB\nPrivate_Dirty: 55000 kB\n',
      stat: '50 (node) S 1 1 1 0 -1 0 0 0 0 0 1 1 0 0 20 0 4 0 500 0',
      exe: '/usr/bin/node',
      cmdline: 'node scripts/bench/memory.mjs --target-bin /work/dist/dsh-candidate --out out.json',
      fds: 10,
    },
    51: {
      status: 'Name:\tdsh-candidate\nPPid:\t50\nVmRSS:\t200000 kB\nVmHWM:\t210000 kB\nThreads:\t8\n',
      smaps_rollup: 'Rss: 200000 kB\nPss: 180000 kB\nPss_Anon: 150000 kB\nPss_File: 30000 kB\nPrivate_Dirty: 140000 kB\n',
      stat: '51 (dsh-candidate) S 50 50 50 0 -1 0 0 0 0 0 1 1 0 0 20 0 8 0 505 0',
      exe: '/work/dist/dsh-candidate',
      cmdline: '/work/dist/dsh-candidate',
      fds: 20,
    },
  })
  const snap = sampleProcessTree(50, 0, { procFs, targetBin: '/work/dist/dsh-candidate' })
  assert.equal(snap.scopes.target.processCount, 1)
  assert.equal(snap.scopes.target.totalPssKb, 180000)
  assert.equal(snap.scopes.harness.processCount, 1)
  assert.equal(snap.scopes.harness.totalPssKb, 70000)
})

test('compare: stats and compareSeries calculate medians, mean, stdev, and deltas', () => {
  const s = stats([100, 300, 200])
  assert.equal(s.min, 100)
  assert.equal(s.median, 200)
  assert.equal(s.mean, 200)
  assert.equal(s.stdev, 100)
  assert.equal(s.max, 300)

  const m = compareMetric('Startup', 'ms', [1000, 1200, 1100], [500, 600, 550])
  assert.equal(m.delta, -550)
  assert.equal(m.deltaPct, -50)

  const rows = compareSeries(
    [{ coldLaunchMs: 10000, d05: { startupMs: 12000 } }],
    [{ coldLaunchMs: 5000, d05: { startupMs: 6000 } }],
  )
  const cold = rows.find((r) => r.name === 'Cold launch')
  assert.equal(cold.deltaPct, -50)
})

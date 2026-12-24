import test from 'node:test'
import assert from 'node:assert/strict'
import { analyzeEntries, classifyPath, extractPackageName, parseReadelfSections } from './distribution.mjs'
import { parseSmapsRollup, parseStatusFields, parseProcStatCpuTicks, summarizeSamples } from './memory.mjs'
import { compareMetric, compareSeries, stats } from './compare.mjs'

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

test('memory: parseStatusFields, parseSmapsRollup, and parseProcStatCpuTicks', () => {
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

  const statLine = '1234 (emoon (main)) S 12 12 12 0 -1 4194304 100 0 0 0 250 40 0 0 20 0 8 0 1000'
  const cpu = parseProcStatCpuTicks(statLine)
  assert.equal(cpu.utimeTicks, 250)
  assert.equal(cpu.stimeTicks, 40)

  const sum = summarizeSamples([
    { totalRssKb: 100, totalPssKb: 80, totalPssAnonKb: 60, totalPrivateDirtyKb: 50, totalVmHwmKb: 110, totalFds: 20, processCount: 2 },
    { totalRssKb: 140, totalPssKb: 110, totalPssAnonKb: 90, totalPrivateDirtyKb: 70, totalVmHwmKb: 150, totalFds: 25, processCount: 2 },
  ])
  assert.equal(sum.peakPssKb, 110)
  assert.equal(sum.peakRssKb, 140)
})

test('compare: stats and compareSeries calculate medians and deltas', () => {
  const s = stats([100, 300, 200])
  assert.equal(s.min, 100)
  assert.equal(s.median, 200)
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

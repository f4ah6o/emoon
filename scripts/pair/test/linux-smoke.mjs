// An opt-in end-to-end test. Use trusted binaries and an unprivileged user.
import assert from 'node:assert/strict'
import { execFileSync, spawn, spawnSync } from 'node:child_process'
import { mkdtempSync, readFileSync, realpathSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import { readScenario } from '../scenario.mjs'
import { digest, stopGroup, until, withDisplay } from '../x11.mjs'

const root = resolve(import.meta.dirname, '..')
const scenario = join(root, 'examples/scroll.json')
const app = join(root, 'examples/scroll-app')
const s = readScenario(scenario)
const { EMOON_BIN, ELECTRON_BIN, EMOON_PAIR_LIB_DIR } = process.env
if (!EMOON_BIN || !ELECTRON_BIN) throw Error('Set EMOON_BIN and ELECTRON_BIN to executable paths')
const lib = EMOON_PAIR_LIB_DIR ? realpathSync(EMOON_PAIR_LIB_DIR) : undefined
const bins = ['--electron', realpathSync(ELECTRON_BIN), '--emoon', realpathSync(EMOON_BIN)]
if (lib) bins.push('--lib-dir', lib)
const scratch = mkdtempSync(join(tmpdir(), 'emoon-pair-smoke-'))
function run(key, control = false) {
  const out = join(scratch, key)
  const args = [
    join(root, 'cli.mjs'),
    'run',
    '--scenario',
    scenario,
    '--app',
    app,
    ...bins,
    '--repeat',
    '2',
    '--out',
    out,
    ...(control ? ['--control', 'electron'] : []),
  ]
  const p = spawnSync(process.execPath, args, { encoding: 'utf8', stdio: 'inherit', timeout: 300000 })
  assert.ok(control ? p.status === 0 : [0, 1].includes(p.status), 'Comparison failed or timed out')
  const report = JSON.parse(readFileSync(join(out, 'report.json')))
  assert.equal(report.counts.error, 0)
  assert.equal(report.instability.length, 0)
  assert.equal(report.runs.length, 2)
  const { steps } = report.runs[0]
  assert.deepEqual(steps[1].reference.input.point, [460, 300])
  assert.deepEqual(steps[1].candidate.input.point, [460, 300])
  assert.ok(steps[1].rows.find((x) => x.key === 'anchor').refMove[1] < 0)
  assert.equal(steps[3].reference.wheels, 3)
  assert.equal(steps[3].candidate.wheels, 3)
  assert.deepEqual(steps[4].candidate.size, [640, 520])
  if (control) {
    for (const st of steps) {
      assert.equal(st.maxLayout, 0)
      assert.equal(st.maxMotion, 0)
      assert.equal(st.metrics.changed, 0)
    }
  }
  return steps
}
try {
  run('control', true)
  const steps = run('pair')
  // Run a separate copy with diagnostics disabled. Verify all five captures
  // are also reachable without instrumentation, including the clamped wheel.
  await withDisplay(s, lib, async (d) => {
    const child = spawn(realpathSync(EMOON_BIN), ['--app-dir', app], {
      env: d.env,
      cwd: d.home,
      detached: true,
      stdio: 'ignore',
    })
    try {
      const id = await until('plain viewport', 15000, () => d.find(child.pid, s.steps[0].size))
      d.focus(id)
      d.move(id, [1, 1])
      for (const [n, st] of s.steps.entries()) {
        if (st.action?.type === 'wheel') {
          d.move(id, st.action.at)
          d.x('click', st.action.direction === 'down' ? 5 : 4)
        } else if (st.action?.type === 'resize') d.x('windowsize', id, ...st.size)
        let consecutive = 0
        await until(
          'untraced pixels at ' + st.id,
          10000,
          () => {
            if (d.geometry(id).some((x, i) => x !== st.size[i])) return false
            const same = digest(d.frame(id, st).data) === steps[n].candidate.hash
            consecutive = same ? consecutive + 1 : 0
            return consecutive >= s.settle.samples
          },
          s.settle.intervalMs,
        )
      }
    } finally {
      await stopGroup(child)
    }
  })
  // Prove the offline path needs no configured displays or runtime binaries.
  execFileSync(
    process.execPath,
    [join(root, 'cli.mjs'), 'score', '--input', join(scratch, 'control'), '--out', join(scratch, 'offline')],
    { env: { PATH: '/usr/bin:/bin' }, timeout: 30000 },
  )
  console.log('Verified controls, paired inputs, uninstrumented pixels and offline scoring.')
} finally {
  rmSync(scratch, { recursive: true, force: true })
}

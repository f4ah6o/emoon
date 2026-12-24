import { test } from 'node:test'
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, symlinkSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join } from 'node:path'
import { REQUIRED_CHECKS_BY_REPO, sha256Buffer } from './integration_evidence.mjs'

const emoon = 'f4ah6o/emoon'
const node = 'f4ah6o/node.mbt'
const gpui = 'gpui-mbt/gpui.mbt'
const cute = 'f4ah6o/nodecute'
const temporary = 'f'.repeat(40)

function fixture(t, { diagnostic = false, replacements = [] } = {}) {
  const plan = Buffer.from(JSON.stringify({ moonbit_replacements: replacements }))
  const dir = mkdtempSync(join(realpathSync(tmpdir()), 'replay-'))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  const write = (file, data) => {
    mkdirSync(dirname(join(dir, file)), { recursive: true })
    writeFileSync(join(dir, file), data)
  }
  const read = file => JSON.parse(readFileSync(join(dir, file)))
  const manifest = config => `config-${config.toLowerCase()}.manifest.json`
  for (const config of ['A', 'B']) {
    const pins = readFileJSON(config)
    const roots = {
      [emoon]: `${config}-deliv`, [gpui]: `gpui-${pins.producerRunIds[gpui]}`,
      [cute]: `nodecute-${pins.producerRunIds[cute]}-artifact`, [node]: `node-mbt-${pins.producerRunIds[node]}`,
    }
    for (const [repo, profile] of Object.entries(pins.expectedProfiles)) {
      const artifacts = []
      for (const [name, spec] of Object.entries(pins.expectedArtifacts[repo] ?? {})) {
        const filename = repo === node ? 'node-mbt-binary/node-mbt' : name
        const data = name === 'build-plan.json' ? plan : Buffer.from(name === 'dist/dsh' ? config : name.replace(/^dist\//, ''))
        write(`${roots[repo]}/${filename}`, data)
        spec.sha256 = sha256Buffer(data)
        spec.bytes = data.length
        artifacts.push({ name, ...spec })
      }
      const evidence = Buffer.from(JSON.stringify({
        schemaVersion: 1, repository: repo, profile, sourceSha: temporary, prHeadSha: pins.expectedRevisions[repo],
        os: 'linux', arch: 'x64', dirty: false, measured: true, toolchain: { moon: 'test' }, artifacts,
        dependencies: repo === emoon ? {
          gpui: pins.expectedRevisions[gpui], nodecute: pins.expectedRevisions[cute], nodeMbt: pins.expectedRevisions[node],
        } : {},
        metrics: {
          ...(repo === cute || repo === emoon ? { buildPlanSha256: sha256Buffer(plan) } : {}),
          ...(diagnostic && repo === node ? { classification: 'diagnostic-only' } : {}),
        },
        checks: REQUIRED_CHECKS_BY_REPO[repo].map(id => ({ id, status: 'PASS', detail: 'ok', evidence: 'check.log' })),
      }))
      pins.expectedEvidenceSha256[repo] = sha256Buffer(evidence)
      const reportDir = repo === emoon ? `${config}-report` : roots[repo]
      write(`${reportDir}/integration-evidence.json`, evidence)
      write(`${reportDir}/check.log`, `proof:${repo}:${config}\n`)
    }
    if (config === 'B') {
      const helper = pins.expectedArtifacts[node]['dist/node-mbt']
      pins.expectedHelperSha256 = helper.sha256
      pins.expectedHelperBytes = helper.bytes
    }
    pins.expectedBuildPlanSha256 = pins.expectedArtifacts[cute]['build-plan.json'].sha256
    write(manifest(config), JSON.stringify(pins))
  }
  function readFileJSON(config) {
    return JSON.parse(readFileSync(join(import.meta.dirname, '../adoption/h10', manifest(config))))
  }
  function run(config = 'both') {
    return spawnSync(process.execPath, [join(import.meta.dirname, 'replay_adoption.mjs'), '--config', config,
      '--manifest-dir', dir, '--delivery-root', dir, '--producer-root', dir, '--out', join(dir, 'out')], { encoding: 'utf8' })
  }
  return { dir, write, read, run, result: key => read(`out/config-${key}-result.json`) }
}

test('both configs use PR heads; saved results are never overwritten', t => {
  const { run, result } = fixture(t)
  const first = run()
  assert.equal(first.status, 0, JSON.stringify([result('a'), result('b')]))
  for (const key of ['a', 'b']) {
    assert.equal(result(key).classification, 'adoption-approved')
    assert.equal(result(key).revisions[emoon].sourceIsTemporaryMergeCommit, true)
  }
  assert.match(run('B').stderr, /EEXIST/)
})

test('diagnostic-only helper rejects B without affecting A', t => {
  const { run, result } = fixture(t, { diagnostic: true })
  assert.equal(run().status, 1)
  assert.ok(result('a').ok)
  assert.match(result('b').errors.join(), /diagnostic-only/)
})

test('the verified plan, not a manifest override, requires module diff evidence', t => {
  const f = fixture(t, { replacements: ['fs'] })
  const pins = f.read('config-a.manifest.json')
  pins.buildPlan = { moonbit_replacements: [] }
  f.write('config-a.manifest.json', JSON.stringify(pins))
  assert.equal(f.run('A').status, 1)
  assert.ok(f.result('a').missingChecks.includes('nodecute.modules.diff'))
})

test('an incorrect producer helper cannot be rescued by a diagnostic copy', t => {
  const f = fixture(t)
  const root = `node-mbt-${f.read('config-b.manifest.json').producerRunIds[node]}`
  f.write(`${root}/node-mbt-binary/node-mbt`, 'other')
  f.write(`${root}/logs/node-mbt`, 'node-mbt')
  assert.equal(f.run('B').status, 1)
  assert.match(f.result('b').errors.join(), /node-mbt/)
})

for (const [reason, change, error] of [
  ['wrong producer profile', f => {
    const pins = f.read('config-a.manifest.json')
    pins.expectedProfiles[cute] = 'other-profile'
    f.write('config-a.manifest.json', JSON.stringify(pins))
  }, /no evidence.*other-profile/],
  ['modified producer digest', f => {
    const pins = f.read('config-a.manifest.json')
    pins.expectedEvidenceSha256[gpui] = '0'.repeat(64)
    f.write('config-a.manifest.json', JSON.stringify(pins))
  }, /digest mismatch/],
  ['missing PR head', f => {
    const pins = f.read('config-a.manifest.json')
    const doc = f.read('A-report/integration-evidence.json')
    delete doc.prHeadSha
    pins.expectedRevisions[emoon] = temporary
    pins.expectedEvidenceSha256[emoon] = sha256Buffer(Buffer.from(JSON.stringify(doc)))
    f.write('config-a.manifest.json', JSON.stringify(pins))
    f.write('A-report/integration-evidence.json', JSON.stringify(doc))
  }, /PR head/],
  ['missing export list pin', f => {
    const pins = f.read('config-a.manifest.json')
    delete pins.expectedArtifacts[cute]['lib/nodecute-napi.dynamic-list']
    f.write('config-a.manifest.json', JSON.stringify(pins))
  }, /SDK pins/],
  ['missing plan pin', f => {
    const pins = f.read('config-a.manifest.json')
    delete pins.expectedArtifacts[emoon]['build-plan.json']
    f.write('config-a.manifest.json', JSON.stringify(pins))
  }, /SDK pins/],
  ['tampered binary', f => f.write('A-deliv/dist/dsh', 'X'), /Mismatch/],
  ['ambiguous evidence', f => f.write('A-report/copy.json', JSON.stringify(f.read('A-report/integration-evidence.json'))), /ambiguous/],
  ['modified report', f => f.write('A-report/integration-evidence.json', JSON.stringify(f.read('A-report/integration-evidence.json')) + ' '), /digest/],
  ['wrong configuration', f => f.write('config-a.manifest.json', JSON.stringify(f.read('config-b.manifest.json'))), /config-a/],
  ['merge pin', f => {
    const pins = f.read('config-a.manifest.json')
    pins.expectedRevisions[emoon] = temporary
    f.write('config-a.manifest.json', JSON.stringify(pins))
  }, /no evidence/],
  ['missing SDK with alternate file binding', f => {
    const pins = f.read('config-a.manifest.json')
    const name = 'sdk-manifest.json'
    pins.artifactFiles = { [emoon]: { [name]: join(f.dir, 'B-deliv', name) } }
    f.write('config-a.manifest.json', JSON.stringify(pins))
    f.write('A-deliv/backup.json', name)
    rmSync(join(f.dir, 'A-deliv', name))
  }, /Missing/],
  ['symlink', f => symlinkSync('../B-deliv', join(f.dir, 'A-deliv/link')), /Symlink/],
  ['missing check proof file', f => rmSync(join(f.dir, 'A-report/check.log')), /check\.log.*not found/],
  ['empty check proof file', f => writeFileSync(join(f.dir, 'A-report/check.log'), ''), /empty \(0 bytes\)/],
]) {
  test(`${reason} rejects A but still evaluates B`, t => {
    const f = fixture(t)
    change(f)
    assert.equal(f.run().status, 1)
    assert.equal(f.result('a').classification, 'adoption-rejected')
    assert.match(f.result('a').errors.join(), error)
    assert.ok(f.result('b').ok)
  })
}

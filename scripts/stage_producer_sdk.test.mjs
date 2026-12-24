import { test } from 'node:test'
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import { stageProducerSdk } from './stage_producer_sdk.mjs'

const HEAD = '6e0704f0710cfe009b0e185b5009c8a0c69f0337'
const MERGE = '407a64a626c4f014892505b9ccc3a846632b546a'
const PROFILE = 'cute-emoon-dsh'

function sha(content) {
  return { sha256: createHash('sha256').update(content).digest('hex'), bytes: Buffer.byteLength(content) }
}

function write(path, content) {
  mkdirSync(join(path, '..'), { recursive: true })
  writeFileSync(path, content)
  return sha(content)
}

function fixture() {
  const dir = mkdtempSync(join(tmpdir(), 'emoon-producer-sdk-'))
  const artifactDir = join(dir, 'artifact')
  const sdkRoot = join(artifactDir, 'moonbit-runtime-verify-cute-emoon-dsh', 'sdk')
  const stageDir = join(dir, 'stage', 'libnode')
  const planContent = JSON.stringify({
    lockfile_version: 1,
    profile: PROFILE,
    build_mode: 'libnode-static',
    included_capabilities: ['zstd'],
    excluded_capabilities: [],
    configure_flags: ['--without-npm'],
  }, null, 2)
  const plan = write(join(sdkRoot, 'build-plan.json'), planContent)
  const libnode = write(join(sdkRoot, 'lib/libnode.a'), 'libnode-archive-bytes')
  write(join(sdkRoot, 'lib/libuv.a'), 'libuv-archive-bytes')
  write(join(sdkRoot, 'include/node.h'), '// node.h\n')
  const versionHeader = write(join(sdkRoot, 'include/node_version.h'), '#define NODE_VERSION "26.15.0"\n')
  const exportList = write(join(sdkRoot, 'lib/nodecute-napi.dynamic-list'), 'napi_module_register\n')
  const manifest = {
    schemaVersion: 1,
    profile: PROFILE,
    build_mode: 'libnode-static',
    target: 'linux-amd64',
    os: 'linux',
    arch: 'x64',
    build_plan_path: 'build-plan.json',
    build_plan_sha256: plan.sha256,
    build_plan_bytes: plan.bytes,
    export_list_path: 'lib/nodecute-napi.dynamic-list',
    export_list_sha256: exportList.sha256,
    export_list_bytes: exportList.bytes,
    headers: ['include/node.h', 'include/node_version.h'],
    link_order: ['lib/libuv.a', 'lib/libnode.a'],
  }
  const sdkManifest = write(join(sdkRoot, 'sdk-manifest.json'), JSON.stringify(manifest, null, 2) + '\n')
  const evidence = write(
    join(artifactDir, 'moonbit-runtime-verify-cute-emoon-dsh', 'integration-evidence-cute-emoon-dsh.json'),
    JSON.stringify({
      schemaVersion: 1,
      repository: 'f4ah6o/nodecute',
      sourceSha: MERGE,
      prHeadSha: HEAD,
      profile: PROFILE,
      metrics: { buildPlanSha256: plan.sha256 },
    }, null, 2) + '\n',
  )
  return { dir, artifactDir, sdkRoot, stageDir, plan, libnode, sdkManifest, versionHeader, evidence, manifest }
}

test('stageProducerSdk stages the exact producer SDK tree and accepts nodecute layout without nodecute-manifest.json', () => {
  const f = fixture()
  try {
    const reportPath = join(f.dir, 'report.json')
    const res = stageProducerSdk({
      artifactDir: f.artifactDir,
      stageDir: f.stageDir,
      expectedProfile: PROFILE,
      expectedRevision: HEAD,
      expectedEvidenceSha256: f.evidence.sha256,
      outPath: reportPath,
    })
    assert.equal(res.ok, true, res.errors?.join('; '))
    assert.equal(res.planSha256, f.plan.sha256)
    assert.equal(res.libnode.sha256, f.libnode.sha256)
    assert.equal(res.libnode.bytes, f.libnode.bytes)
    assert.equal(res.sdkManifest.sha256, f.sdkManifest.sha256)
    assert.equal(res.profile, PROFILE)
    assert.equal(res.archiveCount, 2)
    assert.equal(res.includeVersion, 'include/node_version.h')
    assert.ok(res.files.some(x => x.name === 'lib/libnode.a'))
    assert.ok(res.files.some(x => x.name === 'lib/libuv.a'))
    assert.ok(res.evidence && res.evidence.path.endsWith('integration-evidence-cute-emoon-dsh.json'))
    assert.ok(res.planPath.startsWith(resolve(f.stageDir)))
    assert.equal(res.files.some(x => x.name === 'nodecute-manifest.json'), false)

    // staged bytes are identical to the producer artifact
    assert.equal(readFileSync(join(f.stageDir, 'lib/libnode.a'), 'utf8'), 'libnode-archive-bytes')
    assert.equal(readFileSync(join(f.stageDir, 'build-plan.json'), 'utf8'), readFileSync(join(f.sdkRoot, 'build-plan.json'), 'utf8'))

    const cli = resolve('scripts/stage_producer_sdk.mjs')
    const cliRes = spawnSync(process.execPath, [
      cli, '--artifact-dir', f.artifactDir, '--stage-dir', join(f.dir, 'stage-cli'),
      '--expected-profile', PROFILE, '--expected-revision', HEAD,
      '--expected-evidence-sha256', f.evidence.sha256,
    ], { encoding: 'utf8' })
    assert.equal(cliRes.status, 0, cliRes.stderr)
    assert.equal(JSON.parse(cliRes.stdout).planSha256, f.plan.sha256)
  } finally {
    rmSync(f.dir, { recursive: true, force: true })
  }
})

test('stageProducerSdk rejects missing link_order archive, missing version header, plan mismatch, and symlinks', () => {
  let f = fixture()
  try {
    rmSync(join(f.sdkRoot, 'lib/libuv.a'))
    const res = stageProducerSdk({
      artifactDir: f.artifactDir, stageDir: f.stageDir,
      expectedProfile: PROFILE, expectedRevision: HEAD,
    })
    assert.equal(res.ok, false)
    assert.ok(res.errors.some(e => e.includes('missing archive listed in sdk-manifest link_order')), res.errors.join('; '))
  } finally {
    rmSync(f.dir, { recursive: true, force: true })
  }

  f = fixture()
  try {
    rmSync(join(f.sdkRoot, 'include/node_version.h'))
    const res = stageProducerSdk({
      artifactDir: f.artifactDir, stageDir: f.stageDir,
      expectedProfile: PROFILE, expectedRevision: HEAD,
    })
    assert.equal(res.ok, false)
    assert.ok(res.errors.some(e => e.includes('node_version.h')), res.errors.join('; '))
  } finally {
    rmSync(f.dir, { recursive: true, force: true })
  }

  f = fixture()
  try {
    const manifest = JSON.parse(readFileSync(join(f.sdkRoot, 'sdk-manifest.json'), 'utf8'))
    manifest.build_plan_sha256 = '0'.repeat(64)
    writeFileSync(join(f.sdkRoot, 'sdk-manifest.json'), JSON.stringify(manifest, null, 2) + '\n')
    const res = stageProducerSdk({
      artifactDir: f.artifactDir, stageDir: f.stageDir,
      expectedProfile: PROFILE, expectedRevision: HEAD,
    })
    assert.equal(res.ok, false)
    assert.ok(res.errors.some(e => e.includes('build_plan_sha256')), res.errors.join('; '))
  } finally {
    rmSync(f.dir, { recursive: true, force: true })
  }

  f = fixture()
  try {
    writeFileSync(join(f.sdkRoot, 'lib/linked.a'), 'target')
    symlinkSync(join(f.sdkRoot, 'lib/linked.a'), join(f.sdkRoot, 'lib/symlink.a'))
    const res = stageProducerSdk({
      artifactDir: f.artifactDir, stageDir: f.stageDir,
      expectedProfile: PROFILE, expectedRevision: HEAD,
    })
    assert.equal(res.ok, false)
    assert.ok(res.errors.some(e => e.includes('symlink')), res.errors.join('; '))
  } finally {
    rmSync(f.dir, { recursive: true, force: true })
  }
})

test('stageProducerSdk rejects evidence from a different revision/profile or plan and missing SDK roots', () => {
  let f = fixture()
  try {
    writeFileSync(
      join(f.artifactDir, 'moonbit-runtime-verify-cute-emoon-dsh', 'integration-evidence-cute-emoon-dsh.json'),
      JSON.stringify({
        schemaVersion: 1,
        repository: 'f4ah6o/nodecute',
        sourceSha: MERGE,
        prHeadSha: 'e'.repeat(40),
        profile: PROFILE,
        metrics: { buildPlanSha256: f.plan.sha256 },
      }),
    )
    const res = stageProducerSdk({
      artifactDir: f.artifactDir, stageDir: f.stageDir,
      expectedProfile: PROFILE, expectedRevision: HEAD,
    })
    assert.equal(res.ok, false)
    assert.ok(res.errors.some(e => e.includes('embedded evidence')), res.errors.join('; '))
  } finally {
    rmSync(f.dir, { recursive: true, force: true })
  }

  f = fixture()
  try {
    // A wrong profile must not be staged as cute-emoon-dsh.
    const res = stageProducerSdk({
      artifactDir: f.artifactDir, stageDir: f.stageDir,
      expectedProfile: 'cute-moonbit-libnode', expectedRevision: HEAD,
    })
    assert.equal(res.ok, false)
    assert.ok(res.errors.some(e => e.includes('profile')), res.errors.join('; '))
  } finally {
    rmSync(f.dir, { recursive: true, force: true })
  }

  f = fixture()
  try {
    const res = stageProducerSdk({
      artifactDir: f.artifactDir, stageDir: f.stageDir,
      expectedProfile: PROFILE, expectedRevision: HEAD,
      expectedEvidenceSha256: '0'.repeat(64),
    })
    assert.equal(res.ok, false)
    assert.ok(res.errors.some(e => e.includes('embedded evidence sha256 mismatch')), res.errors.join('; '))
  } finally {
    rmSync(f.dir, { recursive: true, force: true })
  }

  f = fixture()
  try {
    rmSync(join(f.sdkRoot, 'sdk-manifest.json'))
    const res = stageProducerSdk({
      artifactDir: f.artifactDir, stageDir: f.stageDir,
      expectedProfile: PROFILE, expectedRevision: HEAD,
    })
    assert.equal(res.ok, false)
    assert.ok(res.errors.some(e => e.includes('expected exactly one nodecute SDK root')), res.errors.join('; '))
  } finally {
    rmSync(f.dir, { recursive: true, force: true })
  }
})

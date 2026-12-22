import { test } from 'node:test'
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { mkdirSync, mkdtempSync, rmSync, symlinkSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import { resolveArtifactBindings } from './adoption_artifact_bindings.mjs'

function writeFile(path, content) {
  mkdirSync(join(path, '..'), { recursive: true })
  writeFileSync(path, content)
  return { sha256: createHash('sha256').update(content).digest('hex'), bytes: Buffer.byteLength(content) }
}

function fixture() {
  const dir = mkdtempSync(join(tmpdir(), 'emoon-bind-'))
  const emoonDir = join(dir, 'deliverable-A')
  const nodecuteDir = join(dir, 'producer-nodecute')
  const nodeMbtDir = join(dir, 'producer-node-mbt')
  const gpuiDir = join(dir, 'producer-gpui')

  const dsh = writeFile(join(emoonDir, 'dist/dsh'), 'packed-dsh-bytes')
  const lib = writeFile(join(emoonDir, 'lib/libnode.a'), 'libnode-archive-bytes')
  const sdk = writeFile(join(emoonDir, 'sdk-manifest.json'), '{"schemaVersion":1}\n')
  writeFile(join(emoonDir, 'node-mbt'), 'helper-bytes')
  // Producer uploads the same SDK manifest under a suffixed report filename.
  writeFile(join(nodecuteDir, 'lib/libnode.a'), 'libnode-archive-bytes')
  writeFile(join(nodecuteDir, 'sdk-manifest-cute-emoon-dsh.json'), '{"schemaVersion":1}\n')
  writeFile(join(nodecuteDir, 'verify-report-cute-emoon-dsh.json'), '{"pass":1}\n')
  writeFile(join(nodeMbtDir, 'node-mbt-binary/node-mbt'), 'helper-bytes')
  writeFile(join(nodeMbtDir, 'node-mbt-dsh-host-reports/report.json'), '{"ok":true}\n')
  writeFile(join(gpuiDir, 'x11-xvfb-smoke-evidence/x11-smoke.log'), 'smoke-log')
  writeFile(join(gpuiDir, 'x11-xvfb-smoke-evidence/verifier-result.txt'), 'verifier-ok')

  const helper = { sha256: createHash('sha256').update('helper-bytes').digest('hex'), bytes: Buffer.byteLength('helper-bytes') }
  const manifest = {
    os: 'linux',
    arch: 'x64',
    config: 'B',
    expectedArtifacts: {
      'f4ah6o/emoon': {
        'dist/dsh': dsh,
        'lib/libnode.a': lib,
        'sdk-manifest.json': sdk,
        'node-mbt': helper,
      },
      'f4ah6o/nodecute': {
        'lib/libnode.a': lib,
        'sdk-manifest.json': sdk,
      },
      'f4ah6o/node.mbt': { 'node-mbt': helper },
      'gpui-mbt/gpui.mbt': {
        'x11-smoke.log': { sha256: createHash('sha256').update('smoke-log').digest('hex'), bytes: 9 },
      },
    },
  }
  const roots = {
    'f4ah6o/emoon': emoonDir,
    'f4ah6o/nodecute': nodecuteDir,
    'f4ah6o/node.mbt': nodeMbtDir,
    'gpui-mbt/gpui.mbt': gpuiDir,
  }
  return { dir, emoonDir, nodecuteDir, nodeMbtDir, gpuiDir, manifest, roots }
}

test('adoption artifact bindings bind exact-path and renamed-same-bytes producer files', () => {
  const f = fixture()
  try {
    const res = resolveArtifactBindings({ manifest: f.manifest, roots: f.roots })
    assert.equal(res.ok, true, JSON.stringify({ missing: res.missing, mismatched: res.mismatched, errors: res.errors }))
    assert.equal(res.bindings['f4ah6o/emoon']['dist/dsh'], join(f.emoonDir, 'dist/dsh'))
    assert.equal(res.bindings['f4ah6o/emoon']['lib/libnode.a'], join(f.emoonDir, 'lib/libnode.a'))
    assert.equal(res.bindings['f4ah6o/nodecute']['lib/libnode.a'], join(f.nodecuteDir, 'lib/libnode.a'))
    // same bytes uploaded under a profile-suffixed name is still the same entity
    assert.equal(
      res.bindings['f4ah6o/nodecute']['sdk-manifest.json'],
      join(f.nodecuteDir, 'sdk-manifest-cute-emoon-dsh.json'),
    )
    assert.equal(res.bindings['f4ah6o/node.mbt']['node-mbt'], join(f.nodeMbtDir, 'node-mbt-binary/node-mbt'))
    assert.equal(
      res.bindings['gpui-mbt/gpui.mbt']['x11-smoke.log'],
      join(f.gpuiDir, 'x11-xvfb-smoke-evidence/x11-smoke.log'),
    )
  } finally {
    rmSync(f.dir, { recursive: true, force: true })
  }
})

test('a byte-identical backup cannot mask a rebuilt canonical file', () => {
  const f = fixture()
  try {
    writeFileSync(join(f.emoonDir, 'lib/libnode.a'), 'rebuilt-libnode-archive-bytes')
    writeFileSync(join(f.emoonDir, 'backup.a'), 'libnode-archive-bytes')
    const res = resolveArtifactBindings({ manifest: f.manifest, roots: f.roots })
    assert.equal(res.ok, false)
    assert.ok(
      res.mismatched.some(m => m.repo === 'f4ah6o/emoon' && m.name === 'lib/libnode.a'),
      JSON.stringify(res.mismatched),
    )
    assert.ok(!res.bindings['f4ah6o/emoon']?.['lib/libnode.a'])
  } finally {
    rmSync(f.dir, { recursive: true, force: true })
  }
})

test('adoption artifact bindings report missing files and never bind symlinks', () => {
  const f = fixture()
  try {
    rmSync(join(f.nodecuteDir, 'lib/libnode.a'))
    const res = resolveArtifactBindings({ manifest: f.manifest, roots: f.roots })
    assert.equal(res.ok, false)
    assert.ok(res.missing.some(m => m.repo === 'f4ah6o/nodecute' && m.name === 'lib/libnode.a'))

    const symlinkDir = join(f.dir, 'symlink-only')
    mkdirSync(join(symlinkDir, 'dist'), { recursive: true })
    symlinkSync(join(f.emoonDir, 'dist/dsh'), join(symlinkDir, 'dist/dsh'))
    const symRes = resolveArtifactBindings({
      manifest: {
        expectedArtifacts: {
          'f4ah6o/emoon': { 'dist/dsh': f.manifest.expectedArtifacts['f4ah6o/emoon']['dist/dsh'] },
        },
      },
      roots: { 'f4ah6o/emoon': symlinkDir },
    })
    assert.equal(symRes.ok, false)
    assert.ok(symRes.missing.some(m => m.name === 'dist/dsh'))
  } finally {
    rmSync(f.dir, { recursive: true, force: true })
  }
})

test('adoption artifact bindings CLI exits 0 with --lines on match and 1 on missing', () => {
  const f = fixture()
  try {
    const manifestPath = join(f.dir, 'manifest.json')
    writeFileSync(manifestPath, JSON.stringify(f.manifest))
    const cli = resolve('scripts/adoption_artifact_bindings.mjs')
    const rootArgs = Object.entries(f.roots).flatMap(([repo, dir]) => ['--root', `${repo}=${dir}`])

    const ok = spawnSync(process.execPath, [cli, '--manifest', manifestPath, ...rootArgs, '--lines'], {
      encoding: 'utf8',
    })
    assert.equal(ok.status, 0, ok.stderr)
    const lines = ok.stdout.trim().split('\n')
    assert.ok(lines.includes(`f4ah6o/emoon:dist/dsh=${join(f.emoonDir, 'dist/dsh')}`))

    rmSync(join(f.emoonDir, 'dist/dsh'))
    const fail = spawnSync(process.execPath, [cli, '--manifest', manifestPath, ...rootArgs, '--lines'], {
      encoding: 'utf8',
    })
    assert.equal(fail.status, 1)
    assert.ok(fail.stdout.includes('f4ah6o/nodecute:lib/libnode.a='), fail.stdout)
  } finally {
    rmSync(f.dir, { recursive: true, force: true })
  }
})

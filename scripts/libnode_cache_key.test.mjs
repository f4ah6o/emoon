import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { mkdtempSync, mkdirSync, rmSync, symlinkSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import test from 'node:test'
import { computeLibnodeCacheKey, verifyCachedSdk } from './libnode_cache_key.mjs'

function makeFixture() {
  const dir = mkdtempSync(join(tmpdir(), 'emoon-cache-key-'))
  mkdirSync(join(dir, 'patches/v26.15.0'), { recursive: true })
  writeFileSync(join(dir, 'patches/v26.15.0/0001-without-wasi.patch'), 'patch-1\n')
  const basePlan = {
    lockfile_version: 1,
    profile: 'cute-emoon-dsh',
    target: 'linux-amd64',
    build_mode: 'libnode-static',
    upstream_tag: 'v26.15.0',
    upstream_commit: 'd818f1a89471e73fe9d139b743784b7a9d24224c',
    configure_flags: ['--enable-static', '--with-intl=small-icu', '--without-wasi'],
    patches: ['patches/v26.15.0/0001-without-wasi.patch'],
    js2c_excludes: [],
    moonbit_replacements: [],
    included_capabilities: ['core', 'zstd'],
    excluded_capabilities: ['wasi'],
    implicitly_excluded_capabilities: [],
    export_policy: 'napi-only',
    gc_sections: true,
    lto: 'none',
    compile_flags: ['-ffunction-sections', '-fdata-sections'],
    link_flags: ['-Wl,--gc-sections', '-Wl,--dynamic-list=nodecute-napi.dynamic-list'],
    strip_binary: true,
  }
  const planPath = join(dir, 'plan.json')
  writeFileSync(planPath, JSON.stringify(basePlan, null, 2))
  const fixedToolchain = {
    cc: 'gcc 13.3',
    cxx: 'g++ 13.3',
    ld: 'ld 2.42',
    ar: 'ar 2.42',
    python3: 'Python 3.12',
    moon: 'moon 0.1',
  }
  const cleanGit = { sha: '1'.repeat(40), dirty: false, diffDigest: '' }
  return { dir, basePlan, planPath, fixedToolchain, cleanGit }
}

test('computeLibnodeCacheKey hits on identical inputs and misses on every single mutated input', () => {
  const { dir, basePlan, planPath, fixedToolchain, cleanGit } = makeFixture()
  try {
    const a = computeLibnodeCacheKey({ planPath, patchesDir: dir, toolchain: fixedToolchain, gitStateOverride: cleanGit })
    const b = computeLibnodeCacheKey({ planPath, patchesDir: dir, toolchain: fixedToolchain, gitStateOverride: cleanGit })
    assert.equal(a.cacheKey, b.cacheKey)
    assert.equal(a.dirty, false)
    assert.match(a.cacheKey, /-clean-/)

    // Single-input mutations MUST produce distinct keys:
    const diffSha = computeLibnodeCacheKey({ planPath, patchesDir: dir, toolchain: fixedToolchain, gitStateOverride: { sha: '2'.repeat(40), dirty: false, diffDigest: '' } })
    assert.notEqual(diffSha.cacheKey, a.cacheKey)

    const dirtyKey = computeLibnodeCacheKey({ planPath, patchesDir: dir, toolchain: fixedToolchain, gitStateOverride: { sha: '1'.repeat(40), dirty: true, diffDigest: 'a'.repeat(64) } })
    assert.notEqual(dirtyKey.cacheKey, a.cacheKey)
    assert.match(dirtyKey.cacheKey, /-dirty-aaaaaaaaaaaa-/)

    const diffTc = computeLibnodeCacheKey({ planPath, patchesDir: dir, toolchain: { ...fixedToolchain, cc: 'gcc 14.1' }, gitStateOverride: cleanGit })
    assert.notEqual(diffTc.cacheKey, a.cacheKey)

    const diffOs = computeLibnodeCacheKey({ planPath, patchesDir: dir, toolchain: fixedToolchain, targetOs: 'darwin', gitStateOverride: cleanGit })
    assert.notEqual(diffOs.cacheKey, a.cacheKey)

    const diffLto = computeLibnodeCacheKey({ planPath, patchesDir: dir, toolchain: fixedToolchain, enableLto: true, gitStateOverride: cleanGit })
    assert.notEqual(diffLto.cacheKey, a.cacheKey)

    const noZstdPlan = join(dir, 'plan-no-zstd.json')
    writeFileSync(noZstdPlan, JSON.stringify({ ...basePlan, included_capabilities: ['core'], excluded_capabilities: ['wasi', 'zstd'] }))
    const diffZstd = computeLibnodeCacheKey({ planPath: noZstdPlan, patchesDir: dir, toolchain: fixedToolchain, gitStateOverride: cleanGit })
    assert.notEqual(diffZstd.cacheKey, a.cacheKey)

    const exportFullPlan = join(dir, 'plan-full-exp.json')
    writeFileSync(exportFullPlan, JSON.stringify({ ...basePlan, export_policy: 'full' }))
    const diffExp = computeLibnodeCacheKey({ planPath: exportFullPlan, patchesDir: dir, toolchain: fixedToolchain, gitStateOverride: cleanGit })
    assert.notEqual(diffExp.cacheKey, a.cacheKey)

    // Mutate patch file bytes -> miss!
    writeFileSync(join(dir, 'patches/v26.15.0/0001-without-wasi.patch'), 'patch-2\n')
    const diffPatch = computeLibnodeCacheKey({ planPath, patchesDir: dir, toolchain: fixedToolchain, gitStateOverride: cleanGit })
    assert.notEqual(diffPatch.cacheKey, a.cacheKey)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('computeLibnodeCacheKey hashes sibling nodecuteDir replacement modules (e.g. diagnostics_channel)', () => {
  const { dir, basePlan, fixedToolchain, cleanGit } = makeFixture()
  try {
    mkdirSync(join(dir, 'modules/diagnostics_channel'), { recursive: true })
    writeFileSync(join(dir, 'modules/diagnostics_channel/diagnostics_channel.mbt'), 'pub fn v() -> Int { 1 }\n')
    const dcPlanPath = join(dir, 'plan-dc.json')
    writeFileSync(
      dcPlanPath,
      JSON.stringify({
        ...basePlan,
        profile: 'cute-moonbit-diagnostics',
        moonbit_replacements: [
          {
            module: 'diagnostics_channel',
            upstream_path: 'lib/diagnostics_channel.js',
            moonbit_package: 'modules/diagnostics_channel',
            artifact_path: 'dist/modules/diagnostics_channel.js',
          },
        ],
      }),
    )
    const k1 = computeLibnodeCacheKey({ planPath: dcPlanPath, nodecuteDir: dir, toolchain: fixedToolchain, gitStateOverride: cleanGit })
    writeFileSync(join(dir, 'modules/diagnostics_channel/diagnostics_channel.mbt'), 'pub fn v() -> Int { 2 }\n')
    const k2 = computeLibnodeCacheKey({ planPath: dcPlanPath, nodecuteDir: dir, toolchain: fixedToolchain, gitStateOverride: cleanGit })
    assert.notEqual(k1.cacheKey, k2.cacheKey)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('verifyCachedSdk accepts valid archives and rejects key mismatch, corrupted archive, traversal, symlink, duplicate, and legacy name', () => {
  const sdk = mkdtempSync(join(tmpdir(), 'emoon-sdk-cache-'))
  const outside = mkdtempSync(join(tmpdir(), 'emoon-sdk-out-'))
  try {
    mkdirSync(join(sdk, 'lib'), { recursive: true })
    const data = Buffer.from('!<arch>\nvalid-content\n')
    writeFileSync(join(sdk, 'lib/libnode.a'), data)
    writeFileSync(join(outside, 'evil.a'), data)
    const sha = createHash('sha256').update(data).digest('hex')
    writeFileSync(join(sdk, 'cache-key.json'), JSON.stringify({ cacheKey: 'key-1' }))
    writeFileSync(
      join(sdk, 'sdk-manifest.json'),
      JSON.stringify({ archives: [{ relative_path: 'lib/libnode.a', sha256: sha, bytes: data.length }] }),
    )
    assert.equal(verifyCachedSdk(sdk, 'key-1').ok, true)
    assert.equal(verifyCachedSdk(sdk, 'key-2').ok, false)

    // Legacy entry.name-only sdk-manifest.json rejected
    writeFileSync(
      join(sdk, 'sdk-manifest.json'),
      JSON.stringify({ archives: [{ name: 'lib/libnode.a', sha256: sha, bytes: data.length }] }),
    )
    assert.ok(verifyCachedSdk(sdk, 'key-1').errors.some((e) => e.includes('missing relative_path')))

    // Traversal rejected
    writeFileSync(
      join(sdk, 'sdk-manifest.json'),
      JSON.stringify({ archives: [{ relative_path: '../evil.a', sha256: sha, bytes: data.length }] }),
    )
    assert.ok(verifyCachedSdk(sdk, 'key-1').errors.some((e) => e.includes('invalid relative archive path')))

    // Absolute path rejected
    writeFileSync(
      join(sdk, 'sdk-manifest.json'),
      JSON.stringify({ archives: [{ relative_path: join(outside, 'evil.a'), sha256: sha, bytes: data.length }] }),
    )
    assert.ok(verifyCachedSdk(sdk, 'key-1').errors.some((e) => e.includes('invalid relative archive path')))

    // Symlink rejected
    symlinkSync(join(outside, 'evil.a'), join(sdk, 'lib/sym.a'))
    writeFileSync(
      join(sdk, 'sdk-manifest.json'),
      JSON.stringify({ archives: [{ relative_path: 'lib/sym.a', sha256: sha, bytes: data.length }] }),
    )
    assert.ok(verifyCachedSdk(sdk, 'key-1').errors.some((e) => e.includes('symlink')))

    // Duplicate entry rejected
    writeFileSync(
      join(sdk, 'sdk-manifest.json'),
      JSON.stringify({
        archives: [
          { relative_path: 'lib/libnode.a', sha256: sha, bytes: data.length },
          { relative_path: 'lib/libnode.a', sha256: sha, bytes: data.length },
        ],
      }),
    )
    assert.ok(verifyCachedSdk(sdk, 'key-1').errors.some((e) => e.includes('duplicate')))

    // Corrupted archive rejected
    writeFileSync(
      join(sdk, 'sdk-manifest.json'),
      JSON.stringify({ archives: [{ relative_path: 'lib/libnode.a', sha256: sha, bytes: data.length }] }),
    )
    writeFileSync(join(sdk, 'lib/libnode.a'), Buffer.from('!<arch>\ntampered!!!!\n'))
    const bad = verifyCachedSdk(sdk, 'key-1')
    assert.equal(bad.ok, false)
    assert.ok(bad.errors.some((e) => e.includes('corrupted')))
  } finally {
    rmSync(sdk, { recursive: true, force: true })
    rmSync(outside, { recursive: true, force: true })
  }
})

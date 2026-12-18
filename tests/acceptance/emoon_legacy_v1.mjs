// macOS native acceptance test for the read-only Packed Format v1 reader,
// native zstd extraction, and `emoon/packed-v1/<key>` cache.
// Usage: node tests/acceptance/emoon_legacy_v1.mjs [path/to/emoon_unpack_probe.exe]
//
// Fixtures are built independently with Node's builtin zlib zstd (bundled
// libzstd 1.6.x) and node:crypto SHA-256 from the v1 byte contract in
// native/packed/FORMAT.md; the production reader uses the separate libzstd
// 1.5.7 archive. All temporary files live under one mkdtemp root and are
// removed at the end.
import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import {
  chmodSync, existsSync, linkSync, lstatSync, mkdirSync, mkdtempSync, readFileSync,
  readdirSync, realpathSync, rmSync, statSync, symlinkSync, unlinkSync,
  writeFileSync,
} from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { buildV1Container, minimalElfRuntime, zstdFrame } from '../fixtures/packed-v1/tools/generate_golden.mjs'

const here = dirname(fileURLToPath(import.meta.url))
const repo = resolve(here, '../..')
const defaultProbe = join(repo, '_build/native/release/build/cmd/emoon_unpack_probe/emoon_unpack_probe.exe')
const probe = resolve(process.argv[2] ?? defaultProbe)
assert.ok(existsSync(probe), `emoon-unpack-probe binary not found: ${probe}`)

const sha256 = data => createHash('sha256').update(data).digest()
const sha256hex = data => sha256(data).toString('hex')

let passed = 0
const skipped = []
function ok(label) {
  passed += 1
  console.log(`ok ${passed} - ${label}`)
}
function skip(label, reason) {
  skipped.push(`${label} (${reason})`)
  console.log(`skip - ${label}: ${reason}`)
}
function runProbe(args, env) {
  const result = spawnSync(probe, args, {
    encoding: 'utf8', timeout: 120000, maxBuffer: 16 * 1024 * 1024,
    env: env ?? { ...process.env },
  })
  assert.ifError(result.error)
  return result
}
function expectProbeInvalid(args, label, pattern) {
  const result = runProbe(args)
  assert.equal(result.status, 1, `${label}: expected invalid exit 1, got ${result.status} stdout=${result.stdout} stderr=${result.stderr}`)
  if (pattern) assert.match(result.stderr, pattern, `${label}: unexpected diagnostic ${result.stderr}`)
  return result
}
function expectExtractInvalid(args, label, pattern) {
  const result = runProbe(args)
  assert.equal(result.status, 1, `${label}: expected invalid/cache exit 1, got ${result.status} stdout=${result.stdout} stderr=${result.stderr}`)
  if (pattern) assert.match(result.stderr, pattern, `${label}: unexpected diagnostic ${result.stderr}`)
  return result
}

const realTmp = realpathSync(tmpdir())
const root = mkdtempSync(join(realTmp, 'emoon-legacy-v1-'))

// ---------------------------------------------------------------------------
// Independent v1 container mutation helpers (no production code involved).
// ---------------------------------------------------------------------------
function writeU32LE(buf, offset, value) {
  buf.writeUInt32LE(value >>> 0, offset)
}
function writeU64LE(buf, offset, value) {
  buf.writeBigUInt64LE(BigInt(value), offset)
}
function resealFooter(buf) {
  const start = buf.length - 160
  sha256(buf.subarray(start, start + 128)).copy(buf, start + 128)
  return buf
}
function mutateContainer(source, mutate) {
  const copy = Buffer.from(source)
  mutate(copy, copy.length - 160)
  return copy
}

// ---------------------------------------------------------------------------
// Expected-tree verification: exact membership, modes, contents, no symlinks.
// ---------------------------------------------------------------------------
function verifyTree(cacheRoot, files, label) {
  const expected = new Map(files.map(f => [f.path, { data: Buffer.from(f.data), exec: !!f.executable }]))
  const seen = new Set()
  function walk(dir, prefix) {
    const names = readdirSync(dir).sort()
    for (const name of names) {
      const abs = join(dir, name)
      const rel = prefix ? `${prefix}/${name}` : name
      const st = lstatSync(abs)
      if (st.isDirectory()) {
        assert.ok(!st.isSymbolicLink(), `${label}: directory ${rel} must not be a symlink`)
        assert.equal(st.mode & 0o7777, 0o700, `${label}: directory ${rel} must be 0700`)
        assert.equal(st.uid, process.geteuid(), `${label}: directory ${rel} owner`)
        walk(abs, rel)
      } else if (st.isFile()) {
        assert.ok(!st.isSymbolicLink(), `${label}: file ${rel} must not be a symlink`)
        const want = expected.get(rel)
        assert.ok(want, `${label}: unexpected extracted file ${rel}`)
        assert.equal(seen.has(rel), false, `${label}: duplicate file ${rel}`)
        seen.add(rel)
        const mode = want.exec ? 0o700 : 0o600
        assert.equal(st.mode & 0o7777, mode, `${label}: mode of ${rel}`)
        assert.equal(st.uid, process.geteuid(), `${label}: owner of ${rel}`)
        assert.equal(st.nlink, 1, `${label}: nlink of ${rel}`)
        assert.equal(st.size, want.data.length, `${label}: size of ${rel}`)
        assert.deepEqual(readFileSync(abs), want.data, `${label}: content of ${rel}`)
      } else {
        assert.fail(`${label}: extracted tree contains symlink/special object ${rel}`)
      }
    }
  }
  walk(cacheRoot, '')
  assert.equal(seen.size, expected.size, `${label}: extracted file count`)
  for (const path of expected.keys()) assert.ok(seen.has(path), `${label}: missing extracted file ${path}`)
}
function listTempNames(dir) {
  return readdirSync(dir).filter(name => name.startsWith('.tmp-'))
}
function snapshotTree(cacheRoot) {
  const out = new Map()
  function walk(dir, prefix) {
    for (const name of readdirSync(dir).sort()) {
      const abs = join(dir, name)
      const rel = prefix ? `${prefix}/${name}` : name
      const st = lstatSync(abs)
      out.set(rel, { ino: st.ino, mtimeMs: st.mtimeMs, size: st.size, mode: st.mode & 0o7777 })
      if (st.isDirectory()) walk(abs, rel)
    }
  }
  walk(cacheRoot, '')
  return out
}

try {
  // -------------------------------------------------------------------------
  // 1. Independent v1 fixtures, strict probe, format isolation, bare ELF.
  // -------------------------------------------------------------------------
  const elfRuntime = minimalElfRuntime()
  const bigData = Buffer.alloc(5 * 1024 * 1024 + 123)
  for (let i = 0; i < bigData.length; i++) {
    // Repeating 251-byte pattern plus long identical runs: one zstd frame
    // larger than 4 MiB of plaintext, compressed well below the 8 MiB bound.
    bigData[i] = i % 1024 < 512 ? (i % 251) : 0x41
  }
  const baseFiles = [
    { path: 'empty.txt', data: Buffer.alloc(0) },
    { path: 'hello.txt', data: Buffer.from('hello legacy v1\n') },
    { path: 'bin/run', data: Buffer.from([0, 1, 2, 3, 0x7f, 0x80, 0xfe, 0xff]), executable: true },
    { path: 'dir with space/note.txt', data: Buffer.from('space path\n') },
    { path: 'unicode/日本語.txt', data: Buffer.from('日本語 legacy\n', 'utf8') },
    { path: '.hidden', data: Buffer.from('hidden legacy\n') },
    { path: 'big.bin', data: bigData },
  ]
  const base = buildV1Container({ runtime: elfRuntime, files: baseFiles, level: 6 })
  const key = sha256hex(base.manifest)
  const basePacked = join(root, 'base-v1.packed')
  writeFileSync(basePacked, base.container)
  const bareElfPath = join(root, 'bare.elf')
  writeFileSync(bareElfPath, elfRuntime)

  const validProbe = runProbe(['--probe-v1', basePacked])
  assert.equal(validProbe.status, 0, validProbe.stderr)
  assert.equal(validProbe.stdout, 'valid\n')
  assert.equal(validProbe.stderr, '')
  const bareProbe = runProbe(['--probe-v1', bareElfPath])
  assert.equal(bareProbe.status, 3, `bare: ${bareProbe.stderr}`)
  assert.match(bareProbe.stderr, /bare/)
  // Format isolation: v2 probe rejects v1 (invalid, never valid/bare fallback
  // for the trailing overlay) and v1 probe rejects a v2 image / non-ELF.
  const v2ProbeOnV1 = runProbe(['--probe', basePacked])
  assert.equal(v2ProbeOnV1.status, 1, v2ProbeOnV1.stderr)
  assert.match(v2ProbeOnV1.stderr, /invalid packed image/)
  const v2ProbeHelp = runProbe(['--help'])
  assert.equal(v2ProbeHelp.status, 0, v2ProbeHelp.stderr)
  assert.match(v2ProbeHelp.stdout, /--probe-v1/)
  assert.match(v2ProbeHelp.stdout, /--extract-v1/)
  assert.equal(runProbe(['--probe-v1']).status, 2)
  assert.equal(runProbe(['--extract-v1']).status, 2)
  // v1 probe on an ELF with an arbitrary (non-v1) trailing overlay: invalid.
  const appendedOverlay = join(root, 'appended-overlay.packed')
  writeFileSync(appendedOverlay, Buffer.concat([elfRuntime, Buffer.alloc(300, 0x5a)]))
  expectProbeInvalid(['--probe-v1', appendedOverlay], 'arbitrary ELF overlay')
  // v1 probe on a non-ELF file carrying a structurally valid v1 footer: invalid.
  const nonElf = buildV1Container({
    runtime: Buffer.from(Array.from({ length: 64 }, (_, i) => (i * 7 + 3) & 0xff)),
    files: [{ path: 'a.txt', data: Buffer.from('abc') }],
    level: 3,
  })
  const nonElfPath = join(root, 'non-elf-v1.packed')
  writeFileSync(nonElfPath, nonElf.container)
  expectProbeInvalid(['--probe-v1', nonElfPath], 'non-ELF v1 carrier', /ELF64 runtime/)
  // v1 probe on a v2 image: header is ELF64, overlay is v2, final 160 bytes
  // are not a v1 footer with matching magic -> invalid.
  const fakeV2 = Buffer.from(base.container)
  fakeV2.fill(0, 528, 688)
  fakeV2.write('EMOONPK2', 528, 'ascii')
  const fakeV2Path = join(root, 'v2-magic.packed')
  writeFileSync(fakeV2Path, fakeV2)
  expectProbeInvalid(['--probe-v1', fakeV2Path], 'v2 magic is not v1')
  ok('v1 probe: valid packed ELF, bare ELF, format isolation from v2, non-ELF/arbitrary overlay rejected')

  // -------------------------------------------------------------------------
  // 2. Footer/manifest/payload/carrier corruption is rejected by the probe
  //    and never degrades to bare.
  // -------------------------------------------------------------------------
  {
    const cases = []
    const add = (name, container, pattern) => {
      const path = join(root, `corrupt-${name}.packed`)
      writeFileSync(path, container)
      cases.push({ name, path, pattern })
    }
    add('footer-magic', mutateContainer(base.container, (b, f) => { b[f] ^= 0x01 }), /footer/i)
    add('footer-checksum', mutateContainer(base.container, (b, f) => { b[f + 159] ^= 0x01 }), /checksum/i)
    add('footer-version', mutateContainer(base.container, (b, f) => { writeU32LE(b, f + 8, 2); resealFooter(b) }), /version/i)
    add('footer-length', mutateContainer(base.container, (b, f) => { writeU32LE(b, f + 12, 161); resealFooter(b) }), /length/i)
    add('footer-flags', mutateContainer(base.container, (b, f) => { writeU64LE(b, f + 120, 1); resealFooter(b) }), /flags/i)
    add('footer-count-limit', mutateContainer(base.container, (b, f) => { writeU64LE(b, f + 112, 1000001); resealFooter(b) }), /count/i)
    add('geometry-zero-payload-offset', mutateContainer(base.container, (b, f) => { writeU64LE(b, f + 16, 0); resealFooter(b) }), /geometry|offset/i)
    add('geometry-gap', mutateContainer(base.container, (b, f) => { writeU64LE(b, f + 32, base.footer.readBigUInt64LE(32) + 1n); resealFooter(b) }), /geometry|follow/i)
    add('geometry-overflow', mutateContainer(base.container, (b, f) => {
      writeU64LE(b, f + 16, 0xffffffffffffffffn); writeU64LE(b, f + 24, 1n); resealFooter(b)
    }), /geometry|overflow/i)
    add('elf-eof-mismatch', mutateContainer(base.container, (b, f) => {
      const originalPayloadLength = base.footer.readBigUInt64LE(24)
      writeU64LE(b, f + 16, 127n); writeU64LE(b, f + 24, originalPayloadLength + 1n); resealFooter(b)
    }), /logical EOF|payload_offset/i)
    add('manifest-hash', mutateContainer(base.container, (b) => { b[base.runtime.length + base.payload.length + 1] ^= 0x01 }), /manifest|SHA-256/i)
    add('manifest-magic-resealed', mutateContainer(base.container, (b, f) => {
      const m = f - base.manifest.length
      b[m] ^= 0x01
      sha256(b.subarray(m, m + base.manifest.length)).copy(b, f + 80)
      resealFooter(b)
    }), /manifest/i)
    add('payload-byte', mutateContainer(base.container, (b) => { b[base.runtime.length] ^= 0x01 }), /payload|SHA-256/i)
    add('truncated-one-byte', base.container.subarray(0, base.container.length - 1), /footer|truncated|geometry/i)
    add('appended-byte', Buffer.concat([base.container, Buffer.from([0])]), /footer|geometry|truncated/i)
    for (const c of cases) {
      expectProbeInvalid(['--probe-v1', c.path], c.name, c.pattern)
      // Extraction must fail invalid as well, publish nothing, and not leak
      // a final key directory or staging directory.
      const cache = join(root, `cache-corrupt-${c.name}`)
      expectExtractInvalid(['--extract-v1', c.path, cache], `${c.name} extract`, /invalid legacy v1/)
      const packedDir = join(cache, 'emoon', 'packed-v1')
      if (existsSync(packedDir)) {
        assert.ok(!existsSync(join(packedDir, key)), `${c.name}: corrupted carrier published a final cache`)
        assert.deepEqual(listTempNames(packedDir), [], `${c.name}: staging leaked`)
      }
    }
    // Removing the complete overlay leaves the original bare ELF runtime;
    // like v1 load_container this is classified bare, never valid.
    const strippedPath = join(root, 'stripped-to-bare.packed')
    writeFileSync(strippedPath, base.container.subarray(0, base.runtime.length))
    assert.equal(runProbe(['--probe-v1', strippedPath]).status, 3)
    // Extraction CLI on a bare ELF exits 3 like v2.
    const bareExtract = runProbe(['--extract-v1', bareElfPath, join(root, 'cache-bare')])
    assert.equal(bareExtract.status, 3, bareExtract.stderr)
  }
  ok('corrupt v1 footer/manifest/payload/geometry/carrier variants rejected by probe and extraction without publishing cache')

  // -------------------------------------------------------------------------
  // 3. Cold and warm extraction into `emoon/packed-v1/<key>`.
  // -------------------------------------------------------------------------
  const baseCache = join(root, 'cache-base')
  const expectedRoot = join(baseCache, 'emoon', 'packed-v1', key)
  const cold = runProbe(['--extract-v1', basePacked, baseCache])
  assert.equal(cold.status, 0, `cold extraction failed: ${cold.stderr}`)
  assert.equal(cold.stdout, expectedRoot + '\n')
  assert.equal(cold.stderr, '')
  assert.ok(!existsSync(join(baseCache, 'emoon', 'packed-v2')), 'v1 extraction must not create packed-v2')
  verifyTree(expectedRoot, baseFiles, 'v1 cold extraction')
  for (const dir of [join(baseCache, 'emoon'), join(baseCache, 'emoon', 'packed-v1'), expectedRoot]) {
    const st = lstatSync(dir)
    assert.ok(st.isDirectory() && !st.isSymbolicLink(), `${dir} must be a real directory`)
    assert.equal(st.mode & 0o7777, 0o700, `${dir} must be 0700`)
    assert.equal(st.uid, process.geteuid())
  }
  const lockPath = join(baseCache, 'emoon', 'packed-v1', `${key}.lock`)
  const lockStat = lstatSync(lockPath)
  assert.ok(lockStat.isFile() && !lockStat.isSymbolicLink())
  assert.equal(lockStat.mode & 0o7777, 0o600)
  assert.equal(lockStat.nlink, 1)
  assert.deepEqual(listTempNames(join(baseCache, 'emoon', 'packed-v1')), [])
  ok('v1 cold extraction: exact tree, contents, 0700/0600 modes, empty file, large >4 MiB frame, private packed-v1 namespace and lock')

  const beforeWarm = snapshotTree(expectedRoot)
  await new Promise(resolveDelay => setTimeout(resolveDelay, 40))
  const warm = runProbe(['--extract-v1', basePacked, baseCache])
  assert.equal(warm.status, 0, warm.stderr)
  assert.equal(warm.stdout, expectedRoot + '\n')
  const afterWarm = snapshotTree(expectedRoot)
  assert.deepEqual(afterWarm, beforeWarm, 'warm hit must not rewrite extracted files')
  ok('v1 warm cache hit returns same absolute root without rewriting files')

  // Warm cache must not mask carrier damage.
  {
    const damaged = join(root, 'damaged-with-warm-cache.packed')
    writeFileSync(damaged, mutateContainer(base.container, (b) => { b[base.runtime.length + 2] ^= 0x01 }))
    expectExtractInvalid(['--extract-v1', damaged, baseCache], 'warm cache damaged carrier', /invalid legacy v1/)
    verifyTree(expectedRoot, baseFiles, 'cache after damaged carrier')
  }
  ok('damaged v1 carrier is rejected even with a valid warm cache')

  // Cache base selection: XDG override and HOME fallback (Darwin-native
  // Library/Caches default, consistent with the v2 resolver; namespace stays
  // emoon/packed-v1/<key>). Relative/traversal values fail closed.
  {
    const xdgBase = join(root, 'xdg-base')
    const envOnly = { PATH: process.env.PATH ?? '', XDG_CACHE_HOME: xdgBase, HOME: join(root, 'unused-home') }
    const xdg = runProbe(['--extract-v1', basePacked], envOnly)
    assert.equal(xdg.status, 0, xdg.stderr)
    assert.equal(xdg.stdout.trim(), join(xdgBase, 'emoon', 'packed-v1', key))
    verifyTree(join(xdgBase, 'emoon', 'packed-v1', key), baseFiles, 'XDG override')
    const home = join(root, 'home-dir')
    mkdirSync(home)
    const homeEnv = { PATH: process.env.PATH ?? '', HOME: home }
    const homeResult = runProbe(['--extract-v1', basePacked], homeEnv)
    assert.equal(homeResult.status, 0, homeResult.stderr)
    assert.equal(homeResult.stdout.trim(), join(home, 'Library', 'Caches', 'emoon', 'packed-v1', key))
    verifyTree(join(home, 'Library', 'Caches', 'emoon', 'packed-v1', key), baseFiles, 'HOME fallback')
    // Empty XDG falls back to HOME.
    const emptyXdg = runProbe(['--extract-v1', basePacked], { PATH: process.env.PATH ?? '', HOME: home, XDG_CACHE_HOME: '' })
    assert.equal(emptyXdg.status, 0, emptyXdg.stderr)
    assert.equal(emptyXdg.stdout.trim(), homeResult.stdout.trim())
    // Relative/traversal cache base rejected; missing env rejected.
    expectExtractInvalid(['--extract-v1', basePacked, 'relative/cache'], 'relative cache base', /absolute/)
    expectExtractInvalid(['--extract-v1', basePacked, '/tmp/../escape'], 'traversal cache base', /traversal/)
    const noEnv = runProbe(['--extract-v1', basePacked], { PATH: process.env.PATH ?? '' })
    assert.equal(noEnv.status, 1, noEnv.stderr)
    assert.match(noEnv.stderr, /XDG_CACHE_HOME|HOME/)
  }
  ok('v1 cache base: XDG_CACHE_HOME override, HOME Library/Caches fallback (Darwin), traversal/relative/missing env rejected')

  // -------------------------------------------------------------------------
  // 4. Cache tamper detection and safe rebuild; symlinks never followed.
  // -------------------------------------------------------------------------
  {
    const cache = join(root, 'cache-tamper')
    const first = runProbe(['--extract-v1', basePacked, cache])
    assert.equal(first.status, 0, first.stderr)
    const cacheRoot = first.stdout.trim()
    const outsideDir = join(root, 'outside-target-dir')
    mkdirSync(outsideDir)
    writeFileSync(join(outsideDir, 'keep.txt'), 'outside must survive\n')
    const outsideFile = join(root, 'outside-target-file')
    writeFileSync(outsideFile, 'outside file must survive\n')
    const tampers = [
      { name: 'content', apply: () => { const p = join(cacheRoot, 'hello.txt'); const b = readFileSync(p); b[0] ^= 0x01; writeFileSync(p, b) } },
      { name: 'mode', apply: () => chmodSync(join(cacheRoot, 'hello.txt'), 0o644) },
      { name: 'extra-file', apply: () => writeFileSync(join(cacheRoot, 'extra.txt'), 'extra\n') },
      { name: 'missing-file', apply: () => unlinkSync(join(cacheRoot, 'hello.txt')) },
      { name: 'extra-subdir-file', apply: () => writeFileSync(join(cacheRoot, 'bin', 'extra'), 'extra\n') },
      { name: 'file-symlink', apply: () => { unlinkSync(join(cacheRoot, 'hello.txt')); symlinkSync(outsideFile, join(cacheRoot, 'hello.txt')) } },
      { name: 'dir-symlink', apply: () => { rmSync(join(cacheRoot, 'bin'), { recursive: true }); symlinkSync(outsideDir, join(cacheRoot, 'bin')) } },
      { name: 'root-mode', apply: () => chmodSync(cacheRoot, 0o755) },
      { name: 'file-hardlink', apply: () => { unlinkSync(join(cacheRoot, 'hello.txt')); linkSync(outsideFile, join(cacheRoot, 'hello.txt')) } },
      { name: 'subdir-mode', apply: () => chmodSync(join(cacheRoot, 'bin'), 0o755) },
    ]
    for (const tamper of tampers) {
      tamper.apply()
      const rebuilt = runProbe(['--extract-v1', basePacked, cache])
      assert.equal(rebuilt.status, 0, `${tamper.name}: expected rebuild, got ${rebuilt.stderr}`)
      assert.equal(rebuilt.stdout.trim(), cacheRoot)
      verifyTree(cacheRoot, baseFiles, `after tamper ${tamper.name}`)
      assert.equal(readFileSync(join(outsideDir, 'keep.txt'), 'utf8'), 'outside must survive\n', `${tamper.name}: outside dir changed`)
      assert.equal(readFileSync(outsideFile, 'utf8'), 'outside file must survive\n', `${tamper.name}: outside file changed`)
    }
  }
  ok('planted v1 cache anomalies (content/mode/extra/missing/symlink/hardlink) are detected and safely rebuilt; external targets untouched')

  // Managed directories follow the strict v2-style policy: wrong mode or
  // symlink in emoon/packed-v1 fails closed instead of being repaired.
  {
    const baseStrict = join(root, 'cache-strict-mode')
    mkdirSync(join(baseStrict, 'emoon', 'packed-v1'), { recursive: true, mode: 0o700 })
    chmodSync(join(baseStrict, 'emoon'), 0o700)
    chmodSync(join(baseStrict, 'emoon', 'packed-v1'), 0o755)
    const rejected = runProbe(['--extract-v1', basePacked, baseStrict])
    assert.equal(rejected.status, 1, `wrong packed-v1 mode: ${rejected.stderr}`)
    assert.match(rejected.stderr, /packed-v1|0700|mode/)
    assert.ok(!existsSync(join(baseStrict, 'emoon', 'packed-v1', key)), 'strict policy must not publish under wrong managed mode')
    chmodSync(join(baseStrict, 'emoon', 'packed-v1'), 0o700)
    const fixed = runProbe(['--extract-v1', basePacked, baseStrict])
    assert.equal(fixed.status, 0, fixed.stderr)
    verifyTree(join(baseStrict, 'emoon', 'packed-v1', key), baseFiles, 'strict mode fixed')

    const baseSymlink = join(root, 'cache-strict-symlink')
    const outside = join(root, 'outside-managed')
    mkdirSync(join(baseSymlink, 'emoon'), { recursive: true, mode: 0o700 })
    mkdirSync(outside, { mode: 0o700 })
    chmodSync(join(baseSymlink, 'emoon'), 0o700)
    symlinkSync(outside, join(baseSymlink, 'emoon', 'packed-v1'))
    const symRejected = runProbe(['--extract-v1', basePacked, baseSymlink])
    assert.equal(symRejected.status, 1, `packed-v1 symlink: ${symRejected.stderr}`)
    assert.deepEqual(readdirSync(outside), [], 'managed dir symlink target must not be written')
    assert.ok(lstatSync(join(baseSymlink, 'emoon', 'packed-v1')).isSymbolicLink(), 'managed symlink must not be repaired/followed')

    const baseLock = join(root, 'cache-lock-symlink')
    mkdirSync(join(baseLock, 'emoon', 'packed-v1'), { recursive: true, mode: 0o700 })
    chmodSync(join(baseLock, 'emoon'), 0o700)
    chmodSync(join(baseLock, 'emoon', 'packed-v1'), 0o700)
    const lockTarget = join(root, 'outside-lock-target')
    writeFileSync(lockTarget, 'outside lock target\n')
    symlinkSync(lockTarget, join(baseLock, 'emoon', 'packed-v1', `${key}.lock`))
    const lockRejected = runProbe(['--extract-v1', basePacked, baseLock])
    assert.equal(lockRejected.status, 1, `lock symlink: ${lockRejected.stderr}`)
    assert.equal(readFileSync(lockTarget, 'utf8'), 'outside lock target\n')
    assert.ok(lstatSync(join(baseLock, 'emoon', 'packed-v1', `${key}.lock`)).isSymbolicLink())
    assert.ok(!existsSync(join(baseLock, 'emoon', 'packed-v1', key)))

    // Symlinked cache-base component is rejected without creating anything
    // in the target.
    const baseLink = join(root, 'cache-base-link')
    const realTarget = join(root, 'real-cache-target')
    mkdirSync(realTarget, { mode: 0o700 })
    symlinkSync(realTarget, baseLink)
    const baseLinkRejected = runProbe(['--extract-v1', basePacked, baseLink])
    assert.equal(baseLinkRejected.status, 1, `cache base symlink: ${baseLinkRejected.stderr}`)
    assert.deepEqual(readdirSync(realTarget), [], 'cache base symlink target must stay empty')
  }
  ok('v1 strict managed directories/lock/cache-base: wrong mode and symlinks fail closed without repair or following')

  // -------------------------------------------------------------------------
  // 5. zstd frame strictness on v1 extraction with fully re-sealed metadata.
  // -------------------------------------------------------------------------
  {
    const dictFrame = Buffer.from('28b52ffd20668d000040616e64206d6f7265020069e0bc400a41', 'hex')
    const dictPlain = Buffer.from('emoon legacy dictionary bytes: shared phrase alpha beta gamma\nand more shared phrase alpha beta gamma\n')
    const variants = [
      {
        name: 'truncated-frame',
        files: [{ path: 'file.bin', data: Buffer.from('abc') }],
        transform: frame => frame.subarray(0, frame.length - 1),
      },
      {
        name: 'trailing-byte',
        files: [{ path: 'file.bin', data: Buffer.from('abc') }],
        transform: frame => Buffer.concat([frame, Buffer.from([0x00])]),
      },
      {
        name: 'concatenated-frame',
        files: [{ path: 'file.bin', data: Buffer.from('abc') }],
        transform: frame => Buffer.concat([frame, zstdFrame(Buffer.from('second frame'), 3)]),
      },
      {
        name: 'skippable-prefix',
        files: [{ path: 'file.bin', data: Buffer.from('abc') }],
        transform: frame => Buffer.concat([Buffer.from([0x50, 0x2a, 0x4d, 0x18, 0, 0, 0, 0]), frame]),
      },
      {
        name: 'bad-checksum',
        files: [{ path: 'file.bin', data: Buffer.from('abc') }],
        transform: frame => { const copy = Buffer.from(frame); copy[copy.length - 1] ^= 0x01; return copy },
      },
      {
        name: 'dictionary-frame',
        files: [{ path: 'file.bin', data: dictPlain }],
        transform: () => dictFrame,
      },
      {
        name: 'output-exceeds-declared',
        files: [{ path: 'file.bin', data: Buffer.from('01234') }],
        transform: () => zstdFrame(Buffer.from('0123456789'), 3),
      },
      {
        name: 'output-shorter-than-declared',
        files: [{ path: 'file.bin', data: Buffer.from('abcdef') }],
        transform: () => zstdFrame(Buffer.from('abc'), 3),
      },
      {
        name: 'wrong-plaintext-hash',
        files: [{ path: 'file.bin', data: Buffer.from('abc') }],
        transform: () => zstdFrame(Buffer.from('abd'), 3),
      },
    ]
    for (const variant of variants) {
      const built = buildV1Container({
        runtime: minimalElfRuntime(), files: variant.files, level: 6, frameTransform: variant.transform,
      })
      const path = join(root, `zstd-${variant.name}.packed`)
      writeFileSync(path, built.container)
      const cache = join(root, `cache-zstd-${variant.name}`)
      expectExtractInvalid(['--extract-v1', path, cache], variant.name, /invalid legacy v1/)
      const packedDir = join(cache, 'emoon', 'packed-v1')
      if (existsSync(packedDir)) {
        assert.deepEqual(listTempNames(packedDir), [], `${variant.name}: staging leaked`)
        assert.ok(!existsSync(join(packedDir, sha256hex(built.manifest))), `${variant.name}: published invalid cache`)
      }
    }
    // Positive control: a valid frame without the optional frame checksum is
    // still accepted (the C++ v1 reader likewise does not audit the frame
    // header for checksum presence; the writer normally emits one).
    const noCheck = buildV1Container({
      runtime: minimalElfRuntime(),
      files: [{ path: 'nocheck.txt', data: Buffer.from('abc') }],
      level: 6,
      frameTransform: (_frame, entry) => zstdFrame(entry.data, 3, false),
    })
    const noCheckPath = join(root, 'zstd-nocheck.packed')
    writeFileSync(noCheckPath, noCheck.container)
    const noCheckCache = join(root, 'cache-zstd-nocheck')
    const noCheckResult = runProbe(['--extract-v1', noCheckPath, noCheckCache])
    assert.equal(noCheckResult.status, 0, noCheckResult.stderr)
    verifyTree(noCheckResult.stdout.trim(), [{ path: 'nocheck.txt', data: Buffer.from('abc') }], 'no-checksum frame')
  }
  ok('v1 zstd strictness: truncated/trailing/concatenated/skippable/checksum/dictionary/oversize/undersize/hash mismatch rejected; valid no-checksum frame accepted')

  // -------------------------------------------------------------------------
  // 6. Concurrent cold extraction serializes on the per-key flock.
  // -------------------------------------------------------------------------
  {
    const concBase = join(root, 'cache-concurrent')
    const results = await Promise.all(Array.from({ length: 6 }, () => new Promise((resolveChild, rejectChild) => {
      const child = spawn(probe, ['--extract-v1', basePacked, concBase], { stdio: ['ignore', 'pipe', 'pipe'] })
      let stdout = ''
      let stderr = ''
      child.stdout.on('data', chunk => { stdout += chunk })
      child.stderr.on('data', chunk => { stderr += chunk })
      child.on('error', rejectChild)
      child.on('close', code => resolveChild({ code, stdout, stderr }))
    })))
    const concRoot = join(concBase, 'emoon', 'packed-v1', key)
    for (const result of results) {
      assert.equal(result.code, 0, `concurrent extraction failed: ${result.stderr}`)
      assert.equal(result.stdout.trim(), concRoot)
    }
    verifyTree(concRoot, baseFiles, 'concurrent extraction')
    assert.deepEqual(listTempNames(join(concBase, 'emoon', 'packed-v1')), [])
  }
  ok('six concurrent v1 cold extractions serialize on the per-key flock and publish one intact tree')

  console.log(`PASS emoon legacy v1 acceptance: ${passed} passed, 0 failed, ${skipped.length} skipped`)
  for (const line of skipped) console.log(`  skipped: ${line}`)
} finally {
  rmSync(root, { recursive: true, force: true, maxRetries: 5, retryDelay: 50 })
}

// macOS native acceptance test for the Pure MoonBit emoon v2 extractor and
// extraction cache (Phase 4). Usage:
//   node tests/acceptance/emoon_unpack_v2.mjs [path/to/emoon_unpack_probe.exe]
// or with both binaries explicitly:
//   node tests/acceptance/emoon_unpack_v2.mjs <packer> <probe>
//
// Packed fixtures are produced by the existing emoon-pack v2 CLI. Extraction,
// warm-cache validation, lock handling, stale-staging cleanup, corruption
// handling, RLIMIT_FSIZE failure, and concurrency are exercised against the
// real native probe executable. All temporary files are under one mkdtemp
// root and removed at the end.
import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import {
  appendFileSync, chmodSync, cpSync, existsSync, linkSync, lstatSync,
  mkdirSync, mkdtempSync, readFileSync, readdirSync, readlinkSync,
  realpathSync, renameSync, rmSync, statSync, symlinkSync, unlinkSync,
  writeFileSync,
} from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const here = dirname(fileURLToPath(import.meta.url))
const repo = resolve(here, '../..')
const defaultPacker = join(repo, '_build/native/release/build/cmd/emoon_pack/emoon_pack.exe')
const defaultProbe = join(repo, '_build/native/release/build/cmd/emoon_unpack_probe/emoon_unpack_probe.exe')
let packer = defaultPacker
let probe = defaultProbe
const positional = process.argv.slice(2)
if (positional.length === 1) {
  // Single argument is the probe binary (default packer).
  probe = resolve(positional[0])
} else if (positional.length >= 2) {
  packer = resolve(positional[0])
  probe = resolve(positional[1])
}
assert.ok(existsSync(packer), `emoon-pack binary not found: ${packer}`)
assert.ok(existsSync(probe), `emoon-unpack-probe binary not found: ${probe}`)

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

function runPacker(args) {
  const result = spawnSync(packer, args, { encoding: 'utf8' })
  assert.equal(result.error, undefined, `spawn packer failed: ${result.error}`)
  return result
}

function runProbe(args, env) {
  const result = spawnSync(probe, args, {
    encoding: 'utf8',
    env: env ?? { ...process.env },
    maxBuffer: 16 * 1024 * 1024,
  })
  assert.equal(result.error, undefined, `spawn probe failed: ${result.error}`)
  return {
    status: result.status,
    signal: result.signal,
    stdout: result.stdout,
    stderr: result.stderr,
  }
}

function envOnly(overrides) {
  // Deliberately do not inherit the caller's HOME/XDG_CACHE_HOME.
  return { PATH: process.env.PATH ?? '', ...overrides }
}

const realTmp = realpathSync(tmpdir())
const root = mkdtempSync(join(realTmp, 'emoon-unpack-v2-'))
const realRoot = realpathSync(root)

function pathInRoot(...parts) {
  return join(realRoot, ...parts)
}

function mkdirExact(path, mode = 0o700) {
  mkdirSync(path, { recursive: true, mode })
  chmodSync(path, mode)
  return path
}

function ensurePackedV2(base) {
  mkdirExact(base, 0o700)
  const emoon = join(base, 'emoon')
  mkdirExact(emoon, 0o700)
  const packed = join(emoon, 'packed-v2')
  mkdirExact(packed, 0o700)
  return packed
}

function lstatIfExists(path) {
  try {
    return lstatSync(path)
  } catch {
    return null
  }
}

function expectedDirsFor(files) {
  const dirs = new Set()
  for (const rel of files.keys()) {
    const parts = rel.split('/')
    let prefix = ''
    for (let index = 0; index < parts.length - 1; index += 1) {
      prefix = prefix ? `${prefix}/${parts[index]}` : parts[index]
      dirs.add(prefix)
    }
  }
  return dirs
}

function verifyExtractedTree(rootDir, files, label) {
  const rootStat = lstatSync(rootDir)
  assert.ok(rootStat.isDirectory() && !rootStat.isSymbolicLink(), `${label}: cache root must be a real directory`)
  assert.equal(rootStat.mode & 0o7777, 0o700, `${label}: cache root mode must be 0700`)
  assert.equal(rootStat.uid, process.geteuid(), `${label}: cache root owner must be euid`)
  const actualFiles = new Map()
  const actualDirs = new Map()
  function walk(absDir, relDir) {
    for (const name of readdirSync(absDir)) {
      const abs = join(absDir, name)
      const rel = relDir ? `${relDir}/${name}` : name
      const st = lstatSync(abs)
      if (st.isDirectory() && !st.isSymbolicLink()) {
        assert.equal(st.mode & 0o7777, 0o700, `${label}: directory ${rel} must be 0700`)
        assert.equal(st.uid, process.geteuid(), `${label}: directory ${rel} owner must be euid`)
        actualDirs.set(rel, st)
        walk(abs, rel)
      } else {
        actualFiles.set(rel, st)
      }
    }
  }
  walk(rootDir, '')
  const expectedDirs = expectedDirsFor(files)
  assert.deepEqual([...actualDirs.keys()].sort(), [...expectedDirs].sort(), `${label}: directory membership must match exactly`)
  assert.deepEqual([...actualFiles.keys()].sort(), [...files.keys()].sort(), `${label}: file membership must match exactly`)
  for (const [rel, expected] of files) {
    const abs = join(rootDir, rel)
    const st = lstatSync(abs)
    assert.ok(st.isFile() && !st.isSymbolicLink(), `${label}: ${rel} must be a regular file`)
    assert.equal(st.mode & 0o7777, expected.exec ? 0o700 : 0o600, `${label}: ${rel} mode mismatch`)
    assert.equal(st.uid, process.geteuid(), `${label}: ${rel} owner mismatch`)
    assert.equal(st.nlink, 1, `${label}: ${rel} nlink must be 1`)
    assert.equal(st.size, expected.data.length, `${label}: ${rel} size mismatch`)
    const actual = readFileSync(abs)
    assert.ok(actual.equals(expected.data), `${label}: ${rel} content mismatch`)
  }
}

function snapshotTree(rootDir) {
  const entries = []
  function walk(abs, rel) {
    const st = lstatSync(abs)
    entries.push({
      rel,
      ino: st.ino,
      mtimeMs: st.mtimeMs,
      mode: st.mode & 0o7777,
      size: st.size,
      kind: st.isDirectory() ? 'dir' : st.isFile() ? 'file' : 'other',
    })
    if (st.isDirectory()) {
      for (const name of readdirSync(abs).sort()) {
        walk(join(abs, name), rel ? `${rel}/${name}` : name)
      }
    }
  }
  walk(rootDir, '.')
  return entries
}

function parseFooter(packedPath, runtimeSize) {
  const buf = readFileSync(packedPath)
  assert.ok(buf.length >= 256 + runtimeSize, 'packed file too short')
  const footerStart = buf.length - 256
  const footer = buf.subarray(footerStart)
  assert.equal(footer.subarray(0, 8).toString('latin1'), 'EMOONPK2')
  assert.equal(footer.subarray(248, 256).toString('latin1'), '2KPNOOME')
  const payloadSize = Number(footer.readBigUInt64LE(24))
  const manifestOffset = Number(footer.readBigUInt64LE(32))
  const manifestSize = Number(footer.readBigUInt64LE(40))
  const imageSize = Number(footer.readBigUInt64LE(64))
  const payloadSha = footer.subarray(72, 104).toString('hex')
  const manifestSha = footer.subarray(104, 136).toString('hex')
  assert.equal(buf.length - imageSize, runtimeSize, 'image must begin after the runtime prefix')
  assert.equal(manifestOffset, payloadSize)
  const manifestStart = footerStart - manifestSize
  assert.equal(manifestStart, runtimeSize + payloadSize)
  const manifest = buf.subarray(manifestStart, manifestStart + manifestSize)
  assert.equal(createHash('sha256').update(manifest).digest('hex'), manifestSha)
  assert.equal(createHash('sha256').update(buf.subarray(runtimeSize, runtimeSize + payloadSize)).digest('hex'), payloadSha)
  return {
    buf, footerStart, manifestStart, manifestSize, payloadStart: runtimeSize, payloadSize, imageSize, key: manifestSha,
  }
}

function tempPath(...parts) {
  return join(realRoot, ...parts)
}

function writeVariant(buffer, name, mutate) {
  const copy = Buffer.from(buffer)
  mutate(copy)
  const path = tempPath(name)
  writeFileSync(path, copy, { mode: 0o644 })
  return path
}

function listTempNames(base) {
  const packedDir = join(base, 'emoon', 'packed-v2')
  if (!existsSync(packedDir)) return []
  return readdirSync(packedDir).filter((name) => name.startsWith('.tmp-'))
}

function assertNoTempOrFinal(base, key, label) {
  const packedDir = join(base, 'emoon', 'packed-v2')
  assert.ok(!existsSync(join(packedDir, key)), `${label}: final cache directory must not exist`)
  assert.deepEqual(listTempNames(base), [], `${label}: no staging directory may remain`)
}

function readSmallFile(path) {
  return readFileSync(path, 'utf8')
}

// ---------------------------------------------------------------------------
// Distribution fixtures and packing with the existing emoon-pack CLI.
// ---------------------------------------------------------------------------

function makeFullDistribution(dir) {
  const files = new Map()
  function put(rel, data, exec = false) {
    const abs = join(dir, ...rel.split('/'))
    mkdirSync(dirname(abs), { recursive: true, mode: 0o755 })
    writeFileSync(abs, data)
    chmodSync(abs, exec ? 0o755 : 0o644)
    files.set(rel, { data: Buffer.from(data), exec })
  }
  put('.hidden', Buffer.from('hidden file\n'))
  put('hello.txt', Buffer.from('hello packed v2\n'))
  put('empty.bin', Buffer.alloc(0))
  put('scripts/run.sh', Buffer.from('#!/bin/sh\necho hi\n'), true)
  put('scripts/empty-exec', Buffer.alloc(0), true)
  put('nested/deep/日本語 🚀.txt', Buffer.from('unicodé content\n', 'utf8'))
  put('café.txt', Buffer.from('NFC composed name\n', 'utf8'))
  put('dir with space/name with space.txt', Buffer.from('space path\n'))
  put('nested/zero/empty', Buffer.alloc(0))
  const pattern = Buffer.from(
    'The quick brown fox jumps over the lazy dog. 0123456789 émoji 🚀\n'.repeat(64),
    'utf8',
  )
  const bigSize = 4 * 1024 * 1024 + 12345
  const big = Buffer.alloc(bigSize)
  for (let offset = 0; offset < bigSize; offset += pattern.length) {
    pattern.copy(big, offset, 0, Math.min(pattern.length, bigSize - offset))
  }
  put('big-text.txt', big)
  const randomSize = 1200 * 1024
  const random = Buffer.alloc(randomSize)
  let state = 0x12345678
  for (let offset = 0; offset < randomSize; offset += 4) {
    state ^= state << 13
    state >>>= 0
    state ^= state >>> 17
    state ^= state << 5
    state >>>= 0
    random.writeUInt32LE(state, offset)
  }
  put('random.bin', random)
  return files
}

function makeSmallDistribution(dir) {
  const files = new Map()
  function put(rel, data, exec = false) {
    const abs = join(dir, ...rel.split('/'))
    mkdirSync(dirname(abs), { recursive: true, mode: 0o755 })
    writeFileSync(abs, data)
    chmodSync(abs, exec ? 0o755 : 0o644)
    files.set(rel, { data: Buffer.from(data), exec })
  }
  put('hello.txt', Buffer.from('store codec hello\n'))
  put('empty', Buffer.alloc(0))
  put('bin/run.sh', Buffer.from('#!/bin/sh\nexit 0\n'), true)
  put('unicode/日本語.txt', Buffer.from('日本語 store\n', 'utf8'))
  put('a/b/c.txt', Buffer.from('nested store\n'))
  return files
}

function packFixture(name, distDir, runtimePath, extraArgs = []) {
  const out = tempPath(`${name}.packed`)
  const result = runPacker([
    '--runtime', runtimePath,
    '--dir', distDir,
    '--out', out,
    ...extraArgs,
  ])
  assert.equal(result.status, 0, `packing ${name} failed: ${result.stderr}\n${result.stdout}`)
  return out
}

// Synthetic structurally valid ELF64 runtime: ELF header, one PT_LOAD program
// header covering the whole 128-byte file, no section header table. This is
// deliberately generated here (not copied from a system binary) and must not
// contain any v2 metadata marker.
function makeElf64Runtime() {
  const elf = Buffer.alloc(128)
  Buffer.from([0x7f, 0x45, 0x4c, 0x46, 2, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0]).copy(elf, 0)
  elf.writeUInt16LE(2, 16) // e_type = ET_EXEC
  elf.writeUInt16LE(62, 18) // e_machine = EM_X86_64
  elf.writeUInt32LE(1, 20) // e_version = EV_CURRENT
  elf.writeBigUInt64LE(64n, 32) // e_phoff
  elf.writeUInt16LE(64, 52) // e_ehsize
  elf.writeUInt16LE(56, 54) // e_phentsize
  elf.writeUInt16LE(1, 56) // e_phnum
  elf.writeUInt16LE(0, 58) // e_shentsize (no section table)
  elf.writeUInt16LE(0, 60) // e_shnum
  elf.writeUInt16LE(0, 62) // e_shstrndx
  elf.writeUInt32LE(1, 64) // p_type = PT_LOAD
  elf.writeUInt32LE(5, 68) // p_flags = R|X
  elf.writeBigUInt64LE(0n, 72) // p_offset
  elf.writeBigUInt64LE(0x400000n, 80) // p_vaddr
  elf.writeBigUInt64LE(128n, 96) // p_filesz
  elf.writeBigUInt64LE(128n, 104) // p_memsz
  elf.writeBigUInt64LE(0x1000n, 112) // p_align
  return elf
}

// Synthetic structurally valid thin arm64 Mach-O carrier. Layout mirrors an
// ld64 -sectcreate link followed by ad-hoc signing: __TEXT covers the header
// and load commands, __EMOON is page-rounded around its single __packed
// section, and __LINKEDIT follows as a trailing non-empty segment. The image
// is therefore NOT at physical EOF; probing/extraction must read exactly the
// __EMOON,__packed section bytes.
function makeMachOPackedCarrier(image) {
  const page = 0x4000
  const emoonFilesize = Math.ceil(image.length / page) * page
  const linkeditOff = page + emoonFilesize
  const total = linkeditOff + 64
  const buf = Buffer.alloc(total)
  buf.writeUInt32LE(0xfeedfacf, 0) // MH_MAGIC_64
  buf.writeUInt32LE(0x0100000c, 4) // CPU_TYPE_ARM64
  buf.writeUInt32LE(0, 8) // CPU_SUBTYPE_ARM64_ALL
  buf.writeUInt32LE(2, 12) // MH_EXECUTE
  buf.writeUInt32LE(3, 16) // ncmds
  buf.writeUInt32LE(376, 20) // sizeofcmds = 152 + 152 + 72
  const writeSegment = (at, name, vmaddr, vmsize, fileoff, filesize, nsects, flags, maxprot, initprot) => {
    buf.writeUInt32LE(0x19, at) // LC_SEGMENT_64
    buf.writeUInt32LE(72 + nsects * 80, at + 4)
    buf.write(name, at + 8, 16, 'latin1')
    buf.writeBigUInt64LE(vmaddr, at + 24)
    buf.writeBigUInt64LE(vmsize, at + 32)
    buf.writeBigUInt64LE(fileoff, at + 40)
    buf.writeBigUInt64LE(filesize, at + 48)
    buf.writeUInt32LE(maxprot, at + 56)
    buf.writeUInt32LE(initprot, at + 60)
    buf.writeUInt32LE(nsects, at + 64)
    buf.writeUInt32LE(flags, at + 68)
  }
  const writeSection = (at, sectname, segname, addr, size, offset, flags) => {
    buf.write(sectname, at, 16, 'latin1')
    buf.write(segname, at + 16, 16, 'latin1')
    buf.writeBigUInt64LE(addr, at + 32)
    buf.writeBigUInt64LE(size, at + 40)
    buf.writeUInt32LE(offset, at + 48)
    buf.writeUInt32LE(2, at + 52)
    buf.writeUInt32LE(flags, at + 64)
  }
  const textCmd = 32
  const emoonCmd = 184
  const linkeditCmd = 336
  const vmaddrText = 0x100000000n
  const vmaddrEmoon = vmaddrText + BigInt(page)
  const vmaddrLinkedit = vmaddrEmoon + BigInt(emoonFilesize)
  writeSegment(textCmd, '__TEXT', vmaddrText, BigInt(page), 0n, BigInt(page), 1, 0, 5, 5)
  writeSection(textCmd + 72, '__text', '__TEXT', vmaddrText + 408n, 16n, 408, 0x80000400)
  writeSegment(emoonCmd, '__EMOON', vmaddrEmoon, BigInt(emoonFilesize), BigInt(page), BigInt(emoonFilesize), 1, 4, 3, 0)
  writeSection(emoonCmd + 72, '__packed', '__EMOON', vmaddrEmoon, BigInt(image.length), page, 0)
  writeSegment(linkeditCmd, '__LINKEDIT', vmaddrLinkedit, BigInt(page), BigInt(linkeditOff), 64n, 0, 0, 1, 1)
  image.copy(buf, page)
  return { buf, total, imageStart: page, imageSize: image.length, emoonCmd, linkeditCmd, sectionAt: emoonCmd + 72 }
}

// ---------------------------------------------------------------------------
// Main test suite.
// ---------------------------------------------------------------------------

try {
  // Strict ELF64 carrier e2e: pack a synthetic structurally valid ELF64
  // runtime. The image is appended after the ELF logical EOF and ends at
  // physical EOF (footer at EOF).
  const elfRuntime = makeElf64Runtime()
  const runtimeSize = elfRuntime.length
  assert.ok(!elfRuntime.includes(Buffer.from('EMOONPK2', 'latin1')))
  assert.ok(!elfRuntime.includes(Buffer.from('2KPNOOME', 'latin1')))
  assert.ok(!elfRuntime.includes(Buffer.from('EMANIF02', 'latin1')))
  const runtimePath = tempPath('runtime-elf64.bin')
  writeFileSync(runtimePath, elfRuntime, { mode: 0o644 })

  const fullDistDir = tempPath('dist-full')
  const fullFiles = makeFullDistribution(fullDistDir)
  const packed = packFixture('full', fullDistDir, runtimePath)
  const footer = parseFooter(packed, runtimeSize)
  const key = footer.key
  assert.match(key, /^[0-9a-f]{64}$/)

  // -------------------------------------------------------------------------
  // 1. Probe classification: valid, bare, invalid (never corrupt -> bare).
  // -------------------------------------------------------------------------
  {
    const help = runProbe(['--help'])
    assert.equal(help.status, 0, help.stderr)
    assert.match(help.stdout, /^usage: emoon-unpack-probe /)
    assert.equal(runProbe([]).status, 2)
    assert.equal(runProbe(['--probe']).status, 2)
    ok('probe CLI help and usage exit codes')
  }

  {
    const valid = runProbe(['--probe', packed])
    assert.equal(valid.status, 0, valid.stderr)
    assert.equal(valid.stdout.trim(), 'valid')
    assert.equal(valid.stderr, '')

    // A structurally valid ELF64 without a v2 image is bare.
    const bareElf = tempPath('bare-elf64.bin')
    writeFileSync(bareElf, elfRuntime)
    const bareResult = runProbe(['--probe', bareElf])
    assert.equal(bareResult.status, 3, `stdout=${bareResult.stdout} stderr=${bareResult.stderr}`)
    assert.equal(bareResult.stdout, '')
    assert.match(bareResult.stderr, /bare/)

    // Unstructured/non-executable bytes are invalid under the strict carrier
    // parser; they must not be classified as bare.
    const unstructured = tempPath('unstructured-4096.bin')
    const unstructuredBytes = Buffer.alloc(4096)
    for (let index = 0; index < unstructuredBytes.length; index += 1) unstructuredBytes[index] = (index * 29 + 7) & 0xff
    writeFileSync(unstructured, unstructuredBytes)
    const unstructuredProbe = runProbe(['--probe', unstructured])
    assert.equal(unstructuredProbe.status, 1, unstructuredProbe.stderr)
    assert.match(unstructuredProbe.stderr, /invalid packed image/)
    assert.doesNotMatch(unstructuredProbe.stderr, /\bbare\b/)
    const shortText = tempPath('short-text.bin')
    writeFileSync(shortText, Buffer.from('a small unstructured runtime\n'))
    assert.equal(runProbe(['--probe', shortText]).status, 1)

    // Extraction of a bare image uses the same dedicated exit code and
    // creates no cache directory.
    const bareBase = tempPath('cache-bare')
    const bareExtract = runProbe([bareElf, bareBase])
    assert.equal(bareExtract.status, 3, bareExtract.stderr)
    assert.equal(bareExtract.stdout, '')
    assert.ok(!existsSync(bareBase), 'bare extraction must not create a cache')

    const missing = runProbe(['--probe', tempPath('does-not-exist.packed')])
    assert.equal(missing.status, 1)
    assert.match(missing.stderr, /invalid packed image/)

    const variants = [
      ['footer-hash', (b) => { b[footer.footerStart + 216] ^= 0x5a }],
      ['footer-magic-start', (b) => { b[footer.footerStart] ^= 0x01 }],
      ['footer-magic-end', (b) => { b[footer.footerStart + 255] ^= 0x01 }],
      ['footer-both-magics', (b) => { b[footer.footerStart] = 0; b[footer.footerStart + 255] = 0 }],
      ['footer-image-size', (b) => { b[footer.footerStart + 64] ^= 0x01 }],
      ['footer-version', (b) => { b[footer.footerStart + 10] ^= 0x01 }],
      // Entire footer zeroed: every v2 metadata magic disappears while the
      // ELF overlay remains. This must be invalid, never bare.
      ['footer-zero-all', (b) => { b.fill(0, footer.footerStart) }],
      ['manifest-magic-zero', (b) => { b.fill(0, footer.manifestStart, footer.manifestStart + 8) }],
      ['manifest-byte', (b) => { b[footer.manifestStart + 40] ^= 0x01 }],
      ['payload-first-byte', (b) => { b[footer.payloadStart] ^= 0x01 }],
      ['payload-middle-byte', (b) => { b[footer.payloadStart + Math.floor(footer.payloadSize / 2)] ^= 0x01 }],
      ['trailing-byte', (b) => { b[b.length - 1] ^= 0x01 }],
      // ELF header/logical EOF corruption: must be invalid from the carrier
      // structure, not a fallback to bare/unsupported classification.
      ['elf-header-magic', (b) => { b[0] ^= 0xff }],
      ['elf-class32', (b) => { b[4] = 1 }],
      ['elf-big-endian', (b) => { b[5] = 2 }],
      ['elf-ehsize', (b) => { b.writeUInt16LE(63, 52) }],
      ['elf-logical-eof', (b) => { b.writeBigUInt64LE(136n, 96); b.writeBigUInt64LE(136n, 104) }],
      ['elf-segment-oob', (b) => { b.writeBigUInt64LE(0x100000n, 96) }],
    ]
    for (const [label, mutate] of variants) {
      const variant = writeVariant(footer.buf, `corrupt-${label}.packed`, mutate)
      const result = runProbe(['--probe', variant])
      assert.equal(result.status, 1, `${label}: expected invalid, got status=${result.status} stderr=${result.stderr}`)
      assert.equal(result.stdout, '')
      assert.match(result.stderr, /invalid packed image/, `${label}: ${result.stderr}`)
      assert.doesNotMatch(result.stderr, /\bbare\b/, `${label}: corrupt image must not degrade to bare`)
    }
    const truncated = tempPath('corrupt-truncated.packed')
    writeFileSync(truncated, footer.buf.subarray(0, footer.buf.length - 1))
    const truncResult = runProbe(['--probe', truncated])
    assert.equal(truncResult.status, 1, truncResult.stderr)
    assert.match(truncResult.stderr, /invalid packed image/)
    const appended = tempPath('corrupt-appended.packed')
    writeFileSync(appended, Buffer.concat([footer.buf, Buffer.from([0])]))
    assert.equal(runProbe(['--probe', appended]).status, 1)
    // Footer removed entirely (only the last 256 bytes deleted).
    const noFooter = tempPath('corrupt-no-footer.packed')
    writeFileSync(noFooter, footer.buf.subarray(0, footer.footerStart))
    const noFooterResult = runProbe(['--probe', noFooter])
    assert.equal(noFooterResult.status, 1, noFooterResult.stderr)
    assert.match(noFooterResult.stderr, /invalid packed image/)
    assert.doesNotMatch(noFooterResult.stderr, /\bbare\b/)
    // A valid footer at physical EOF whose image_start is not the ELF logical
    // EOF (extra padding inserted between runtime and image).
    const overlayGap = tempPath('corrupt-overlay-gap.packed')
    writeFileSync(overlayGap, Buffer.concat([
      footer.buf.subarray(0, runtimeSize),
      Buffer.alloc(8),
      footer.buf.subarray(runtimeSize),
    ]))
    const gapResult = runProbe(['--probe', overlayGap])
    assert.equal(gapResult.status, 1, gapResult.stderr)
    assert.match(gapResult.stderr, /invalid packed image/)
    assert.doesNotMatch(gapResult.stderr, /\bbare\b/)
    ok('probe distinguishes valid, bare, and invalid; corrupt footer/manifest/payload/truncation and ELF header/logical-EOF/overlay mismatches never degrade to bare')
  }

  // -------------------------------------------------------------------------
  // 1b. Synthetic Mach-O arm64 carrier: the exact v2 image lives in the
  //     __EMOON,__packed section, not at physical EOF. Probe/extract must read
  //     from the section offset; corrupt/duplicate/out-of-bounds sections are
  //     invalid and never bare.
  // -------------------------------------------------------------------------
  {
    const v2Image = footer.buf.subarray(runtimeSize)
    const macho = makeMachOPackedCarrier(v2Image)
    const machoPath = tempPath('carrier-macho-packed')
    writeFileSync(machoPath, macho.buf, { mode: 0o644 })
    assert.ok(macho.total > macho.imageStart + macho.imageSize, 'Mach-O image must not end at physical EOF')
    const machoProbeResult = runProbe(['--probe', machoPath])
    assert.equal(machoProbeResult.status, 0, machoProbeResult.stderr)
    assert.equal(machoProbeResult.stdout.trim(), 'valid')
    const machoBase = tempPath('cache-macho')
    const machoRoot = join(machoBase, 'emoon', 'packed-v2', key)
    const machoExtract = runProbe([machoPath, machoBase])
    assert.equal(machoExtract.status, 0, machoExtract.stderr)
    assert.equal(machoExtract.stdout.trim(), machoRoot)
    verifyExtractedTree(machoRoot, fullFiles, 'Mach-O section extraction')
    const machoWarm = runProbe([machoPath, machoBase])
    assert.equal(machoWarm.status, 0, machoWarm.stderr)
    assert.equal(machoWarm.stdout.trim(), machoRoot)

    const machoVariants = [
      ['flags-zerofill', (b) => { b.writeUInt32LE(1, macho.sectionAt + 64) }],
      ['flags-reserved', (b) => { b.writeUInt32LE(0x01000000, macho.sectionAt + 64) }],
      ['reserved1', (b) => { b.writeUInt32LE(1, macho.sectionAt + 68) }],
      ['duplicate-nsects', (b) => { b.writeUInt32LE(2, macho.emoonCmd + 64) }],
      ['section-out-of-bounds', (b) => { b.writeBigUInt64LE(BigInt(macho.total + 100), macho.sectionAt + 40) }],
      ['section-size-mismatch', (b) => { b.writeBigUInt64LE(BigInt(macho.imageSize + 8), macho.sectionAt + 40) }],
      ['section-offset-moved', (b) => { b.writeUInt32LE(macho.imageStart + 8, macho.sectionAt + 48) }],
      ['missing-packed', (b) => { b.write('__packeX', macho.sectionAt, 'latin1') }],
      ['stray-packed-in-text', (b) => { b.write('__packed', 104, 'latin1') }],
      ['segment-out-of-bounds', (b) => { b.writeBigUInt64LE(BigInt(macho.total + 100), macho.emoonCmd + 48) }],
      ['footer-zero-all', (b) => { b.fill(0, macho.imageStart + macho.imageSize - 256, macho.imageStart + macho.imageSize) }],
      ['manifest-magic-zero', (b) => {
        const manifestAt = macho.imageStart + macho.imageSize - 256 - footer.manifestSize
        b.fill(0, manifestAt, manifestAt + 8)
      }],
      ['payload-byte', (b) => { b[macho.imageStart] ^= 0x01 }],
    ]
    for (const [label, mutate] of machoVariants) {
      const variant = writeVariant(macho.buf, `corrupt-macho-${label}.packed`, mutate)
      const result = runProbe(['--probe', variant])
      assert.equal(result.status, 1, `macho ${label}: expected invalid, got status=${result.status} stderr=${result.stderr}`)
      assert.equal(result.stdout, '')
      assert.match(result.stderr, /invalid packed image/, `${label}: ${result.stderr}`)
      assert.doesNotMatch(result.stderr, /\bbare\b/, `${label}: corrupt Mach-O must not degrade to bare`)
    }
    const machoAppended = tempPath('corrupt-macho-appended.packed')
    writeFileSync(machoAppended, Buffer.concat([macho.buf, Buffer.from([0])]))
    const machoAppendedResult = runProbe(['--probe', machoAppended])
    assert.equal(machoAppendedResult.status, 1, machoAppendedResult.stderr)
    assert.doesNotMatch(machoAppendedResult.stderr, /\bbare\b/)
    ok(`Mach-O arm64 section carrier: valid probe, cold extraction, warm hit, and ${machoVariants.length + 1} corrupt section/duplicate/out-of-bounds/footer/manifest/payload/trailing variants rejected without degrading to bare`)
  }

  // -------------------------------------------------------------------------
  // 2. Cold extraction: contents, executable bits, empty files, Unicode,
  //    permissions, absolute root path.
  // -------------------------------------------------------------------------
  const basicBase = tempPath('cache-basic')
  const expectedRoot = join(basicBase, 'emoon', 'packed-v2', key)
  const basic = runProbe([packed, basicBase])
  assert.equal(basic.status, 0, basic.stderr)
  assert.equal(basic.stderr, '')
  assert.equal(basic.stdout.trim(), expectedRoot)
  assert.ok(basic.stdout.trim().startsWith('/'), 'returned cache root must be absolute')
  verifyExtractedTree(expectedRoot, fullFiles, 'cold extraction')
  for (const dir of [basicBase, join(basicBase, 'emoon'), join(basicBase, 'emoon', 'packed-v2'), expectedRoot]) {
    const st = lstatSync(dir)
    assert.ok(st.isDirectory() && !st.isSymbolicLink(), `${dir} must be a real directory`)
    assert.equal(st.mode & 0o7777, 0o700, `${dir} must be 0700`)
    assert.equal(st.uid, process.geteuid())
  }
  const lockPath = join(basicBase, 'emoon', 'packed-v2', `${key}.lock`)
  const lockStat = lstatSync(lockPath)
  assert.ok(lockStat.isFile() && !lockStat.isSymbolicLink())
  assert.equal(lockStat.mode & 0o7777, 0o600)
  assert.equal(lockStat.nlink, 1)
  assert.deepEqual(listTempNames(basicBase), [])
  ok('cold extraction restores exact tree, modes (exec 0700/regular 0600, dirs 0700), empty files, Unicode and hidden paths')

  // Store-only packed fixture exercises the store codec and its corruption path.
  {
    const smallDistDir = tempPath('dist-small')
    const smallFiles = makeSmallDistribution(smallDistDir)
    const storePacked = packFixture('store', smallDistDir, runtimePath, ['--compression', 'store'])
    const storeFooter = parseFooter(storePacked, runtimeSize)
    const storeBase = tempPath('cache-store')
    const storeRoot = join(storeBase, 'emoon', 'packed-v2', storeFooter.key)
    const storeResult = runProbe([storePacked, storeBase])
    assert.equal(storeResult.status, 0, storeResult.stderr)
    assert.equal(storeResult.stdout.trim(), storeRoot)
    verifyExtractedTree(storeRoot, smallFiles, 'store-only extraction')
    const warm = runProbe([storePacked, storeBase])
    assert.equal(warm.status, 0, warm.stderr)
    assert.equal(warm.stdout.trim(), storeRoot)
    const badStore = writeVariant(storeFooter.buf, 'corrupt-store-payload.packed', (b) => {
      b[storeFooter.payloadStart + 1] ^= 0x01
    })
    const failed = runProbe([badStore, storeBase])
    assert.equal(failed.status, 1, failed.stderr)
    assert.match(failed.stderr, /invalid packed image/)
    // Existing valid cache must not mask the damaged carrier.
    verifyExtractedTree(storeRoot, smallFiles, 'store cache after corrupt carrier')
    ok('store-only payload extraction, warm hit, and corrupt store payload rejected even with a valid cache')
  }

  // Zstd-packed fixture exercises Codec::Zstd extraction through the native
  // libzstd backend, its warm-cache path, and corrupt payload rejection.
  {
    const smallDistDir = tempPath('dist-zstd')
    const smallFiles = makeSmallDistribution(smallDistDir)
    const zstdPacked = packFixture('zstd', smallDistDir, runtimePath, ['--compression', 'zstd'])
    const zstdFooter = parseFooter(zstdPacked, runtimeSize)
    const zstdBase = tempPath('cache-zstd')
    const zstdRoot = join(zstdBase, 'emoon', 'packed-v2', zstdFooter.key)
    const zstdProbe = runProbe(['--probe', zstdPacked])
    assert.equal(zstdProbe.status, 0, zstdProbe.stderr)
    const zstdResult = runProbe([zstdPacked, zstdBase])
    assert.equal(zstdResult.status, 0, zstdResult.stderr)
    assert.equal(zstdResult.stdout.trim(), zstdRoot)
    verifyExtractedTree(zstdRoot, smallFiles, 'zstd extraction')
    const zstdWarm = runProbe([zstdPacked, zstdBase])
    assert.equal(zstdWarm.status, 0, zstdWarm.stderr)
    assert.equal(zstdWarm.stdout.trim(), zstdRoot)
    const badZstd = writeVariant(zstdFooter.buf, 'corrupt-zstd-payload.packed', (b) => {
      b[zstdFooter.payloadStart + 1] ^= 0x01
    })
    const zstdFailed = runProbe([badZstd, zstdBase])
    assert.equal(zstdFailed.status, 1, zstdFailed.stderr)
    assert.match(zstdFailed.stderr, /invalid packed image/)
    verifyExtractedTree(zstdRoot, smallFiles, 'zstd cache after corrupt carrier')
    ok('zstd codec extraction (native libzstd backend), warm hit, and corrupt payload rejected')
  }

  // -------------------------------------------------------------------------
  // 3. Warm hit: same root, no re-extraction, inode/mtime unchanged.
  // -------------------------------------------------------------------------
  {
    const before = snapshotTree(expectedRoot)
    await new Promise((resolveDelay) => setTimeout(resolveDelay, 60))
    const warm = runProbe([packed, basicBase])
    assert.equal(warm.status, 0, warm.stderr)
    assert.equal(warm.stdout.trim(), expectedRoot)
    const after = snapshotTree(expectedRoot)
    assert.deepEqual(after, before, 'warm hit must not rewrite or replace any cached inode/mtime')
    verifyExtractedTree(expectedRoot, fullFiles, 'warm cache')
    assert.deepEqual(listTempNames(basicBase), [])
    ok('warm cache hit returns same absolute root without re-extraction (inode/mtime unchanged)')
  }

  // -------------------------------------------------------------------------
  // 4. Corrupt packed data with fresh and warm caches: reject, no final
  //    partial, valid existing cache not masked.
  // -------------------------------------------------------------------------
  {
    const freshBase = tempPath('cache-corrupt-payload')
    const corruptPayload = writeVariant(footer.buf, 'corrupt-extract-payload.packed', (b) => {
      b[footer.payloadStart + 2] ^= 0x01
    })
    const failed = runProbe([corruptPayload, freshBase])
    assert.equal(failed.status, 1, failed.stderr)
    assert.equal(failed.stdout, '')
    assert.match(failed.stderr, /invalid packed image/)
    assertNoTempOrFinal(freshBase, key, 'corrupt payload cold extraction')

    for (const [label, mutate] of [
      ['footer', (b) => { b[footer.footerStart + 220] ^= 0x01 }],
      ['manifest', (b) => { b[footer.manifestStart + 50] ^= 0x01 }],
    ]) {
      const variant = writeVariant(footer.buf, `corrupt-extract-${label}.packed`, mutate)
      const base = tempPath(`cache-corrupt-${label}`)
      const result = runProbe([variant, base])
      assert.equal(result.status, 1, `${label}: ${result.stderr}`)
      assert.equal(result.stdout, '')
      assert.match(result.stderr, /invalid packed image/)
      assertNoTempOrFinal(base, key, `${label} cold extraction`)
    }

    // With a valid warm cache present, damaged packed bytes still fail and
    // the cache tree is left intact (not silently served).
    const cacheBefore = snapshotTree(expectedRoot)
    for (const [label, mutate] of [
      ['payload', (b) => { b[footer.payloadStart + Math.floor(footer.payloadSize / 3)] ^= 0x02 }],
      ['footer', (b) => { b[footer.footerStart + 218] ^= 0x02 }],
      ['manifest', (b) => { b[footer.manifestStart + 60] ^= 0x02 }],
    ]) {
      const variant = writeVariant(footer.buf, `corrupt-warm-${label}.packed`, mutate)
      const result = runProbe([variant, basicBase])
      assert.equal(result.status, 1, `${label} with warm cache: ${result.stderr}`)
      assert.equal(result.stdout, '')
      assert.match(result.stderr, /invalid packed image/)
    }
    assert.deepEqual(snapshotTree(expectedRoot), cacheBefore, 'damaged carrier must not mutate the valid cache tree')
    ok('corrupt payload/footer/manifest reject with no published partial; damaged carrier is not masked by warm cache')
  }

  // -------------------------------------------------------------------------
  // 5. Planted cache tampering: detect every anomaly and rebuild cleanly.
  // -------------------------------------------------------------------------
  const tamperCases = []
  function addTamper(name, mutate, extraCheck) {
    tamperCases.push({ name, mutate, extraCheck })
  }
  addTamper('content-same-size', (ctx) => {
    writeFileSync(join(ctx.root, 'hello.txt'), Buffer.from('HELLO packed v2\n'))
  })
  addTamper('size-grow', (ctx) => {
    appendFileSync(join(ctx.root, 'hello.txt'), Buffer.from('x'))
  })
  addTamper('size-shrink', (ctx) => {
    writeFileSync(join(ctx.root, 'hello.txt'), Buffer.from('short\n'))
  })
  addTamper('regular-file-mode', (ctx) => {
    chmodSync(join(ctx.root, 'hello.txt'), 0o644)
  })
  addTamper('exec-file-mode', (ctx) => {
    chmodSync(join(ctx.root, 'scripts', 'run.sh'), 0o600)
  })
  addTamper('directory-mode', (ctx) => {
    chmodSync(join(ctx.root, 'nested'), 0o755)
  })
  addTamper('extra-root-file', (ctx) => {
    writeFileSync(join(ctx.root, 'unexpected.txt'), Buffer.from('extra'))
  })
  addTamper('extra-nested-directory', (ctx) => {
    mkdirSync(join(ctx.root, 'unexpected-dir', 'inner'), { recursive: true, mode: 0o700 })
    writeFileSync(join(ctx.root, 'unexpected-dir', 'inner', 'file'), Buffer.from('extra'))
  })
  addTamper('extra-symlink', (ctx) => {
    symlinkSync(ctx.externalDir, join(ctx.root, 'evil-symlink'))
  }, (ctx) => {
    assert.equal(lstatIfExists(join(ctx.root, 'evil-symlink')), null, 'planted extra symlink must be removed during rebuild')
    assert.equal(readSmallFile(join(ctx.externalDir, 'keep.txt')), 'external keep\n')
    assert.deepEqual(readdirSync(ctx.externalDir), ['keep.txt'])
  })
  addTamper('missing-file', (ctx) => {
    unlinkSync(join(ctx.root, 'hello.txt'))
  })
  addTamper('missing-directory', (ctx) => {
    rmSync(join(ctx.root, 'scripts'), { recursive: true, force: true })
  })
  addTamper('file-replaced-by-symlink', (ctx) => {
    rmSync(join(ctx.root, 'hello.txt'))
    const target = join(ctx.externalDir, 'same-content.txt')
    writeFileSync(target, fullFiles.get('hello.txt').data, { mode: 0o600 })
    chmodSync(target, 0o600)
    symlinkSync(target, join(ctx.root, 'hello.txt'))
  }, (ctx) => {
    const cached = lstatSync(join(ctx.root, 'hello.txt'))
    assert.ok(cached.isFile() && !cached.isSymbolicLink(), 'cache entry must be rebuilt as a real file')
    const target = join(ctx.externalDir, 'same-content.txt')
    const targetStat = lstatSync(target)
    assert.ok(targetStat.isFile() && !targetStat.isSymbolicLink())
    assert.equal(targetStat.nlink, 1)
    assert.notEqual(cached.ino, targetStat.ino)
    assert.equal(readSmallFile(target), 'hello packed v2\n')
  })
  addTamper('file-replaced-by-hardlink', (ctx) => {
    rmSync(join(ctx.root, 'hello.txt'))
    const target = join(ctx.externalDir, 'hardlink-copy.txt')
    writeFileSync(target, fullFiles.get('hello.txt').data, { mode: 0o600 })
    chmodSync(target, 0o600)
    linkSync(target, join(ctx.root, 'hello.txt'))
  }, (ctx) => {
    const cached = lstatSync(join(ctx.root, 'hello.txt'))
    assert.ok(cached.isFile() && !cached.isSymbolicLink())
    assert.equal(cached.nlink, 1)
    const target = join(ctx.externalDir, 'hardlink-copy.txt')
    const targetStat = lstatSync(target)
    assert.ok(targetStat.isFile())
    assert.equal(targetStat.nlink, 1, 'external hard-link target must be unlinked, not modified')
    assert.notEqual(cached.ino, targetStat.ino)
    assert.equal(readSmallFile(target), 'hello packed v2\n')
  })
  addTamper('root-mode', (ctx) => {
    chmodSync(ctx.root, 0o755)
  })
  addTamper('root-replaced-by-regular-file', (ctx) => {
    rmSync(ctx.root, { recursive: true, force: true })
    writeFileSync(ctx.root, Buffer.from('not a directory'))
  })
  addTamper('root-replaced-by-symlink', (ctx) => {
    rmSync(ctx.root, { recursive: true, force: true })
    symlinkSync(ctx.externalDir, ctx.root)
  }, (ctx) => {
    const rootStat = lstatSync(ctx.root)
    assert.ok(rootStat.isDirectory() && !rootStat.isSymbolicLink())
    assert.equal(rootStat.mode & 0o7777, 0o700)
    assert.equal(readSmallFile(join(ctx.externalDir, 'keep.txt')), 'external keep\n')
    assert.deepEqual(readdirSync(ctx.externalDir), ['keep.txt'])
  })
  addTamper('nested-dir-replaced-by-regular-file', (ctx) => {
    rmSync(join(ctx.root, 'nested'), { recursive: true, force: true })
    writeFileSync(join(ctx.root, 'nested'), Buffer.from('file where dir expected'))
  })
  for (const tamper of tamperCases) {
    const base = tempPath(`cache-tamper-${tamper.name}`)
    const first = runProbe([packed, base])
    assert.equal(first.status, 0, `${tamper.name}: initial extraction failed: ${first.stderr}`)
    const rootDir = first.stdout.trim()
    assert.equal(rootDir, join(base, 'emoon', 'packed-v2', key))
    const externalDir = mkdirExact(tempPath(`external-${tamper.name}`), 0o700)
    writeFileSync(join(externalDir, 'keep.txt'), 'external keep\n', { mode: 0o600 })
    chmodSync(join(externalDir, 'keep.txt'), 0o600)
    const ctx = { root: rootDir, base, externalDir }
    tamper.mutate(ctx)
    const rebuilt = runProbe([packed, base])
    assert.equal(rebuilt.status, 0, `${tamper.name}: expected rebuild, got: ${rebuilt.stderr}`)
    assert.equal(rebuilt.stdout.trim(), rootDir, `${tamper.name}: rebuilt root must be the same absolute path`)
    verifyExtractedTree(rootDir, fullFiles, `tamper ${tamper.name}`)
    if (tamper.extraCheck) tamper.extraCheck(ctx)
    assert.deepEqual(listTempNames(base), [], `${tamper.name}: no staging leftovers after rebuild`)
  }
  ok(`planted cache anomalies (${tamperCases.length} cases) are detected and rebuilt without following symlinks or touching external targets`)

  // -------------------------------------------------------------------------
  // 6. Cache root / managed directory symlink rejection and lock security.
  // -------------------------------------------------------------------------
  {
    // Symlink in the cache base path itself.
    const realTarget = mkdirExact(tempPath('base-link-target'), 0o700)
    const linkedBase = tempPath('base-link')
    symlinkSync(realTarget, linkedBase)
    const linkedResult = runProbe([packed, linkedBase])
    assert.equal(linkedResult.status, 1, linkedResult.stderr)
    assert.equal(linkedResult.stdout, '')
    assert.match(linkedResult.stderr, /error:.*(cache base|symbolic links)/)
    assert.deepEqual(readdirSync(realTarget), [], 'no cache may be created through a symlinked base')
    assert.ok(lstatSync(linkedBase).isSymbolicLink())

    // A base component that is a regular file is rejected.
    const fileBase = tempPath('base-file')
    writeFileSync(fileBase, 'not a directory')
    assert.equal(runProbe([packed, fileBase]).status, 1)

    // Managed `emoon` directory replaced by a symlink.
    const emoonLinkBase = mkdirExact(tempPath('cache-emoon-link'), 0o700)
    const emoonTarget = mkdirExact(tempPath('emoon-link-target'), 0o700)
    symlinkSync(emoonTarget, join(emoonLinkBase, 'emoon'))
    const emoonLinkResult = runProbe([packed, emoonLinkBase])
    assert.equal(emoonLinkResult.status, 1, emoonLinkResult.stderr)
    assert.match(emoonLinkResult.stderr, /error:/)
    assert.deepEqual(readdirSync(emoonTarget), [], 'managed symlink target must be untouched')
    assert.ok(lstatSync(join(emoonLinkBase, 'emoon')).isSymbolicLink())

    // Managed `packed-v2` directory replaced by a symlink.
    const pvLinkBase = mkdirExact(tempPath('cache-pv-link'), 0o700)
    mkdirExact(join(pvLinkBase, 'emoon'), 0o700)
    const pvTarget = mkdirExact(tempPath('pv-link-target'), 0o700)
    symlinkSync(pvTarget, join(pvLinkBase, 'emoon', 'packed-v2'))
    const pvLinkResult = runProbe([packed, pvLinkBase])
    assert.equal(pvLinkResult.status, 1, pvLinkResult.stderr)
    assert.match(pvLinkResult.stderr, /error:/)
    assert.deepEqual(readdirSync(pvTarget), [], 'managed symlink target must be untouched')
    assert.ok(lstatSync(join(pvLinkBase, 'emoon', 'packed-v2')).isSymbolicLink())

    // Wrong mode on a managed directory fails closed and is not chmod-repaired.
    const wrongModeBase = mkdirExact(tempPath('cache-wrong-mode'), 0o700)
    mkdirExact(join(wrongModeBase, 'emoon'), 0o755)
    const wrongModeResult = runProbe([packed, wrongModeBase])
    assert.equal(wrongModeResult.status, 1, wrongModeResult.stderr)
    assert.match(wrongModeResult.stderr, /exact mode 0700/)
    assert.equal(lstatSync(join(wrongModeBase, 'emoon')).mode & 0o7777, 0o755)
    assert.ok(!existsSync(join(wrongModeBase, 'emoon', 'packed-v2')))
    // After the user fixes the managed directory mode, extraction succeeds.
    chmodSync(join(wrongModeBase, 'emoon'), 0o700)
    const fixedMode = runProbe([packed, wrongModeBase])
    assert.equal(fixedMode.status, 0, fixedMode.stderr)
    verifyExtractedTree(join(wrongModeBase, 'emoon', 'packed-v2', key), fullFiles, 'fixed managed mode')
    ok('cache base/managed directory symlinks and wrong managed modes fail closed without following or repairing')
  }

  {
    // Lock file replaced by symlink: reject and never unlink it.
    const lockSymlinkBase = tempPath('cache-lock-symlink')
    const lockSymlinkPacked = ensurePackedV2(lockSymlinkBase)
    const lockTarget = tempPath('lock-target')
    writeFileSync(lockTarget, 'do not touch\n', { mode: 0o600 })
    const lockLink = join(lockSymlinkPacked, `${key}.lock`)
    symlinkSync(lockTarget, lockLink)
    const result = runProbe([packed, lockSymlinkBase])
    assert.equal(result.status, 1, result.stderr)
    assert.equal(result.stdout, '')
    assert.match(result.stderr, /error:.*lock/)
    assert.ok(lstatSync(lockLink).isSymbolicLink(), 'lock symlink must remain untouched')
    assert.equal(readlinkSync(lockLink), lockTarget)
    assert.equal(readSmallFile(lockTarget), 'do not touch\n')
    assert.ok(!existsSync(join(lockSymlinkPacked, key)))
    assert.deepEqual(listTempNames(lockSymlinkBase), [])

    // Hard-linked lock (nlink=2) is rejected and neither link is unlinked.
    const lockHardBase = tempPath('cache-lock-hardlink')
    const lockHardPacked = ensurePackedV2(lockHardBase)
    const externalLock = tempPath('external-lock-file')
    writeFileSync(externalLock, 'external lock content\n', { mode: 0o600 })
    const hardLock = join(lockHardPacked, `${key}.lock`)
    linkSync(externalLock, hardLock)
    const hardResult = runProbe([packed, lockHardBase])
    assert.equal(hardResult.status, 1, hardResult.stderr)
    assert.match(hardResult.stderr, /error:.*lock/)
    assert.equal(lstatSync(hardLock).nlink, 2)
    assert.equal(lstatSync(externalLock).nlink, 2)
    assert.equal(readSmallFile(externalLock), 'external lock content\n')
    assert.ok(!existsSync(join(lockHardPacked, key)))

    // Non-regular lock (directory) is rejected and stays in place.
    const lockDirBase = tempPath('cache-lock-directory')
    const lockDirPacked = ensurePackedV2(lockDirBase)
    const lockDir = join(lockDirPacked, `${key}.lock`)
    mkdirExact(lockDir, 0o700)
    writeFileSync(join(lockDir, 'keep'), 'keep\n')
    const dirResult = runProbe([packed, lockDirBase])
    assert.equal(dirResult.status, 1, dirResult.stderr)
    assert.match(dirResult.stderr, /error:.*lock/)
    assert.ok(lstatSync(lockDir).isDirectory())
    assert.equal(readSmallFile(join(lockDir, 'keep')), 'keep\n')
    assert.ok(!existsSync(join(lockDirPacked, key)))

    // Existing regular lock with loose mode is hardened to exact 0600 before
    // flock and extraction succeeds (nlink=1, owner=euid).
    const lockModeBase = tempPath('cache-lock-mode')
    const lockModePacked = ensurePackedV2(lockModeBase)
    const looseLock = join(lockModePacked, `${key}.lock`)
    writeFileSync(looseLock, '', { mode: 0o644 })
    chmodSync(looseLock, 0o644)
    const modeResult = runProbe([packed, lockModeBase])
    assert.equal(modeResult.status, 0, modeResult.stderr)
    assert.equal(lstatSync(looseLock).mode & 0o7777, 0o600)
    assert.equal(lstatSync(looseLock).nlink, 1)
    verifyExtractedTree(join(lockModePacked, key), fullFiles, 'hardened lock')
    ok('lock symlink, hard-linked lock and non-regular lock are rejected without unlink; regular lock is hardened to 0600')
  }

  // -------------------------------------------------------------------------
  // 7. Stale staging cleanup: exact same-key grammar only, no symlink follow,
  //    failure aborts publication, interrupted partial staging recovered.
  // -------------------------------------------------------------------------
  {
    const base = tempPath('cache-stale')
    const packedDir = ensurePackedV2(base)
    const externalDir = mkdirExact(tempPath('stale-external'), 0o700)
    writeFileSync(join(externalDir, 'secret.txt'), 'external secret\n', { mode: 0o600 })
    const rand = 'abcdef0123456789abcdef0123456789'
    const staleDirName = `.tmp-${key}-12345-${rand}`
    const staleDir = join(packedDir, staleDirName)
    mkdirExact(staleDir, 0o700)
    mkdirExact(join(staleDir, 'nested'), 0o700)
    writeFileSync(join(staleDir, 'partial.bin'), Buffer.from('partial content'))
    writeFileSync(join(staleDir, 'nested', 'more'), Buffer.from('more'))
    symlinkSync(externalDir, join(staleDir, 'escape-link'))
    symlinkSync(join(externalDir, 'secret.txt'), join(staleDir, 'escape-file'))
    const staleFile = `.tmp-${key}-7-${rand}`
    writeFileSync(join(packedDir, staleFile), Buffer.from('stale regular'))
    const staleLink = `.tmp-${key}-8-${rand}`
    symlinkSync(join(externalDir, 'secret.txt'), join(packedDir, staleLink))
    const otherKey = 'f'.repeat(64)
    const unrelated = [
      [`.tmp-${key}-abc-${rand}`, 'nonnumeric pid'],
      [`.tmp-${key}-0123-${rand}`, 'leading zero pid'],
      [`.tmp-${key}-123-${rand.toUpperCase()}`, 'uppercase random'],
      [`.tmp-${key}-123-${rand.slice(1)}`, 'short random'],
      [`.tmp-${key}-123-${rand}ff`, 'long random'],
      [`.tmp-${key}-123-${rand}.lock`, 'lock suffix'],
      [`.tmp-${otherKey}-123-${rand}`, 'other key'],
      ['keepme', 'unrelated file'],
      [`not-tmp-${key}-123-${rand}`, 'missing dot prefix'],
    ]
    for (const [name, content] of unrelated) {
      writeFileSync(join(packedDir, name), Buffer.from(content), { mode: 0o600 })
    }
    const unrelatedDir = join(packedDir, `.tmp-${otherKey}-999-${rand}`)
    mkdirExact(unrelatedDir, 0o700)
    writeFileSync(join(unrelatedDir, 'keep'), 'keep')
    const result = runProbe([packed, base])
    assert.equal(result.status, 0, result.stderr)
    const rootDir = result.stdout.trim()
    assert.equal(rootDir, join(base, 'emoon', 'packed-v2', key))
    verifyExtractedTree(rootDir, fullFiles, 'after stale cleanup')
    for (const name of [staleDirName, staleFile, staleLink]) {
      assert.ok(!lstatIfExists(join(packedDir, name)), `stale staging ${name} must be removed`)
    }
    for (const [name, content] of unrelated) {
      assert.ok(lstatIfExists(join(packedDir, name)), `unrelated ${name} must be preserved`)
      assert.equal(readSmallFile(join(packedDir, name)), content)
    }
    assert.equal(readSmallFile(join(unrelatedDir, 'keep')), 'keep')
    assert.equal(readSmallFile(join(externalDir, 'secret.txt')), 'external secret\n')
    assert.deepEqual(readdirSync(externalDir), ['secret.txt'])
    assert.ok(!existsSync(join(packedDir, key)) === false)
    ok('stale cleanup removes only exact same-key `.tmp-<key>-<pid>-<random32hex>` entries without following symlinks; unrelated names and external targets survive')

    // A partially written staging directory left by an interrupted process is
    // reclaimed by the next extraction of the same key.
    const interruptedBase = tempPath('cache-interrupted')
    const interruptedPacked = ensurePackedV2(interruptedBase)
    const partialName = `.tmp-${key}-54321-${rand}`
    const partialDir = join(interruptedPacked, partialName)
    mkdirExact(partialDir, 0o700)
    mkdirExact(join(partialDir, 'scripts'), 0o700)
    writeFileSync(join(partialDir, 'hello.txt'), Buffer.from('hello packed')) // truncated
    writeFileSync(join(partialDir, 'scripts', 'run.sh'), Buffer.from('#!/bin/sh\n'), { mode: 0o700 })
    const recovered = runProbe([packed, interruptedBase])
    assert.equal(recovered.status, 0, recovered.stderr)
    assert.ok(!lstatIfExists(partialDir), 'partial staging from interrupted extraction must be reclaimed')
    verifyExtractedTree(recovered.stdout.trim(), fullFiles, 'interrupted recovery')
    assert.deepEqual(listTempNames(interruptedBase), [])
    ok('leftover partial staging from an interrupted extraction is reclaimed before re-extraction')

    // If stale removal fails, extraction aborts before creating/publishing any
    // new final directory (requires a non-root euid so mode 000 blocks open).
    if (process.geteuid() === 0) {
      skip('stale cleanup failure aborts without publish', 'running as root ignores directory mode 000')
    } else {
      const failBase = tempPath('cache-stale-failure')
      const failPacked = ensurePackedV2(failBase)
      const blockedStale = join(failPacked, `.tmp-${key}-777-${rand}`)
      mkdirExact(blockedStale, 0o700)
      const blockedChild = join(blockedStale, 'blocked')
      mkdirExact(blockedChild, 0o700)
      writeFileSync(join(blockedChild, 'file'), 'inside blocked')
      chmodSync(blockedChild, 0o000)
      const failed = runProbe([packed, failBase])
      assert.equal(failed.status, 1, `stale cleanup failure must abort extraction: status=${failed.status} stderr=${failed.stderr}`)
      assert.equal(failed.stdout, '')
      assert.match(failed.stderr, /error:.*stale staging/)
      assert.ok(!existsSync(join(failPacked, key)), 'failed stale cleanup must not publish a final cache')
      assert.ok(lstatIfExists(blockedStale), 'failed stale cleanup leaves the undeletable staging for retry')
      chmodSync(blockedChild, 0o700)
      const retry = runProbe([packed, failBase])
      assert.equal(retry.status, 0, retry.stderr)
      verifyExtractedTree(join(failPacked, key), fullFiles, 'stale failure retry')
      assert.ok(!lstatIfExists(blockedStale))
      ok('stale removal failure aborts before publish; retry after fixing permissions succeeds')
    }
  }

  // -------------------------------------------------------------------------
  // 8. Concurrent first extraction serialized by per-key flock.
  // -------------------------------------------------------------------------
  {
    const base = tempPath('cache-concurrent')
    const expectedConcurrentRoot = join(base, 'emoon', 'packed-v2', key)
    const childCount = 9
    const children = []
    for (let index = 0; index < childCount; index += 1) {
      children.push(new Promise((resolveChild, rejectChild) => {
        const child = spawn(probe, [packed, base], { stdio: ['ignore', 'pipe', 'pipe'] })
        let stdout = ''
        let stderr = ''
        child.stdout.on('data', (chunk) => { stdout += chunk })
        child.stderr.on('data', (chunk) => { stderr += chunk })
        child.on('error', rejectChild)
        child.on('close', (code, signal) => resolveChild({ code, signal, stdout, stderr }))
      }))
    }
    const results = await Promise.all(children)
    for (const [index, result] of results.entries()) {
      assert.equal(result.signal, null, `child ${index} killed by ${result.signal}`)
      assert.equal(result.code, 0, `child ${index} failed: ${result.stderr}`)
      assert.equal(result.stdout.trim(), expectedConcurrentRoot, `child ${index} returned a different root`)
      assert.equal(result.stderr, '')
    }
    verifyExtractedTree(expectedConcurrentRoot, fullFiles, 'concurrent extraction')
    const lockStatConcurrent = lstatSync(join(base, 'emoon', 'packed-v2', `${key}.lock`))
    assert.ok(lockStatConcurrent.isFile() && !lockStatConcurrent.isSymbolicLink())
    assert.equal(lockStatConcurrent.mode & 0o7777, 0o600)
    assert.equal(lockStatConcurrent.nlink, 1)
    assert.deepEqual(listTempNames(base), [])
    assert.deepEqual(readdirSync(join(base, 'emoon', 'packed-v2')).sort(), [key, `${key}.lock`].sort())
    ok(`concurrent first extraction (${childCount} children) serializes on per-key flock and all return the same intact root`)
  }

  // -------------------------------------------------------------------------
  // 9. RLIMIT_FSIZE write failure: no final partial, staging removed, retry
  //    succeeds with the full correct tree.
  // -------------------------------------------------------------------------
  {
    const base = tempPath('cache-rlimit')
    const shell = '/bin/bash'
    if (!existsSync(shell)) {
      skip('RLIMIT_FSIZE disk-full simulation', 'bash is unavailable')
    } else {
      const script = 'ulimit -f 64 || exit 97; exec "$1" "$2" "$3"'
      const limited = spawnSync(shell, ['-c', script, 'bash', probe, packed, base], {
        encoding: 'utf8',
        env: { ...process.env },
      })
      assert.equal(limited.error, undefined, `spawn bash failed: ${limited.error}`)
      assert.equal(limited.signal, null, `probe must ignore SIGXFSZ and report an error, got signal ${limited.signal}`)
      assert.equal(limited.status, 1, `expected RLIMIT failure exit 1, stdout=${limited.stdout} stderr=${limited.stderr}`)
      assert.equal(limited.stdout, '')
      assert.match(limited.stderr, /error:.*(cannot write extracted file|File too large)/, limited.stderr)
      assertNoTempOrFinal(base, key, 'RLIMIT_FSIZE failure')
      // The lock file may exist as a zero-byte regular file; no staging or
      // final directory may survive the failed extraction.
      const retry = runProbe([packed, base])
      assert.equal(retry.status, 0, retry.stderr)
      assert.equal(retry.stdout.trim(), join(base, 'emoon', 'packed-v2', key))
      verifyExtractedTree(retry.stdout.trim(), fullFiles, 'post-RLIMIT retry')
      assert.deepEqual(listTempNames(base), [])
      ok('RLIMIT_FSIZE write failure aborts without publishing a partial final tree, cleans staging, and a retry succeeds')
    }
  }

  // -------------------------------------------------------------------------
  // 10. Environment-selected cache base and rejection of relative/traversal
  //     XDG_CACHE_HOME / HOME values.
  // -------------------------------------------------------------------------
  {
    const xdgBase = tempPath('env-xdg')
    const homeBase = tempPath('env-home')
    const xdgResult = runProbe([packed], envOnly({ XDG_CACHE_HOME: xdgBase, HOME: homeBase }))
    assert.equal(xdgResult.status, 0, xdgResult.stderr)
    assert.equal(xdgResult.stdout.trim(), join(xdgBase, 'emoon', 'packed-v2', key))
    verifyExtractedTree(join(xdgBase, 'emoon', 'packed-v2', key), fullFiles, 'XDG cache base')
    assert.ok(!existsSync(join(homeBase, 'Library', 'Caches')), 'HOME default must not be used when XDG_CACHE_HOME is valid')

    const homeOnly = runProbe([packed], envOnly({ HOME: homeBase }))
    assert.equal(homeOnly.status, 0, homeOnly.stderr)
    const homeSuffix = process.platform === 'darwin' ? ['Library', 'Caches'] : ['.cache']
    const expectedHomeRoot = join(homeBase, ...homeSuffix, 'emoon', 'packed-v2', key)
    assert.equal(homeOnly.stdout.trim(), expectedHomeRoot)
    verifyExtractedTree(expectedHomeRoot, fullFiles, 'HOME default cache base')

    // Empty XDG falls back to HOME default per the platform policy.
    const emptyXdgHome = tempPath('env-empty-xdg-home')
    const emptyXdg = runProbe([packed], envOnly({ XDG_CACHE_HOME: '', HOME: emptyXdgHome }))
    assert.equal(emptyXdg.status, 0, emptyXdg.stderr)
    assert.equal(emptyXdg.stdout.trim(), join(emptyXdgHome, ...homeSuffix, 'emoon', 'packed-v2', key))

    // Valid XDG overrides the platform default on either OS.
    const overrideHome = tempPath('env-override-home')
    const overrideXdg = tempPath('env-override-xdg')
    const override = runProbe([packed], envOnly({ XDG_CACHE_HOME: overrideXdg, HOME: overrideHome }))
    assert.equal(override.status, 0, override.stderr)
    assert.equal(override.stdout.trim(), join(overrideXdg, 'emoon', 'packed-v2', key))
    assert.ok(!existsSync(join(overrideHome, ...homeSuffix)))

    const rejectedEnv = [
      { XDG_CACHE_HOME: 'relative/cache', HOME: tempPath('env-rel-xdg-home') },
      { XDG_CACHE_HOME: './cache', HOME: tempPath('env-dot-xdg-home') },
      { XDG_CACHE_HOME: '/tmp/../escape', HOME: tempPath('env-traversal-xdg-home') },
      { XDG_CACHE_HOME: '/tmp/./cache', HOME: tempPath('env-dotcomp-xdg-home') },
      { HOME: 'relative-home' },
      { HOME: './relative-home' },
      { HOME: '/tmp/../relative-home' },
    ]
    for (const [index, env] of rejectedEnv.entries()) {
      const result = runProbe([packed], envOnly(env))
      assert.equal(result.status, 1, `env case ${index} ${JSON.stringify(env)}: stdout=${result.stdout} stderr=${result.stderr}`)
      assert.equal(result.stdout, '')
      assert.match(result.stderr, /error:.*(absolute path|traversal components)/, `env case ${index}: ${result.stderr}`)
    }
    // No HOME and no XDG_CACHE_HOME is an error, not a fallback to cwd.
    const noEnv = runProbe([packed], envOnly({}))
    assert.equal(noEnv.status, 1, noEnv.stderr)
    assert.match(noEnv.stderr, /neither XDG_CACHE_HOME nor HOME/)
    // Explicit relative cache-base argument is rejected too.
    const relativeArg = runProbe([packed, 'relative/cache-base'])
    assert.equal(relativeArg.status, 1, relativeArg.stderr)
    assert.match(relativeArg.stderr, /absolute path/)
    ok('XDG_CACHE_HOME/HOME cache base selection, XDG override, empty-XDG fallback, and relative/traversal/missing env rejection')
  }

  // -------------------------------------------------------------------------
  // 11. Output stream stays quiet/clean on failures and success root format.
  // -------------------------------------------------------------------------
  {
    const quietBase = tempPath('cache-quiet')
    const quiet = runProbe([packed, quietBase])
    const lines = quiet.stdout.trim().split('\n')
    assert.equal(lines.length, 1, 'success must print exactly one root path line')
    assert.equal(lines[0], realpathSync(quietBase) + `/emoon/packed-v2/${key}`)
    assert.ok(lines[0].startsWith('/'))
    ok('success prints exactly one absolute root path; failures print diagnostics only on stderr')
  }

  console.log(`PASS emoon-unpack v2 acceptance: ${passed} passed, 0 failed, ${skipped.length} skipped`)
  for (const line of skipped) console.log(`  skipped: ${line}`)
} finally {
  // Restore any deliberately unreadable directories before cleanup.
  try {
    const cleanupDirs = () => {
      const failBase = join(root, 'cache-stale-failure', 'emoon', 'packed-v2')
      if (!existsSync(failBase)) return
      for (const name of readdirSync(failBase)) {
        const stale = join(failBase, name)
        try {
          chmodSync(join(stale, 'blocked'), 0o700)
        } catch { /* not present */ }
      }
    }
    cleanupDirs()
  } catch { /* best effort */ }
  rmSync(root, { recursive: true, force: true, maxRetries: 5, retryDelay: 50 })
}

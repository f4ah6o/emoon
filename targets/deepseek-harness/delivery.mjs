#!/usr/bin/env node
/**
 * Repeatable delivery verification CLI for unmodified DeepSeek Harness Desktop
 * packaged with `emoon` into a standalone executable.
 *
 * Modes:
 *   --mode check-baseline   Verify docs/dsh-desktop-baseline.json structure & pins
 *   --mode verify-packed    Verify emoon-pack v1 (EMOONPCK/zstd) or v2 (EMOONPK2)
 *                           footer, manifest, embedded app entries, SHA-256 digests,
 *                           OS deps (ldd), and reject forbidden host runtime deps.
 *                           Fails closed when --binary is missing or invalid.
 *   --mode all              Run check-baseline + verify-packed (fails closed if
 *                           any check is FAIL or NOT_RUN)
 *
 * Options:
 *   --binary <path>         Path to packaged executable (required for verify-packed / all)
 *   --no-require-dsh        Skip checking for resources/app/package.json inside manifest
 *   --report-out <path>     Write JSON report to path
 */

import { createHash } from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { existsSync, readFileSync, statSync, writeFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { parseArgs } from 'node:util'

const REPO_ROOT = resolve(import.meta.dirname, '../..')

const V1_FOOTER_SIZE = 160
const V1_FOOTER_MAGIC = Buffer.from('EMOONPCK', 'ascii')
const V1_MANIFEST_MAGIC = Buffer.from('EMOONMF1', 'ascii')
const ZSTD_FRAME_MAGIC = Buffer.from([0x28, 0xb5, 0x2f, 0xfd])

const V2_FOOTER_SIZE = 256
const V2_FOOTER_MAGIC_START = Buffer.from('EMOONPK2', 'ascii')
const V2_FOOTER_MAGIC_END = Buffer.from('2KPNOOME', 'ascii')
const V2_MANIFEST_MAGIC = Buffer.from('EMANIF02', 'ascii')

const FORBIDDEN_HOST_LIBS = [
  /libnode(\.so|\.)/i,
  /libv8(\.so|\.)/i,
  /libelectron/i,
  /libchromium/i,
  /libwebkit/i,
  /libcef/i,
]

const { values } = parseArgs({
  options: {
    mode: { type: 'string', default: 'check-baseline' },
    binary: { type: 'string', default: '' },
    'no-require-dsh': { type: 'boolean', default: false },
    'report-out': { type: 'string', default: '' },
  },
})

function sha256Hex(buf) {
  return createHash('sha256').update(buf).digest('hex')
}

function sha256Buf(buf) {
  return createHash('sha256').update(buf).digest()
}

function sha256File(filePath) {
  return sha256Hex(readFileSync(filePath))
}

function checkBaseline() {
  const baselinePath = resolve(REPO_ROOT, 'docs/dsh-desktop-baseline.json')
  if (!existsSync(baselinePath)) {
    return { status: 'FAIL', error: `Missing baseline manifest: ${baselinePath}` }
  }
  const data = JSON.parse(readFileSync(baselinePath, 'utf8'))
  const pkgName = data?.pinned?.packageName
  const pkgVer = data?.pinned?.packageVersion
  const builtinsCount = Array.isArray(data?.imports?.nodeBuiltins) ? data.imports.nodeBuiltins.length : 0
  if (!pkgName || !pkgVer || builtinsCount === 0) {
    return { status: 'FAIL', error: 'Baseline JSON missing pinned package metadata or nodeBuiltins' }
  }
  return {
    status: 'PASS',
    path: 'docs/dsh-desktop-baseline.json',
    package: `${pkgName}@${pkgVer}`,
    nodeBuiltinsCount: builtinsCount,
    sha256: sha256File(baselinePath),
  }
}

function parseEmoonPackV1(data) {
  if (data.length < V1_FOOTER_SIZE) {
    return { ok: false, error: `Binary too short for emoon-pack v1 footer (${data.length} < ${V1_FOOTER_SIZE} bytes)` }
  }
  const footer = data.subarray(data.length - V1_FOOTER_SIZE)
  if (!footer.subarray(0, 8).equals(V1_FOOTER_MAGIC)) {
    return { ok: false, error: 'Missing emoon-pack v1 footer magic (EMOONPCK)' }
  }
  const formatVersion = footer.readUInt32LE(8)
  const footerLen = footer.readUInt32LE(12)
  const payloadOffset = footer.readBigUInt64LE(16)
  const payloadSize = footer.readBigUInt64LE(24)
  const manifestOffset = footer.readBigUInt64LE(32)
  const manifestSize = footer.readBigUInt64LE(40)
  const payloadSha = footer.subarray(48, 80)
  const manifestSha = footer.subarray(80, 112)
  const entryCount = footer.readBigUInt64LE(112)
  const flags = footer.readBigUInt64LE(120)
  const footerSha = footer.subarray(128, 160)

  if (formatVersion !== 1) {
    return { ok: false, error: `Invalid v1 format_version: ${formatVersion}` }
  }
  if (footerLen !== V1_FOOTER_SIZE) {
    return { ok: false, error: `Invalid v1 footer_len: ${footerLen}` }
  }
  if (flags !== 0n) {
    return { ok: false, error: `Nonzero v1 footer flags: ${flags}` }
  }
  if (payloadOffset === 0n) {
    return { ok: false, error: 'v1 payload_offset must be nonzero' }
  }
  if (manifestOffset !== payloadOffset + payloadSize) {
    return { ok: false, error: 'v1 manifest_offset inconsistent with payload_offset + payload_length' }
  }
  if (manifestSize === 0n || manifestSize > 134217728n) {
    return { ok: false, error: `Invalid v1 manifest_length: ${manifestSize}` }
  }
  if (manifestOffset + manifestSize + BigInt(V1_FOOTER_SIZE) !== BigInt(data.length)) {
    return { ok: false, error: 'v1 footer geometry does not match file size' }
  }
  if (!sha256Buf(footer.subarray(0, 128)).equals(footerSha)) {
    return { ok: false, error: 'v1 footer SHA-256 mismatch' }
  }

  const payload = data.subarray(Number(payloadOffset), Number(payloadOffset + payloadSize))
  const manifest = data.subarray(Number(manifestOffset), Number(manifestOffset + manifestSize))
  if (!sha256Buf(payload).equals(payloadSha)) {
    return { ok: false, error: 'v1 payload SHA-256 mismatch' }
  }
  if (!sha256Buf(manifest).equals(manifestSha)) {
    return { ok: false, error: 'v1 manifest SHA-256 mismatch' }
  }

  if (manifest.length < 24 || !manifest.subarray(0, 8).equals(V1_MANIFEST_MAGIC)) {
    return { ok: false, error: 'Invalid v1 manifest magic (expected EMOONMF1)' }
  }
  const mver = manifest.readUInt32LE(8)
  const mflags = manifest.readUInt32LE(12)
  const ecount = manifest.readBigUInt64LE(16)
  if (mver !== 1 || mflags !== 0) {
    return { ok: false, error: `Invalid v1 manifest header: ver=${mver} flags=${mflags}` }
  }
  if (ecount !== entryCount) {
    return { ok: false, error: 'v1 manifest/footer entry counts differ' }
  }

  let pos = 24
  let expectedOffset = 0
  const entries = []
  let prevPathBuf = null
  for (let i = 0n; i < ecount; i++) {
    if (pos + 64 > manifest.length) {
      return { ok: false, error: `Truncated v1 manifest entry header at index ${i}` }
    }
    const pathLen = manifest.readUInt32LE(pos)
    const executable = manifest.readUInt32LE(pos + 4)
    const plainSize = manifest.readBigUInt64LE(pos + 8)
    const compOffset = Number(manifest.readBigUInt64LE(pos + 16))
    const compLength = Number(manifest.readBigUInt64LE(pos + 24))
    const plainSha = manifest.subarray(pos + 32, pos + 64).toString('hex')
    pos += 64
    if (pathLen < 1 || pathLen > 4096 || pos + pathLen > manifest.length) {
      return { ok: false, error: `Invalid v1 path_length at index ${i}` }
    }
    if (executable !== 0 && executable !== 1) {
      return { ok: false, error: `Invalid v1 executable flag at index ${i}` }
    }
    const pathBuf = manifest.subarray(pos, pos + pathLen)
    pos += pathLen
    if (prevPathBuf !== null && Buffer.compare(prevPathBuf, pathBuf) >= 0) {
      return { ok: false, error: 'v1 manifest entry paths are not strictly sorted bytewise' }
    }
    prevPathBuf = pathBuf
    if (compOffset !== expectedOffset || compLength < 4 || compOffset + compLength > payload.length) {
      return { ok: false, error: `v1 compressed extent mismatch at index ${i}` }
    }
    if (!payload.subarray(compOffset, compOffset + 4).equals(ZSTD_FRAME_MAGIC)) {
      return { ok: false, error: `v1 compressed extent missing zstd magic at index ${i}` }
    }
    expectedOffset += compLength
    entries.push({
      path: pathBuf.toString('utf8'),
      executable: executable === 1,
      size: Number(plainSize),
      sha256: plainSha,
    })
  }
  if (pos !== manifest.length) {
    return { ok: false, error: `v1 manifest has ${manifest.length - pos} trailing bytes` }
  }
  if (expectedOffset !== payload.length) {
    return { ok: false, error: 'v1 compressed extents do not sum to payload_length' }
  }

  return {
    ok: true,
    formatVersion: 1,
    runtimeBytes: Number(payloadOffset),
    imageSize: data.length - Number(payloadOffset),
    payloadSize: Number(payloadSize),
    manifestSize: Number(manifestSize),
    entryCount: entries.length,
    chunkCount: entries.length,
    payloadSha256: payloadSha.toString('hex'),
    manifestSha256: manifestSha.toString('hex'),
    entries,
  }
}

function parseEmoonPackV2(data) {
  if (data.length < V2_FOOTER_SIZE) {
    return { ok: false, error: `Binary too short for emoon-pack v2 footer (${data.length} < ${V2_FOOTER_SIZE} bytes)` }
  }
  const footer = data.subarray(data.length - V2_FOOTER_SIZE)
  if (!footer.subarray(0, 8).equals(V2_FOOTER_MAGIC_START)) {
    return { ok: false, error: 'Missing emoon-pack v2 footer start magic (EMOONPK2)' }
  }
  if (!footer.subarray(248, 256).equals(V2_FOOTER_MAGIC_END)) {
    return { ok: false, error: 'Missing emoon-pack v2 footer end magic (2KPNOOME)' }
  }
  const footerLen = footer.readUInt16LE(8)
  const formatVersion = footer.readUInt16LE(10)
  const flags = footer.readUInt32LE(12)
  const payloadOffset = footer.readBigUInt64LE(16)
  const payloadSize = footer.readBigUInt64LE(24)
  const manifestOffset = footer.readBigUInt64LE(32)
  const manifestSize = footer.readBigUInt64LE(40)
  const entryCount = footer.readBigUInt64LE(48)
  const chunkCount = footer.readBigUInt64LE(56)
  const imageSize = footer.readBigUInt64LE(64)

  if (footerLen !== V2_FOOTER_SIZE) {
    return { ok: false, error: `Invalid footer_len: ${footerLen} (expected ${V2_FOOTER_SIZE})` }
  }
  if (formatVersion !== 2) {
    return { ok: false, error: `Invalid format_version: ${formatVersion} (expected 2)` }
  }
  if (flags !== 0) {
    return { ok: false, error: `Nonzero footer flags: ${flags}` }
  }
  if (payloadOffset !== 0n) {
    return { ok: false, error: `payload_offset must be 0, got ${payloadOffset}` }
  }
  if (manifestOffset !== payloadOffset + payloadSize) {
    return { ok: false, error: 'manifest_offset inconsistent with payload_offset + payload_size' }
  }
  if (manifestOffset + manifestSize + BigInt(V2_FOOTER_SIZE) !== imageSize) {
    return { ok: false, error: 'image_size inconsistent with manifest_offset + manifest_size + 256' }
  }
  if (imageSize >= BigInt(data.length)) {
    return { ok: false, error: 'image_size >= total file size (missing runtime executable prefix)' }
  }
  const reserved = footer.subarray(136, 216)
  if (!reserved.every(b => b === 0)) {
    return { ok: false, error: 'footer reserved bytes are nonzero' }
  }
  const payloadSha = footer.subarray(72, 104)
  const manifestSha = footer.subarray(104, 136)
  const footerSha = footer.subarray(216, 248)
  if (!sha256Buf(footer.subarray(0, 216)).equals(footerSha)) {
    return { ok: false, error: 'footer SHA-256 mismatch' }
  }

  const imageStart = data.length - Number(imageSize)
  const image = data.subarray(imageStart)
  const payload = image.subarray(Number(payloadOffset), Number(payloadOffset + payloadSize))
  const manifest = image.subarray(Number(manifestOffset), Number(manifestOffset + manifestSize))
  if (!sha256Buf(payload).equals(payloadSha)) {
    return { ok: false, error: 'payload SHA-256 mismatch' }
  }
  if (!sha256Buf(manifest).equals(manifestSha)) {
    return { ok: false, error: 'manifest SHA-256 mismatch' }
  }

  if (manifest.length < 32 || !manifest.subarray(0, 8).equals(V2_MANIFEST_MAGIC)) {
    return { ok: false, error: 'Invalid manifest magic (expected EMANIF02)' }
  }
  const mver = manifest.readUInt16LE(8)
  const mhdr = manifest.readUInt16LE(10)
  const mflags = manifest.readUInt32LE(12)
  const ecount = manifest.readBigUInt64LE(16)
  const ccount = manifest.readBigUInt64LE(24)
  if (mver !== 2 || mhdr !== 32 || mflags !== 0) {
    return { ok: false, error: `Invalid manifest header: ver=${mver} hdr=${mhdr} flags=${mflags}` }
  }
  if (ecount !== entryCount || ccount !== chunkCount) {
    return { ok: false, error: 'Manifest/footer entry or chunk counts differ' }
  }

  let pos = 32
  const entries = []
  let prevPathBuf = null
  for (let i = 0n; i < ecount; i++) {
    if (pos + 4 > manifest.length) return { ok: false, error: 'Truncated manifest entry path_len' }
    const pathLen = manifest.readUInt32LE(pos)
    pos += 4
    if (pathLen < 1 || pathLen > 4096 || pos + pathLen + 60 > manifest.length) {
      return { ok: false, error: `Invalid or truncated manifest entry at index ${i}` }
    }
    const pathBuf = manifest.subarray(pos, pos + pathLen)
    pos += pathLen
    if (prevPathBuf !== null && Buffer.compare(prevPathBuf, pathBuf) >= 0) {
      return { ok: false, error: 'Manifest entry paths are not strictly sorted bytewise' }
    }
    prevPathBuf = pathBuf
    const pathText = pathBuf.toString('utf8')
    const typ = manifest.readUInt8(pos)
    const eflags = manifest.readUInt8(pos + 1)
    const eRes = manifest.readUInt16LE(pos + 2)
    pos += 4
    if (typ !== 1 || (eflags & ~1) !== 0 || eRes !== 0) {
      return { ok: false, error: `Invalid manifest entry metadata for ${pathText}` }
    }
    const size = manifest.readBigUInt64LE(pos)
    pos += 8
    const esha = manifest.subarray(pos, pos + 32).toString('hex')
    pos += 32
    const firstChunk = manifest.readBigUInt64LE(pos)
    const cnt = manifest.readBigUInt64LE(pos + 8)
    pos += 16
    entries.push({ path: pathText, executable: (eflags & 1) !== 0, size: Number(size), sha256: esha, firstChunk: Number(firstChunk), chunkCount: Number(cnt) })
  }

  let expectedOffset = 0
  for (let i = 0n; i < ccount; i++) {
    if (pos + 92 > manifest.length) return { ok: false, error: `Truncated manifest chunk descriptor at index ${i}` }
    const codec = manifest.readUInt8(pos)
    const cflags = manifest.readUInt8(pos + 1)
    const cres = manifest.readUInt16LE(pos + 2)
    pos += 4
    const storedOffset = Number(manifest.readBigUInt64LE(pos))
    const storedLength = Number(manifest.readBigUInt64LE(pos + 8))
    const plaintextLength = manifest.readUInt32LE(pos + 16)
    const cres2 = manifest.readUInt32LE(pos + 20)
    pos += 24
    pos += 64
    if ((codec !== 1 && codec !== 2) || cflags !== 0 || cres !== 0 || cres2 !== 0) {
      return { ok: false, error: `Invalid chunk header at index ${i}` }
    }
    if (storedOffset !== expectedOffset || storedOffset + storedLength > payload.length) {
      return { ok: false, error: `Chunk offset/length mismatch at index ${i}` }
    }
    if (plaintextLength < 1 || plaintextLength > 4194304 || storedLength < 1 || storedLength > 8388608) {
      return { ok: false, error: `Chunk size out of range at index ${i}` }
    }
    expectedOffset += storedLength
  }
  if (pos !== manifest.length) {
    return { ok: false, error: `Manifest has ${manifest.length - pos} trailing bytes` }
  }
  if (expectedOffset !== payload.length) {
    return { ok: false, error: 'Chunk stored lengths do not sum to payload_size' }
  }

  return {
    ok: true,
    formatVersion: 2,
    runtimeBytes: imageStart,
    imageSize: Number(imageSize),
    payloadSize: Number(payloadSize),
    manifestSize: Number(manifestSize),
    entryCount: entries.length,
    chunkCount: Number(ccount),
    payloadSha256: payloadSha.toString('hex'),
    manifestSha256: manifestSha.toString('hex'),
    entries,
  }
}

function parseEmoonPack(data) {
  if (data.length >= V2_FOOTER_SIZE &&
      data.subarray(data.length - V2_FOOTER_SIZE, data.length - V2_FOOTER_SIZE + 8).equals(V2_FOOTER_MAGIC_START)) {
    return parseEmoonPackV2(data)
  }
  if (data.length >= V1_FOOTER_SIZE &&
      data.subarray(data.length - V1_FOOTER_SIZE, data.length - V1_FOOTER_SIZE + 8).equals(V1_FOOTER_MAGIC)) {
    return parseEmoonPackV1(data)
  }
  return { ok: false, error: 'Missing emoon-pack footer magic (expected EMOONPCK v1 or EMOONPK2 v2)' }
}

function verifyPackedBinary(binPath, requireDsh) {
  if (!binPath) {
    return { status: 'FAIL', error: 'No --binary path supplied (verify-packed fails closed)' }
  }
  const abs = resolve(binPath)
  if (!existsSync(abs)) {
    return { status: 'FAIL', error: `Packed binary not found: ${abs}` }
  }
  const st = statSync(abs)
  if (!st.isFile()) {
    return { status: 'FAIL', error: `Packed binary path is not a regular file: ${abs}` }
  }
  const data = readFileSync(abs)
  const bytes = data.length
  const sha256 = sha256Hex(data)

  const pack = parseEmoonPack(data)
  if (!pack.ok) {
    return {
      status: 'FAIL',
      binary: abs,
      bytes,
      sha256,
      error: `emoon-pack validation failed: ${pack.error}`,
    }
  }
  if (pack.entryCount === 0) {
    return {
      status: 'FAIL',
      binary: abs,
      bytes,
      sha256,
      error: 'emoon-pack manifest contains 0 entries',
    }
  }
  if (requireDsh) {
    const hasPackageJson = pack.entries.some(e => e.path === 'resources/app/package.json')
    if (!hasPackageJson) {
      return {
        status: 'FAIL',
        binary: abs,
        bytes,
        sha256,
        entryCount: pack.entryCount,
        error: 'Embedded archive is missing required DSH manifest: resources/app/package.json',
      }
    }
  }

  let sharedLibs = []
  let lddStatus = 'SKIP'
  if (process.platform === 'linux') {
    try {
      const out = execFileSync('ldd', [abs], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] })
      sharedLibs = out.split('\n').map(l => l.trim()).filter(Boolean)
      const forbidden = sharedLibs.filter(line => FORBIDDEN_HOST_LIBS.some(re => re.test(line)))
      if (forbidden.length > 0) {
        return {
          status: 'FAIL',
          binary: abs,
          bytes,
          sha256,
          error: `Forbidden host runtime dependencies detected: ${forbidden.join('; ')}`,
          sharedLibs,
        }
      }
      lddStatus = 'PASS'
    } catch (err) {
      return {
        status: 'FAIL',
        binary: abs,
        bytes,
        sha256,
        error: `ldd failed: ${err?.message || String(err)}`,
      }
    }
  }
  return {
    status: 'PASS',
    binary: abs,
    bytes,
    sha256,
    formatVersion: pack.formatVersion,
    packFormatLabel: pack.formatVersion === 1 ? 'emoon-pack-v1-zstd' : 'emoon-pack-v2',
    runtimeBytes: pack.runtimeBytes,
    imageSize: pack.imageSize,
    payloadSize: pack.payloadSize,
    manifestSize: pack.manifestSize,
    entryCount: pack.entryCount,
    chunkCount: pack.chunkCount,
    payloadSha256: pack.payloadSha256,
    manifestSha256: pack.manifestSha256,
    requireDsh,
    lddStatus,
    sharedLibsCount: sharedLibs.length,
    sharedLibs,
  }
}

const report = {
  schema: 1,
  mode: values.mode,
  generatedAt: new Date().toISOString(),
  platform: `${process.platform}-${process.arch}`,
  nodeVersion: process.version,
  checks: {},
}

let ok = true
if (values.mode === 'check-baseline' || values.mode === 'all') {
  report.checks.baseline = checkBaseline()
  if (report.checks.baseline.status !== 'PASS') ok = false
}
if (values.mode === 'verify-packed' || values.mode === 'all') {
  report.checks.packed = verifyPackedBinary(values.binary, !values['no-require-dsh'])
  if (report.checks.packed.status !== 'PASS') ok = false
}
if (!['check-baseline', 'verify-packed', 'all'].includes(values.mode)) {
  report.checks.error = { status: 'FAIL', error: `Unsupported --mode: ${values.mode}` }
  ok = false
}

report.status = ok ? 'PASS' : 'FAIL'
const output = JSON.stringify(report, null, 2)
if (values['report-out']) {
  writeFileSync(resolve(values['report-out']), output + '\n')
}
console.log(output)
process.exitCode = ok ? 0 : 1

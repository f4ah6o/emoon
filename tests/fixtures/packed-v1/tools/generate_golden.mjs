// Independent Packed Format v1 golden generator (Node v26 builtin zlib zstd,
// node:crypto SHA-256, manual little-endian layout from native/packed/FORMAT.md).
// Usage: node tests/fixtures/packed-v1/tools/generate_golden.mjs > golden.json
// The output is deterministic; the zstd frames come from Node's bundled
// libzstd (1.6.x), independent from the libzstd 1.5.7 archive used by the
// MoonBit backend under test.
import { createHash } from 'node:crypto'
import zlib from 'node:zlib'

const sha256 = data => createHash('sha256').update(data).digest()
const u32 = n => { const b = Buffer.alloc(4); b.writeUInt32LE(n >>> 0); return b }
const u64 = n => { const b = Buffer.alloc(8); b.writeBigUInt64LE(BigInt(n)); return b }

// Structurally valid minimal ELF64 little-endian runtime (128 bytes); it is
// the same geometry as packed/extractor's test_runtime_elf fixture and is
// accepted by the strict ELF64 parser (header + one PT_LOAD, no sections).
export function minimalElfRuntime() {
  const b = Buffer.alloc(128)
  Buffer.from([0x7f, 0x45, 0x4c, 0x46, 2, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0]).copy(b, 0)
  b.writeUInt16LE(2, 16)          // ET_EXEC
  b.writeUInt16LE(62, 18)         // EM_X86_64
  b.writeUInt32LE(1, 20)          // EV_CURRENT
  b.writeBigUInt64LE(64n, 32)     // e_phoff
  b.writeUInt16LE(64, 52)         // e_ehsize
  b.writeUInt16LE(56, 54)         // e_phentsize
  b.writeUInt16LE(1, 56)          // e_phnum
  b.writeUInt32LE(1, 64)          // PT_LOAD
  b.writeUInt32LE(5, 68)          // R|X
  b.writeBigUInt64LE(0n, 72)      // p_offset
  b.writeBigUInt64LE(0x400000n, 80)// p_vaddr
  b.writeBigUInt64LE(128n, 96)    // p_filesz
  b.writeBigUInt64LE(128n, 104)   // p_memsz
  b.writeBigUInt64LE(0x1000n, 112)// p_align
  return b
}

export function zstdFrame(plain, level, checksum = true) {
  return zlib.zstdCompressSync(plain, {
    params: {
      [zlib.constants.ZSTD_c_compressionLevel]: level,
      [zlib.constants.ZSTD_c_checksumFlag]: checksum ? 1 : 0,
    },
  })
}

function buildManifest(entries) {
  const header = Buffer.concat([Buffer.from('EMOONMF1', 'ascii'), u32(1), u32(0), u64(entries.length)])
  const records = []
  for (const entry of entries) {
    records.push(Buffer.concat([
      u32(entry.path.length), u32(entry.executable ? 1 : 0), u64(entry.size),
      u64(entry.compressed_offset), u64(entry.compressed_length),
      entry.sha256, entry.path,
    ]))
  }
  return Buffer.concat([header, ...records])
}

export function buildV1Container({ runtime, files, level = 6, frameTransform }) {
  // files: [{ path: Buffer, data: Buffer, executable?: boolean }]
  const entries = files.map(f => ({
    path: Buffer.isBuffer(f.path) ? f.path : Buffer.from(f.path, 'utf8'),
    data: Buffer.from(f.data), executable: !!f.executable,
  }))
  entries.sort((a, b) => Buffer.compare(a.path, b.path))
  let offset = 0
  const frames = []
  for (const entry of entries) {
    let frame = zstdFrame(entry.data, level)
    if (frameTransform) frame = frameTransform(frame, entry)
    entry.sha256 = sha256(entry.data)
    entry.size = entry.data.length
    entry.compressed_offset = offset
    entry.compressed_length = frame.length
    offset += frame.length
    frames.push(frame)
  }
  const payload = Buffer.concat(frames)
  const manifest = buildManifest(entries)
  const payloadOffset = runtime.length
  const manifestOffset = payloadOffset + payload.length
  const footer = Buffer.alloc(160)
  footer.write('EMOONPCK', 0, 'ascii')
  footer.writeUInt32LE(1, 8)
  footer.writeUInt32LE(160, 12)
  footer.writeBigUInt64LE(BigInt(payloadOffset), 16)
  footer.writeBigUInt64LE(BigInt(payload.length), 24)
  footer.writeBigUInt64LE(BigInt(manifestOffset), 32)
  footer.writeBigUInt64LE(BigInt(manifest.length), 40)
  sha256(payload).copy(footer, 48)
  sha256(manifest).copy(footer, 80)
  footer.writeBigUInt64LE(BigInt(entries.length), 112)
  footer.writeBigUInt64LE(0n, 120)
  sha256(footer.subarray(0, 128)).copy(footer, 128)
  const container = Buffer.concat([runtime, payload, manifest, footer])
  return { container, runtime, payload, manifest, footer, entries }
}

const goldenFiles = [
  { path: 'bin/run', data: Buffer.from([0, 1, 2, 3, 0x7f, 0x80, 0xfe, 0xff]), executable: true },
  { path: 'empty.txt', data: Buffer.alloc(0) },
  { path: 'hello.txt', data: Buffer.from('hello legacy v1\n', 'utf8') },
  // Raw non-UTF-8 path byte 0x80 is valid in v1 (no UTF-8 policy).
  { path: Buffer.concat([Buffer.from('raw-', 'ascii'), Buffer.from([0x80]), Buffer.from('.bin', 'ascii')]), data: Buffer.from('raw bytes\n', 'utf8') },
]
const built = buildV1Container({ runtime: minimalElfRuntime(), files: goldenFiles, level: 6 })
const summary = {
  generator: 'Node builtin zlib zstd + node:crypto SHA-256 (independent reference)',
  zstdReference: process.versions.zstd,
  containerSha256: sha256(built.container).toString('hex'),
  runtimeSize: built.runtime.length,
  payloadSize: built.payload.length,
  manifestSize: built.manifest.length,
  footerHex: built.footer.toString('hex'),
  manifestHex: built.manifest.toString('hex'),
  payloadHex: built.payload.toString('hex'),
  containerHex: built.container.toString('hex'),
  entries: built.entries.map(e => ({
    pathHex: e.path.toString('hex'), size: e.size, executable: e.executable,
    compressedOffset: e.compressed_offset, compressedLength: e.compressed_length,
  })),
}
if (process.argv[1] && process.argv[1].endsWith('generate_golden.mjs')) {
  console.log(JSON.stringify(summary, null, 2))
}

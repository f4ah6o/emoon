#!/usr/bin/env node
// Reproducible synthetic microbenchmark for the macOS arm64 Pure MoonBit
// packed-distribution tools (emoon-pack / emoon-unpack-probe).
//
// It builds two deterministic synthetic distributions in a disposable working
// directory:
//   small-files  many small mixed text/binary files (< chunk size)
//   large-files  several multi-megabyte compressible / incompressible / mixed files
// then packs each with store, deflate (level 6) and zstd (level 3), measures
// wall-clock pack time and maximum RSS through /usr/bin/time -l, inspects the
// v2 footer for image/payload geometry, and measures probe verification plus
// cold/warm extraction into a fresh disposable cache.
//
// The 128-byte synthetic ELF64 prefix is only a structurally valid v2 carrier
// for the pure MoonBit probe/extractor on macOS. It is NOT a runnable Linux
// binary and these numbers are NOT a DSH-scale or Linux differential result.
// All values are single-run reference measurements on the recorded host.
import { spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import {
  accessSync, chmodSync, closeSync, constants, existsSync, fstatSync, lstatSync,
  mkdirSync, mkdtempSync, openSync, readFileSync, readdirSync, readSync, realpathSync, rmSync,
  statSync, writeFileSync,
} from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const here = path.dirname(fileURLToPath(import.meta.url))
const repo = path.resolve(here, '..')
const MIB = 1024 * 1024

function usage() {
  console.log(`Usage: node scripts/bench_macos_packed.mjs [options]

Options:
  --packer FILE        emoon-pack executable
                       (default: _build/native/release/build/cmd/emoon_pack/emoon_pack.exe)
  --probe FILE         emoon-unpack-probe executable
                       (default: _build/native/release/build/cmd/emoon_unpack_probe/emoon_unpack_probe.exe)
  --out FILE           write the full JSON result to FILE
  --work-dir DIR       parent directory for generated data and outputs
                       (default: a fresh directory under the system temp dir)
  --keep-work          keep the generated distribution, images and caches
  --small-files N      number of small files (default: 3000)
  --small-bytes N      size of each small file in bytes (default: 4096)
  --large-files N      number of large files (default: 3)
  --large-bytes N      size of each large file in bytes (default: 8388608)
  --verify-runs N      repeated --probe verifications per image (default: 3)
  -h, --help           show this help

Codecs measured: store, deflate level 6, zstd level 3.`);
}

function parsePositiveInt(flag, value) {
  if (!/^[0-9]+$/.test(value ?? '')) throw Error(`${flag} needs a positive integer`)
  const parsed = Number(value)
  if (!Number.isSafeInteger(parsed) || parsed < 1) throw Error(`${flag} needs a positive integer`)
  return parsed
}

const options = {
  packer: path.join(repo, '_build/native/release/build/cmd/emoon_pack/emoon_pack.exe'),
  probe: path.join(repo, '_build/native/release/build/cmd/emoon_unpack_probe/emoon_unpack_probe.exe'),
  out: '',
  workDir: '',
  keepWork: false,
  smallFiles: 3000,
  smallBytes: 4096,
  largeFiles: 3,
  largeBytes: 8 * MIB,
  verifyRuns: 3,
}
const argv = process.argv.slice(2)
while (argv.length > 0) {
  const flag = argv.shift()
  switch (flag) {
    case '--packer': options.packer = argv.shift(); break
    case '--probe': options.probe = argv.shift(); break
    case '--out': options.out = argv.shift(); break
    case '--work-dir': options.workDir = argv.shift(); break
    case '--keep-work': options.keepWork = true; break
    case '--small-files': options.smallFiles = parsePositiveInt(flag, argv.shift()); break
    case '--small-bytes': options.smallBytes = parsePositiveInt(flag, argv.shift()); break
    case '--large-files': options.largeFiles = parsePositiveInt(flag, argv.shift()); break
    case '--large-bytes': options.largeBytes = parsePositiveInt(flag, argv.shift()); break
    case '--verify-runs': options.verifyRuns = parsePositiveInt(flag, argv.shift()); break
    case '-h': case '--help': usage(); process.exit(0); break
    default: throw Error(`unknown argument: ${flag}`)
  }
}

if (process.platform !== 'darwin') {
  throw Error('bench_macos_packed.mjs requires macOS (/usr/bin/time -l)')
}
options.packer = path.resolve(options.packer)
options.probe = path.resolve(options.probe)
for (const [name, file] of [['packer', options.packer], ['probe', options.probe]]) {
  accessSync(file, constants.X_OK)
}
if (options.out) options.out = path.resolve(options.out)

const sha256File = file => createHash('sha256').update(readFileSync(file)).digest('hex')
const round = value => Math.round(value * 10) / 10

// --- deterministic synthetic distribution -----------------------------------
function makeRng(seed) {
  let state = seed >>> 0
  return () => {
    state ^= state << 13; state >>>= 0
    state ^= state >>> 17
    state ^= state << 5; state >>>= 0
    return state
  }
}

function randomBuffer(rng, length) {
  const buffer = Buffer.allocUnsafe(length)
  let position = 0
  while (position + 4 <= length) {
    buffer.writeUInt32LE(rng(), position)
    position += 4
  }
  while (position < length) {
    buffer[position] = rng() & 0xff
    position += 1
  }
  return buffer
}

const WORDS = ['emoon', 'packed', 'distribution', 'macOS', 'arm64', 'manifest', 'chunk',
  'sha256', 'electron', 'runtime', 'workspace', 'protocol', 'stream', 'cache', 'render', 'window']
function textBuffer(seed, length) {
  const buffer = Buffer.allocUnsafe(length)
  let position = 0
  let state = seed >>> 0
  while (position < length) {
    state = (Math.imul(state, 1664525) + 1013904223) >>> 0
    const line = `{"id":${state},"scope":"${WORDS[state % WORDS.length]}","kind":"${WORDS[(state >>> 8) % WORDS.length]}","active":${(state & 1) === 0},"note":"emoon synthetic packed benchmark record ${state.toString(16)}"}\n`
    position += buffer.write(line, position, Math.min(length - position, line.length))
  }
  return buffer
}

const pad = (value, width) => String(value).padStart(width, '0')

function createSmallFiles(root, count, bytes) {
  const rng = makeRng(0x5eed1234)
  let writtenBytes = 0
  for (let index = 0; index < count; index += 1) {
    const group = pad(index % 60, 2)
    const bucket = pad(Math.floor(index / 60) % 10, 2)
    const directory = path.join(root, 'files', `group-${group}`, `bucket-${bucket}`)
    mkdirSync(directory, { recursive: true })
    const kind = index % 5
    const extension = kind === 3 ? 'bin' : kind === 4 ? 'dat' : 'jsonl'
    const file = path.join(directory, `item-${pad(index, 5)}.${extension}`)
    let data
    if (kind === 0 || kind === 1 || kind === 2) {
      data = textBuffer(rng(), bytes)
    } else if (kind === 3) {
      data = randomBuffer(rng, bytes)
    } else {
      data = Buffer.alloc(bytes, 0)
      // Small deterministic header so the zero-filled files are not identical.
      Buffer.from(`zero-file:${index}:`).copy(data, 0)
    }
    writeFileSync(file, data)
    if (index % 250 === 0) chmodSync(file, 0o755)
    writtenBytes += data.length
  }
  return { files: count, bytes: writtenBytes }
}

function createLargeFiles(root, count, bytes) {
  const rng = makeRng(0x1a2b3c4d)
  const directory = path.join(root, 'data')
  mkdirSync(directory, { recursive: true })
  let writtenBytes = 0
  for (let index = 0; index < count; index += 1) {
    const kind = index % 3
    const name = kind === 0 ? `large-text-${pad(index, 2)}.jsonl`
      : kind === 1 ? `large-random-${pad(index, 2)}.bin`
        : `large-mixed-${pad(index, 2)}.bin`
    let data
    if (kind === 0) {
      data = textBuffer(rng(), bytes)
    } else if (kind === 1) {
      data = randomBuffer(rng, bytes)
    } else {
      const half = Math.floor(bytes / 2)
      data = Buffer.concat([textBuffer(rng(), half), randomBuffer(rng, bytes - half)])
    }
    writeFileSync(path.join(directory, name), data)
    writtenBytes += data.length
  }
  return { files: count, bytes: writtenBytes }
}

// Synthetic structurally valid ELF64 runtime used purely as a v2 tail-carrier.
function syntheticElf64Runtime() {
  const elf = Buffer.alloc(128)
  Buffer.from([0x7f, 0x45, 0x4c, 0x46, 2, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0]).copy(elf, 0)
  elf.writeUInt16LE(2, 16) // ET_EXEC
  elf.writeUInt16LE(62, 18) // EM_X86_64
  elf.writeUInt32LE(1, 20) // EV_CURRENT
  elf.writeBigUInt64LE(64n, 32) // e_phoff
  elf.writeUInt16LE(64, 52) // e_ehsize
  elf.writeUInt16LE(56, 54) // e_phentsize
  elf.writeUInt16LE(1, 56) // e_phnum
  elf.writeUInt16LE(0, 58)
  elf.writeUInt16LE(0, 60)
  elf.writeUInt16LE(0, 62)
  elf.writeUInt32LE(1, 64) // PT_LOAD
  elf.writeUInt32LE(5, 68) // R|X
  elf.writeBigUInt64LE(0n, 72)
  elf.writeBigUInt64LE(0x400000n, 80)
  elf.writeBigUInt64LE(128n, 96)
  elf.writeBigUInt64LE(128n, 104)
  elf.writeBigUInt64LE(0x1000n, 112)
  return elf
}

// --- measurement helpers ----------------------------------------------------
function runTimed(command, args, options = {}) {
  const started = performance.now()
  const result = spawnSync('/usr/bin/time', ['-l', command, ...args], {
    encoding: 'utf8',
    timeout: 30 * 60 * 1000,
    killSignal: 'SIGKILL',
    maxBuffer: 64 * 1024 * 1024,
    ...options,
  })
  const wallMs = performance.now() - started
  const stderr = result.stderr ?? ''
  const rssMatch = /(\d+)\s+maximum resident set size/.exec(stderr)
  const maxRssBytes = rssMatch ? Number(rssMatch[1]) : null
  if (result.error) throw result.error
  if (result.status !== 0) {
    const lines = stderr.split('\n').filter(Boolean)
    // /usr/bin/time -l appends indented numeric resource statistics after the
    // child's own stderr; keep the child's diagnostic lines and the stats tail.
    const childLines = lines.filter(line => !/^\s*\d+\s+/.test(line)).slice(-20)
    const statsTail = lines.slice(-12)
    const diagnostic = [...new Set([...childLines, ...statsTail])].join('\n')
    throw Error(`${path.basename(command)} ${args.join(' ')} failed (status ${result.status}, signal ${result.signal})\n${diagnostic}`)
  }
  return {
    stdout: result.stdout ?? '',
    wallMs: round(wallMs),
    maxRssBytes,
  }
}

function treeStats(root) {
  let files = 0
  let directories = 0
  let bytes = 0
  const stack = [root]
  while (stack.length > 0) {
    const current = stack.pop()
    const stat = lstatSync(current)
    if (stat.isDirectory()) {
      directories += 1
      for (const name of readdirSync(current)) stack.push(path.join(current, name))
    } else if (stat.isFile()) {
      files += 1
      bytes += stat.size
    } else {
      throw Error(`unexpected non-regular entry in extracted tree: ${current}`)
    }
  }
  return { files, directories, bytes }
}

function footerGeometry(packed, runtimeSize) {
  const size = statSync(packed).size
  const fd = openSync(packed, 'r')
  try {
    if (fstatSync(fd).size !== size) throw Error('packed file changed while reading footer')
    const footer = Buffer.alloc(256)
    const read = readSync(fd, footer, 0, 256, size - 256)
    if (read !== 256) throw Error('could not read v2 footer')
    if (footer.subarray(0, 8).toString('latin1') !== 'EMOONPK2') throw Error('v2 footer magic mismatch')
    const footerLength = footer.readUInt16LE(8)
    const formatVersion = footer.readUInt16LE(10)
    const payloadSize = Number(footer.readBigUInt64LE(24))
    const entryCount = Number(footer.readBigUInt64LE(48))
    const chunkCount = Number(footer.readBigUInt64LE(56))
    const imageSize = Number(footer.readBigUInt64LE(64))
    if (footerLength !== 256 || formatVersion !== 2) throw Error('unexpected v2 footer header')
    if (size !== runtimeSize + imageSize) throw Error(`image_size ${imageSize} != packed ${size} - runtime ${runtimeSize}`)
    return { packedBytes: size, imageBytes: imageSize, payloadBytes: payloadSize, entryCount, chunkCount }
  } finally {
    closeSync(fd)
  }
}

function median(values) {
  const sorted = [...values].sort((a, b) => a - b)
  const middle = Math.floor(sorted.length / 2)
  return sorted.length % 2 === 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
}

// --- run ---------------------------------------------------------------------
const workParent = options.workDir ? path.resolve(options.workDir) : os.tmpdir()
mkdirSync(workParent, { recursive: true })
// Canonicalize the parent: on macOS os.tmpdir() is /var/folders/... (a symlink
// to /private/var/...), and the strict extractor rejects symlinked cache-base
// components by design.
const workDir = mkdtempSync(path.join(realpathSync(workParent), 'emoon-bench-packed-'))
const results = []
const levels = { store: null, deflate: 6, zstd: 3 }

let payload
try {
  const runtimePath = path.join(workDir, 'synthetic-elf64-runtime')
  const runtimeBytes = syntheticElf64Runtime()
  writeFileSync(runtimePath, runtimeBytes)
  const scenarios = [
    {
      name: 'small-files',
      description: `${options.smallFiles} x ${options.smallBytes}-byte mixed text/random/zero files in nested directories`,
      root: path.join(workDir, 'dist-small'),
      stats: null,
    },
    {
      name: 'large-files',
      description: `${options.largeFiles} x ${options.largeBytes}-byte files cycling compressible text, incompressible random and mixed content`,
      root: path.join(workDir, 'dist-large'),
      stats: null,
    },
  ]
  console.log(`generating synthetic distributions in ${workDir}`)
  scenarios[0].stats = createSmallFiles(scenarios[0].root, options.smallFiles, options.smallBytes)
  scenarios[1].stats = createLargeFiles(scenarios[1].root, options.largeFiles, options.largeBytes)

  for (const scenario of scenarios) {
    for (const codec of ['store', 'deflate', 'zstd']) {
      const level = levels[codec]
      const packed = path.join(workDir, `${scenario.name}-${codec}.packed`)
      const packArgs = ['--runtime', runtimePath, '--dir', scenario.root, '--out', packed, '--compression', codec]
      if (level !== null) packArgs.push('--level', String(level))
      const packedRun = runTimed(options.packer, packArgs)
      const geometry = footerGeometry(packed, runtimeBytes.length)
      if (geometry.entryCount !== scenario.stats.files) {
        throw Error(`${scenario.name}/${codec}: entry count ${geometry.entryCount} != source files ${scenario.stats.files}`)
      }

      const verifyRunsMs = []
      let verifyRssBytes = null
      for (let index = 0; index < options.verifyRuns; index += 1) {
        const verifyRun = runTimed(options.probe, ['--probe', packed])
        if (verifyRun.stdout.trim() !== 'valid') {
          throw Error(`${scenario.name}/${codec}: probe verification did not print valid: ${JSON.stringify(verifyRun.stdout)}`)
        }
        verifyRunsMs.push(verifyRun.wallMs)
        verifyRssBytes = verifyRun.maxRssBytes
      }

      const cacheBase = path.join(workDir, 'cache', `${scenario.name}-${codec}`)
      const cold = runTimed(options.probe, [packed, cacheBase])
      const coldRoot = cold.stdout.trim()
      if (!path.isAbsolute(coldRoot) || !existsSync(coldRoot)) {
        throw Error(`${scenario.name}/${codec}: cold extraction did not return an existing absolute root: ${JSON.stringify(coldRoot)}`)
      }
      const coldStats = treeStats(coldRoot)
      if (coldStats.files !== scenario.stats.files || coldStats.bytes !== scenario.stats.bytes) {
        throw Error(`${scenario.name}/${codec}: extracted tree mismatch ${JSON.stringify(coldStats)} != ${JSON.stringify(scenario.stats)}`)
      }
      const rootBeforeWarm = lstatSync(coldRoot)
      const sampleFile = (() => {
        let dir = coldRoot
        for (;;) {
          const entries = readdirSync(dir, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name))
          const directory = entries.find(entry => entry.isDirectory())
          if (directory) { dir = path.join(dir, directory.name); continue }
          const file = entries.find(entry => entry.isFile())
          if (!file) throw Error('extracted tree contains no regular file')
          return path.join(dir, file.name)
        }
      })()
      const sampleBeforeWarm = statSync(sampleFile)
      const warm = runTimed(options.probe, [packed, cacheBase])
      const warmRoot = warm.stdout.trim()
      const rootAfterWarm = lstatSync(coldRoot)
      const sampleAfterWarm = statSync(sampleFile)
      const warmChecks = {
        same_root: warmRoot === coldRoot,
        root_inode_unchanged: rootBeforeWarm.ino === rootAfterWarm.ino,
        root_mtime_unchanged: rootBeforeWarm.mtimeMs === rootAfterWarm.mtimeMs,
        sample_inode_unchanged: sampleBeforeWarm.ino === sampleAfterWarm.ino,
        sample_mtime_unchanged: sampleBeforeWarm.mtimeMs === sampleAfterWarm.mtimeMs,
      }
      if (Object.values(warmChecks).some(value => !value)) {
        throw Error(`${scenario.name}/${codec}: warm extraction changed the cache: ${JSON.stringify(warmChecks)}`)
      }

      const row = {
        scenario: scenario.name,
        description: scenario.description,
        codec,
        level,
        files: scenario.stats.files,
        plaintext_bytes: scenario.stats.bytes,
        packed_bytes: geometry.packedBytes,
        runtime_prefix_bytes: runtimeBytes.length,
        image_bytes: geometry.imageBytes,
        payload_bytes: geometry.payloadBytes,
        entry_count: geometry.entryCount,
        chunk_count: geometry.chunkCount,
        image_vs_plaintext: geometry.imageBytes / scenario.stats.bytes,
        packed_vs_plaintext: geometry.packedBytes / scenario.stats.bytes,
        pack: { wall_ms: packedRun.wallMs, max_rss_bytes: packedRun.maxRssBytes },
        probe_verify: {
          runs_ms: verifyRunsMs,
          median_ms: round(median(verifyRunsMs)),
          min_ms: Math.min(...verifyRunsMs),
          max_rss_bytes: verifyRssBytes,
        },
        extract_cold: {
          wall_ms: cold.wallMs,
          max_rss_bytes: cold.maxRssBytes,
          files: coldStats.files,
          directories: coldStats.directories,
          bytes: coldStats.bytes,
        },
        extract_warm: {
          wall_ms: warm.wallMs,
          max_rss_bytes: warm.maxRssBytes,
          ...warmChecks,
        },
      }
      results.push(row)
      console.log(`${scenario.name}/${codec}${level === null ? '' : `@${level}`}: packed ${geometry.packedBytes} bytes, pack ${row.pack.wall_ms} ms, verify ${row.probe_verify.median_ms} ms, cold ${row.extract_cold.wall_ms} ms, warm ${row.extract_warm.wall_ms} ms`)
    }
  }

  payload = {
    schema: 'emoon.macos-packed-microbench',
    version: 1,
    generated_at: new Date().toISOString(),
    host: {
      platform: process.platform,
      arch: process.arch,
      os_version: (() => {
        try {
          return spawnSync('/usr/bin/sw_vers', ['-productVersion'], { encoding: 'utf8' }).stdout.trim()
        } catch { return null }
      })(),
      os_build: (() => {
        try {
          return spawnSync('/usr/bin/sw_vers', ['-buildVersion'], { encoding: 'utf8' }).stdout.trim()
        } catch { return null }
      })(),
      cpu_model: os.cpus()[0]?.model ?? null,
      cpu_count: os.cpus().length,
      total_memory_bytes: os.totalmem(),
    },
    toolchain: {
      node: process.version,
      packer: options.packer,
      packer_sha256: sha256File(options.packer),
      probe: options.probe,
      probe_sha256: sha256File(options.probe),
    },
    methodology: {
      synthetic_distributions: true,
      carrier: 'synthetic 128-byte ELF64 runtime prefix + tail-appended v2 image; pure MoonBit probe/extractor only, not executed as a Linux binary',
      codecs: levels,
      pack: 'one emoon-pack run per scenario/codec; wall clock is Node performance.now() around spawnSync of /usr/bin/time -l (includes process startup)',
      max_rss: '/usr/bin/time -l "maximum resident set size" in bytes for the measured child process',
      probe_verify: `emoon-unpack-probe --probe <packed> repeated ${options.verifyRuns} times; median/min of wall-clock ms reported`,
      extraction: 'emoon-unpack-probe <packed> <absolute disposable cache base>; first call is cold (publishes cache), second call is warm (must reuse same root without rewriting files); extracted file count/bytes verified against the source',
      caveat: 'single-run reference measurements on the recorded host, not DSH-scale end-to-end figures; no confidence intervals',
    },
    results,
  }
} finally {
  if (!options.keepWork) rmSync(workDir, { recursive: true, force: true })
}

payload.work_dir = { path: workDir, kept: options.keepWork, removed_after_run: !existsSync(workDir) }

if (options.out) {
  mkdirSync(path.dirname(options.out), { recursive: true })
  writeFileSync(options.out, `${JSON.stringify(payload, null, 2)}\n`)
}

const header = ['scenario', 'codec', 'level', 'files', 'plain MiB', 'image MiB', 'ratio', 'pack ms', 'RSS MiB', 'verify ms', 'cold ms', 'warm ms']
const widths = [12, 8, 5, 6, 9, 9, 7, 8, 8, 9, 8, 8]
const formatRow = cells => cells.map((cell, index) => String(cell).padEnd(widths[index])).join('  ').trimEnd()
console.log('')
console.log(formatRow(header))
for (const row of results) {
  console.log(formatRow([
    row.scenario, row.codec, row.level ?? '-', row.files,
    (row.plaintext_bytes / MIB).toFixed(2), (row.image_bytes / MIB).toFixed(2),
    `${(row.image_vs_plaintext * 100).toFixed(1)}%`,
    row.pack.wall_ms, row.pack.max_rss_bytes === null ? 'n/a' : (row.pack.max_rss_bytes / MIB).toFixed(1),
    row.probe_verify.median_ms, row.extract_cold.wall_ms, row.extract_warm.wall_ms,
  ]))
}
console.log('')
console.log('ratios are image bytes / plaintext bytes (lower is smaller); RSS and probe times are single host reference values')
console.log(`host: ${payload.host.cpu_model} (${payload.host.cpu_count} CPUs), macOS ${payload.host.os_version} ${payload.host.arch}, Node ${process.version}`)
if (options.out) console.log(`json: ${options.out}`)
console.log(`work dir: ${workDir} (${payload.work_dir.removed_after_run ? 'removed' : 'kept'})`)

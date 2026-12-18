#!/usr/bin/env node
// Pack a distribution into a v2 image and relink an emoon Mach-O runtime with
// that image in __EMOON,__packed, then ad-hoc sign, verify, and atomically
// publish. Usage:
//   node scripts/pack_macos_relink.mjs --plan <build>/relink/plan.json \
//     --dir <distribution> --out <executable>
// Options:
//   --compression deflate|store  default deflate
//   --level <0-9>                default 6
//   --emoon-pack <path>          emoon-pack binary (default _build/native/...)
//   --emoon-unpack-probe <path>  optional strict MoonBit probe to verify output
//   --verify-input-hashes        re-hash plan inputs before linking
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { spawnSync } from 'node:child_process'

const here = path.dirname(fileURLToPath(import.meta.url))
const repoRoot = path.resolve(here, '..')
let activeTempDir = null

function cleanupActiveTempDir() {
  if (activeTempDir) {
    try {
      fs.rmSync(activeTempDir, { recursive: true, force: true })
    } catch {}
    activeTempDir = null
  }
}

for (const signal of ['SIGINT', 'SIGTERM', 'SIGHUP']) {
  process.once(signal, () => {
    cleanupActiveTempDir()
    process.exit(signal === 'SIGINT' ? 130 : 143)
  })
}

class RelinkError extends Error {}

function fail(message) {
  throw new RelinkError(message)
}

function parseOptions(argv) {
  const options = {
    compression: 'deflate',
    level: '6',
    'emoon-pack': path.join(repoRoot, '_build/native/release/build/cmd/emoon_pack/emoon_pack.exe'),
    'emoon-unpack-probe': '',
    'verify-input-hashes': false,
  }
  for (let index = 0; index < argv.length; index += 1) {
    const flag = argv[index]
    if (flag === '--verify-input-hashes') {
      options['verify-input-hashes'] = true
      continue
    }
    if (!['--plan', '--dir', '--out', '--compression', '--level', '--emoon-pack', '--emoon-unpack-probe'].includes(flag)) {
      fail(`unknown argument: ${flag}`)
    }
    if (index + 1 >= argv.length) fail(`missing value for ${flag}`)
    options[flag.slice(2)] = argv[++index]
  }
  for (const required of ['plan', 'dir', 'out']) {
    if (!options[required]) fail(`missing --${required}`)
  }
  if (!['deflate', 'store'].includes(options.compression)) fail('--compression must be deflate or store')
  if (!/^[0-9]+$/.test(options.level) || Number(options.level) > 9) fail('--level must be an integer 0-9 for deflate')
  return options
}

function quoteArg(arg) {
  return /^[A-Za-z0-9_./:=+,-]+$/.test(arg) ? arg : `'${arg.replaceAll("'", "'\\''")}'`
}

function run(command, args, runOptions = {}) {
  const result = spawnSync(command, args, {
    encoding: 'utf8',
    maxBuffer: 16 * 1024 * 1024,
    ...runOptions,
  })
  if (result.error) fail(`cannot run ${command}: ${result.error.message}`)
  return result
}

function mustRun(command, args, label, runOptions = {}) {
  const result = run(command, args, runOptions)
  if (result.status !== 0) {
    const detail = [result.stderr, result.stdout].filter(Boolean).join('\n').trim()
    fail(`${label} failed (status ${result.status}${result.signal ? `, signal ${result.signal}` : ''})${detail ? `: ${detail}` : ''}`)
  }
  return result
}

function readExact(fd, buffer, offset, position) {
  let done = 0
  while (done < buffer.length) {
    const count = fs.readSync(fd, buffer, done, buffer.length - done, position + done)
    if (count === 0) fail('unexpected EOF while reading Mach-O')
    done += count
  }
}

function readUInt64LE(buffer, offset) {
  return Number(buffer.readBigUInt64LE(offset))
}

function fixedName(buffer, offset) {
  const raw = buffer.subarray(offset, offset + 16)
  const nul = raw.indexOf(0)
  if (nul <= 0) return ''
  return raw.subarray(0, nul).toString('latin1')
}

function parsePayloadSection(executablePath, imagePath) {
  const imageStat = fs.statSync(imagePath)
  if (!imageStat.isFile() || imageStat.size === 0) fail('payload image is empty or not a regular file')
  const imageSize = imageStat.size
  const exeStat = fs.statSync(executablePath)
  if (!exeStat.isFile()) fail('relinked output is not a regular file')
  const fd = fs.openSync(executablePath, 'r')
  try {
    const header = Buffer.alloc(32)
    readExact(fd, header, 0, 0)
    const magic = header.readUInt32LE(0)
    if (magic !== 0xfeedfacf) fail('relinked output is not a thin little-endian 64-bit Mach-O')
    if (header.readUInt32LE(4) !== 0x0100000c) fail('relinked output CPU type is not arm64')
    if (header.readUInt32LE(12) !== 2) fail('relinked output file type is not MH_EXECUTE')
    const ncmds = header.readUInt32LE(16)
    const sizeofcmds = header.readUInt32LE(20)
    if (ncmds === 0 || sizeofcmds > 4 * 1024 * 1024 || 32 + sizeofcmds > exeStat.size) {
      fail('relinked output has invalid load-command geometry')
    }
    const commands = Buffer.alloc(sizeofcmds)
    readExact(fd, commands, 0, 32)
    let cursor = 0
    let emoonSegment = null
    let packedSection = null
    let emoonCount = 0
    let packedCount = 0
    for (let commandIndex = 0; commandIndex < ncmds; commandIndex += 1) {
      if (cursor + 8 > commands.length) fail('truncated Mach-O load command header')
      const cmd = commands.readUInt32LE(cursor)
      const cmdsize = commands.readUInt32LE(cursor + 4)
      if (cmdsize < 8 || (cmdsize & 7) !== 0 || cursor + cmdsize > commands.length) {
        fail('invalid Mach-O load command size')
      }
      if (cmd === 0x19) {
        if (cmdsize < 72) fail('truncated LC_SEGMENT_64')
        const segname = fixedName(commands, cursor + 8)
        const fileoff = readUInt64LE(commands, cursor + 40)
        const filesize = readUInt64LE(commands, cursor + 48)
        const nsects = commands.readUInt32LE(cursor + 64)
        if (cmdsize !== 72 + nsects * 80) fail('LC_SEGMENT_64 cmdsize mismatch')
        const isEmoon = segname === '__EMOON'
        if (isEmoon) {
          emoonCount += 1
          if (nsects !== 1) fail('__EMOON segment does not contain exactly one section')
          emoonSegment = { segname, fileoff, filesize, nsects }
        }
        for (let sectionIndex = 0; sectionIndex < nsects; sectionIndex += 1) {
          const section = cursor + 72 + sectionIndex * 80
          const sectname = fixedName(commands, section)
          const sectionSegname = fixedName(commands, section + 16)
          if (sectionSegname !== segname) fail('Mach-O section owner does not match its segment')
          if (sectname === '__packed') {
            packedCount += 1
            if (!isEmoon) fail('Mach-O __packed section is not owned by __EMOON')
            const size = readUInt64LE(commands, section + 40)
            const offset = commands.readUInt32LE(section + 48)
            const flags = commands.readUInt32LE(section + 64)
            const reserved1 = commands.readUInt32LE(section + 68)
            const reserved2 = commands.readUInt32LE(section + 72)
            const reserved3 = commands.readUInt32LE(section + 76)
            packedSection = { offset, size, flags, reserved1, reserved2, reserved3, segmentFileoff: fileoff, segmentFilesize: filesize }
          }
        }
      }
      cursor += cmdsize
    }
    if (cursor !== commands.length) fail('Mach-O load commands do not consume sizeofcmds exactly')
    if (emoonCount !== 1) fail(`expected one __EMOON segment, found ${emoonCount}`)
    if (packedCount !== 1 || !packedSection) fail(`expected one __EMOON,__packed section, found ${packedCount}`)
    if (packedSection.flags !== 0 || (packedSection.reserved1 | packedSection.reserved2 | packedSection.reserved3) !== 0) {
      fail('__EMOON,__packed section has nonzero flags or reserved fields')
    }
    if (!emoonSegment) fail('missing __EMOON segment')
    if (packedSection.offset !== emoonSegment.fileoff) {
      fail('__EMOON,__packed section offset does not equal its segment file offset')
    }
    if (packedSection.size !== imageSize) {
      fail(`__EMOON,__packed section size ${packedSection.size} differs from image size ${imageSize}`)
    }
    // ld64 may page-align the __EMOON segment filesize beyond the section;
    // the exact payload contract applies to the section bytes themselves.
    if (packedSection.offset + packedSection.size > emoonSegment.fileoff + emoonSegment.filesize) {
      fail('__EMOON,__packed section extends beyond its segment file range')
    }
    if (packedSection.offset + packedSection.size > exeStat.size) {
      fail('__EMOON,__packed section extends beyond the relinked file')
    }
    // Byte-for-byte comparison with the generated v2 image, streamed so a
    // multi-gigabyte payload is never resident in memory.
    const imageFd = fs.openSync(imagePath, 'r')
    try {
      const chunk = Buffer.alloc(1024 * 1024)
      const imageChunk = Buffer.alloc(1024 * 1024)
      let compared = 0
      while (compared < imageSize) {
        const length = Math.min(chunk.length, imageSize - compared)
        const a = chunk.subarray(0, length)
        const b = imageChunk.subarray(0, length)
        readExact(fd, a, 0, packedSection.offset + compared)
        readExact(imageFd, b, 0, compared)
        if (!a.equals(b)) {
          fail(`__EMOON,__packed bytes differ from payload image at offset ${compared}`)
        }
        compared += length
      }
      if (fs.readSync(imageFd, Buffer.alloc(1), 0, 1, compared) !== 0) {
        fail('payload image has trailing bytes beyond the Mach-O section')
      }
    } finally {
      fs.closeSync(imageFd)
    }
    return { offset: packedSection.offset, size: packedSection.size, fileSize: exeStat.size }
  } finally {
    fs.closeSync(fd)
  }
}

function parseImageFooter(imagePath) {
  const fd = fs.openSync(imagePath, 'r')
  try {
    const stat = fs.statSync(imagePath)
    if (stat.size < 256) fail('packed image is shorter than the v2 footer')
    const footer = Buffer.alloc(256)
    readExact(fd, footer, 0, stat.size - 256)
    if (footer.subarray(0, 8).toString('latin1') !== 'EMOONPK2' ||
        footer.subarray(248, 256).toString('latin1') !== '2KPNOOME') {
      fail('packed image has invalid v2 footer magic')
    }
    if (footer.readUInt16LE(8) !== 256 || footer.readUInt16LE(10) !== 2 || footer.readUInt32LE(12) !== 0) {
      fail('packed image has invalid v2 footer geometry')
    }
    const imageSize = readUInt64LE(footer, 64)
    if (imageSize !== stat.size) fail('packed image footer image_size differs from image file size')
    return { size: stat.size, key: footer.subarray(104, 136).toString('hex') }
  } finally {
    fs.closeSync(fd)
  }
}

function verifyPlan(plan, options) {
  if (!plan || plan.schema !== 'emoon.macos-arm64.relink-plan' || plan.version !== 1) {
    fail('unsupported relink plan schema/version')
  }
  if (!Array.isArray(plan.link_arguments) || plan.link_arguments.length === 0) {
    fail('relink plan has no link_arguments')
  }
  if (plan.payload_section?.segment !== '__EMOON' || plan.payload_section?.section !== '__packed') {
    fail('relink plan payload_section must be __EMOON,__packed')
  }
  if (!Array.isArray(plan.inputs)) fail('relink plan has no inputs list')
  for (const arg of plan.link_arguments) {
    if (arg === '-o' || arg === '-c' || arg === '-sectcreate') {
      fail(`relink plan link_arguments contains forbidden argument: ${arg}`)
    }
  }
  const compiler = plan.toolchain?.compiler
  if (!compiler || !fs.existsSync(compiler)) fail(`plan compiler is missing: ${compiler}`)
  return compiler
}

async function main() {
  const options = parseOptions(process.argv.slice(2))
  const planPath = path.resolve(options.plan)
  if (!fs.existsSync(planPath)) fail(`relink plan not found: ${planPath}`)
  let plan
  try {
    plan = JSON.parse(fs.readFileSync(planPath, 'utf8'))
  } catch (error) {
    fail(`cannot parse relink plan: ${error.message}`)
  }
  const compiler = verifyPlan(plan, options)
  const workingDirectory = plan.working_directory
  if (!workingDirectory || !fs.existsSync(workingDirectory)) {
    fail(`plan working_directory is missing: ${workingDirectory}`)
  }
  for (const input of plan.inputs) {
    const inputPath = input.path || input.argument
    if (!inputPath) fail('plan input entry has no path')
    let stat
    try {
      stat = fs.statSync(inputPath)
    } catch {
      fail(`relink input is missing: ${inputPath}`)
    }
    if (!stat.isFile()) fail(`relink input is not a regular file: ${inputPath}`)
    if (typeof input.size === 'number' && stat.size !== input.size) {
      fail(`relink input size changed: ${inputPath} (expected ${input.size}, got ${stat.size})`)
    }
  }
  const packer = path.resolve(options['emoon-pack'])
  if (!fs.existsSync(packer)) fail(`emoon-pack binary not found: ${packer}`)
  const probe = options['emoon-unpack-probe'] ? path.resolve(options['emoon-unpack-probe']) : ''
  if (probe && !fs.existsSync(probe)) fail(`emoon-unpack-probe binary not found: ${probe}`)
  if (options['verify-input-hashes']) {
    // Use shasum for a streaming, dependency-free integrity check.
    for (const input of plan.inputs) {
      const result = mustRun('/usr/bin/shasum', ['-a', '256', input.path], 'input hash verification')
      const actual = result.stdout.trim().split(/\s+/)[0]
      if (actual !== input.sha256) fail(`relink input hash changed: ${input.path}`)
    }
  }

  const distPath = path.resolve(options.dir)
  let distStat
  try {
    distStat = fs.lstatSync(distPath)
  } catch {
    fail(`distribution directory not found: ${distPath}`)
  }
  if (!distStat.isDirectory() || distStat.isSymbolicLink()) {
    fail(`distribution root must be a real directory, not a symbolic link: ${distPath}`)
  }
  const distReal = fs.realpathSync(distPath)

  const outPath = path.resolve(options.out)
  const outLeaf = path.basename(outPath)
  if (!outLeaf || outLeaf === '.' || outLeaf === '..' || outPath.endsWith('/')) {
    fail('--out must name an output file')
  }
  const outParent = path.dirname(outPath)
  let parentStat
  try {
    parentStat = fs.statSync(outParent)
  } catch {
    fail(`output parent directory does not exist: ${outParent}`)
  }
  if (!parentStat.isDirectory()) fail(`output parent is not a directory: ${outParent}`)
  const parentReal = fs.realpathSync(outParent)
  const candidate = path.join(parentReal, outLeaf)
  if (candidate === distReal || candidate.startsWith(distReal + path.sep)) {
    fail(`output path must not be inside the distribution root: ${outPath}`)
  }
  const sourceReal = fs.existsSync(plan.source_executable?.path || '')
    ? fs.realpathSync(plan.source_executable.path)
    : ''
  let existingInode = null
  try {
    const existing = fs.lstatSync(candidate)
    if (existing.isSymbolicLink()) fail(`output path must not be a symbolic link: ${outPath}`)
    if (!existing.isFile()) fail(`output path exists and is not a regular file: ${outPath}`)
    existingInode = `${existing.dev}:${existing.ino}`
  } catch (error) {
    if (error instanceof RelinkError) throw error
    if (error.code !== 'ENOENT') fail(`cannot inspect output path: ${error.message}`)
  }
  if (sourceReal && candidate === sourceReal) {
    fail(`output path must not overwrite the plan source executable: ${outPath}`)
  }
  if (existingInode && fs.existsSync(sourceReal)) {
    const src = fs.statSync(sourceReal)
    if (`${src.dev}:${src.ino}` === existingInode) {
      fail('output path aliases the plan source executable')
    }
  }

  let tempDir = null
  let published = false
  try {
    tempDir = fs.mkdtempSync(path.join(parentReal, '.emoon-relink-'))
    activeTempDir = tempDir
    const imagePath = path.join(tempDir, 'payload.image')
    const staged = path.join(tempDir, 'emoon.staged')
    const packArgs = ['--image-only', '--dir', distPath, '--out', imagePath, '--compression', options.compression]
    if (options.compression === 'deflate') packArgs.push('--level', options.level)
    const packResult = mustRun(packer, packArgs, 'emoon-pack image build', { timeout: 300000 })
    if (packResult.stdout.trim().length > 0) {
      // Keep build diagnostics on stderr so stdout can be reserved for callers.
      process.stderr.write(packResult.stdout)
    }
    const footer = parseImageFooter(imagePath)

    const relinkArgs = [
      ...plan.link_arguments,
      '-sectcreate', plan.payload_section.segment, plan.payload_section.section, imagePath,
      '-o', staged,
    ]
    const linkResult = mustRun(compiler, relinkArgs, 'Mach-O relink', {
      cwd: workingDirectory,
      timeout: 600000,
    })
    if (linkResult.stderr.trim().length > 0) process.stderr.write(linkResult.stderr)
    if (!fs.existsSync(staged)) fail('linker succeeded but did not produce the staged executable')
    parsePayloadSection(staged, imagePath)

    mustRun('/usr/bin/codesign', ['--force', '--sign', '-', staged], 'ad-hoc codesign', { timeout: 300000 })
    mustRun('/usr/bin/codesign', ['--verify', '--strict', '--verbose=2', staged], 'strict codesign verification', { timeout: 120000 })
    const section = parsePayloadSection(staged, imagePath)
    const lipo = mustRun('/usr/bin/lipo', [staged, '-verify_arch', 'arm64'], 'arm64 verification')
    if (lipo.stderr.trim().length > 0) process.stderr.write(lipo.stderr)
    if (probe) {
      const probeResult = mustRun(probe, ['--probe', staged], 'strict MoonBit carrier probe', { timeout: 300000 })
      if (probeResult.stdout.trim() !== 'valid') {
        fail(`strict MoonBit carrier probe did not report valid: ${JSON.stringify(probeResult.stdout)}`)
      }
    }
    const stagedStat = fs.statSync(staged)
    if ((stagedStat.mode & 0o111) === 0) fail('relinked executable is missing execute permission bits')
    // fsync the staged inode, publish with rename in the output directory,
    // then fsync the parent directory.
    const stagedFd = fs.openSync(staged, 'r')
    try {
      fs.fsyncSync(stagedFd)
    } finally {
      fs.closeSync(stagedFd)
    }
    fs.renameSync(staged, candidate)
    published = true
    const parentFd = fs.openSync(parentReal, 'r')
    try {
      fs.fsyncSync(parentFd)
    } finally {
      fs.closeSync(parentFd)
    }
    process.stderr.write(
      `relinked ${path.basename(candidate)}: ${section.fileSize} bytes, section __EMOON,__packed ${section.size} bytes at ${section.offset}, image cache key ${footer.key}, ad-hoc signed and strictly verified\n`,
    )
    process.stdout.write(`${candidate}\n`)
  } finally {
    if (tempDir) {
      fs.rmSync(tempDir, { recursive: true, force: true })
      if (activeTempDir === tempDir) activeTempDir = null
    }
    void published
  }
}

try {
  await main()
} catch (error) {
  if (error instanceof RelinkError) {
    console.error(`pack_macos_relink: ${error.message}`)
    process.exitCode = 1
  } else {
    console.error(`pack_macos_relink: unexpected error: ${error?.stack || error}`)
    process.exitCode = 1
  }
}

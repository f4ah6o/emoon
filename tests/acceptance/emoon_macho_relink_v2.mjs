// macOS arm64 Phase 6 acceptance test: Mach-O relink plan, single-binary
// self-extraction, cache reuse, --app-dir regression, and corrupt carriers.
//
// Usage:
//   node tests/acceptance/emoon_macho_relink_v2.mjs \
//     --runtime <bare-emoon> --plan <build>/relink/plan.json \
//     --packer <emoon-pack> --probe <emoon-unpack-probe>
// Options:
//   --fixture <app-dir>   default tests/fixtures/macos-arm64-window
//   --out <file>          publish the final relinked executable after PASS
//   --evidence <file>     write a machine-readable evidence JSON after PASS
//
// All runtime launches use a disposable HOME/TMPDIR/EMOON_USER_DATA_DIR, a
// minimal environment (PATH points at nonexistent tools), and sandbox-exec
// with network denied. The fixture automatically quits after 6.5 seconds.
import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import {
  chmodSync, closeSync, copyFileSync, cpSync, existsSync, lstatSync,
  mkdirSync, mkdtempSync, openSync, readFileSync, readSync, readdirSync,
  realpathSync, renameSync, rmSync, statSync, symlinkSync, writeFileSync,
  writeSync,
} from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const here = path.dirname(fileURLToPath(import.meta.url))
const repo = path.resolve(here, '../..')
const defaultRuntime = path.join(repo, '_build/check/phase6-final-runtime/moon/native/release/build/cmd/emoon/emoon.exe')
const defaultPlan = path.join(repo, '_build/check/phase6-final-runtime/relink/plan.json')
const defaultPacker = path.join(repo, '_build/native/release/build/cmd/emoon_pack/emoon_pack.exe')
const defaultProbe = path.join(repo, '_build/native/release/build/cmd/emoon_unpack_probe/emoon_unpack_probe.exe')
const defaultFixture = path.join(repo, 'tests/fixtures/macos-arm64-window')
const relinkTool = path.join(repo, 'scripts/pack_macos_relink.mjs')
const windowProbeSource = path.join(repo, 'tests/acceptance/macos_window_probe.m')
const NETWORK_DENY_PROFILE = '(version 1) (allow default) (deny network*)'

function parseOptions(argv) {
  const options = { runtime: defaultRuntime, plan: defaultPlan, packer: defaultPacker, probe: defaultProbe, fixture: defaultFixture, out: '', evidence: '' }
  for (let index = 0; index < argv.length; index += 1) {
    const flag = argv[index]
    if (!['--runtime', '--plan', '--packer', '--probe', '--fixture', '--out', '--evidence'].includes(flag)) {
      throw Error(`unknown argument: ${flag}`)
    }
    if (index + 1 >= argv.length) throw Error(`missing value for ${flag}`)
    options[flag.slice(2)] = argv[++index]
  }
  for (const key of ['runtime', 'plan', 'packer', 'probe', 'fixture']) {
    options[key] = path.resolve(options[key])
    assert.ok(existsSync(options[key]), `missing ${key}: ${options[key]}`)
  }
  if (options.out) options.out = path.resolve(options.out)
  if (options.evidence) options.evidence = path.resolve(options.evidence)
  return options
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms))
}

function run(command, args, options = {}) {
  return spawnSync(command, args, {
    encoding: 'utf8',
    timeout: 120000,
    killSignal: 'SIGKILL',
    maxBuffer: 32 * 1024 * 1024,
    ...options,
  })
}

function mustRun(command, args, label, options = {}) {
  const result = run(command, args, options)
  if (result.error) {
    throw Error(`${label}: cannot run ${command}: ${result.error.message}`)
  }
  if (result.status !== 0) {
    throw Error(`${label} failed (status ${result.status}${result.signal ? ` signal ${result.signal}` : ''})\nstdout:\n${result.stdout}\nstderr:\n${result.stderr}`)
  }
  return result
}

function sha256File(file) {
  return createHash('sha256').update(readFileSync(file)).digest('hex')
}

function walkTree(root, relative = '', visitor = null) {
  for (const name of readdirSync(path.join(root, relative), { withFileTypes: true })) {
    const rel = relative ? `${relative}/${name.name}` : name.name
    const abs = path.join(root, rel)
    const st = lstatSync(abs)
    if (visitor) visitor(rel, st)
    if (st.isDirectory()) {
      walkTree(root, rel, visitor)
    }
  }
}

function collectExpectedFiles(dist) {
  const files = new Map()
  function walk(relDir) {
    for (const name of readdirSync(path.join(dist, relDir), { withFileTypes: true })) {
      if (name.isSymbolicLink()) throw Error(`test distribution must not contain symlinks: ${relDir}/${name.name}`)
      const rel = relDir ? `${relDir}/${name.name}` : name.name
      const abs = path.join(dist, rel)
      const st = lstatSync(abs)
      if (st.isDirectory()) {
        walk(rel)
      } else if (st.isFile()) {
        files.set(rel, {
          data: readFileSync(abs),
          mode: (st.mode & 0o111) !== 0 ? 0o700 : 0o600,
          exec: (st.mode & 0o111) !== 0,
        })
      } else {
        throw Error(`unsupported test distribution entry: ${rel}`)
      }
    }
  }
  walk('')
  return files
}

function verifyExtractedTree(cacheRoot, files, label) {
  const rootStat = lstatSync(cacheRoot)
  assert.ok(rootStat.isDirectory() && !rootStat.isSymbolicLink(), `${label}: cache root must be a real directory`)
  assert.equal(rootStat.mode & 0o7777, 0o700, `${label}: cache root mode must be 0700`)
  assert.equal(rootStat.uid, process.geteuid(), `${label}: cache root owner must be euid`)
  const actualFiles = new Map()
  const actualDirs = new Set()
  function walk(dir, relDir) {
    for (const name of readdirSync(dir)) {
      const abs = path.join(dir, name)
      const rel = relDir ? `${relDir}/${name}` : name
      const st = lstatSync(abs)
      if (st.isDirectory() && !st.isSymbolicLink()) {
        assert.equal(st.mode & 0o7777, 0o700, `${label}: directory ${rel} mode`)
        assert.equal(st.uid, process.geteuid(), `${label}: directory ${rel} owner`)
        actualDirs.add(rel)
        walk(abs, rel)
      } else {
        actualFiles.set(rel, st)
        assert.ok(st.isFile() && !st.isSymbolicLink(), `${label}: ${rel} must be a regular file`)
      }
    }
  }
  walk(cacheRoot, '')
  const expectedDirs = new Set()
  for (const rel of files.keys()) {
    const parts = rel.split('/')
    let prefix = ''
    for (let i = 0; i < parts.length - 1; i += 1) {
      prefix = prefix ? `${prefix}/${parts[i]}` : parts[i]
      expectedDirs.add(prefix)
    }
  }
  assert.deepEqual([...actualDirs].sort(), [...expectedDirs].sort(), `${label}: exact directory membership`)
  assert.deepEqual([...actualFiles.keys()].sort(), [...files.keys()].sort(), `${label}: exact file membership`)
  for (const [rel, expected] of files) {
    const abs = path.join(cacheRoot, rel)
    const st = lstatSync(abs)
    assert.equal(st.mode & 0o7777, expected.mode, `${label}: ${rel} mode`)
    assert.equal(st.uid, process.geteuid(), `${label}: ${rel} owner`)
    assert.equal(st.nlink, 1, `${label}: ${rel} nlink`)
    assert.equal(st.size, expected.data.length, `${label}: ${rel} size`)
    assert.ok(readFileSync(abs).equals(expected.data), `${label}: ${rel} content`)
  }
}

function snapshotTree(root, relative = '') {
  const entries = []
  for (const name of readdirSync(path.join(root, relative), { withFileTypes: true })) {
    const rel = relative ? `${relative}/${name.name}` : name.name
    const st = lstatSync(path.join(root, rel))
    entries.push({
      rel,
      ino: st.ino,
      mtimeMs: st.mtimeMs,
      ctimeMs: st.ctimeMs,
      size: st.size,
      mode: st.mode & 0o7777,
      kind: st.isDirectory() ? 'dir' : 'file',
    })
    if (st.isDirectory()) entries.push(...snapshotTree(root, rel))
  }
  entries.sort((a, b) => a.rel.localeCompare(b.rel))
  return entries
}

function readExact(fd, buffer, offset, position) {
  let done = 0
  while (done < buffer.length) {
    const count = readSync(fd, buffer, done, buffer.length - done, position + done)
    if (count === 0) throw Error('unexpected EOF in Mach-O inspection')
    done += count
  }
}

function fixedName(buffer, offset) {
  const raw = buffer.subarray(offset, offset + 16)
  const nul = raw.indexOf(0)
  return (nul < 0 ? raw : raw.subarray(0, nul)).toString('latin1')
}

function inspectMachO(file) {
  const st = statSync(file)
  const fd = openSync(file, 'r')
  try {
    const header = Buffer.alloc(32)
    readExact(fd, header, 0, 0)
    assert.equal(header.readUInt32LE(0), 0xfeedfacf, 'thin little-endian Mach-O 64 magic')
    assert.equal(header.readUInt32LE(4), 0x0100000c, 'arm64 cputype')
    assert.equal(header.readUInt32LE(12), 2, 'MH_EXECUTE')
    const ncmds = header.readUInt32LE(16)
    const sizeofcmds = header.readUInt32LE(20)
    const commands = Buffer.alloc(sizeofcmds)
    readExact(fd, commands, 0, 32)
    let cursor = 0
    let segment = null
    let section = null
    let emoonSegments = 0
    let packedSections = 0
    for (let index = 0; index < ncmds; index += 1) {
      const cmd = commands.readUInt32LE(cursor)
      const cmdsize = commands.readUInt32LE(cursor + 4)
      assert.ok(cmdsize >= 8 && (cmdsize & 7) === 0 && cursor + cmdsize <= commands.length, 'valid load command size')
      if (cmd === 0x19) {
        const segname = fixedName(commands, cursor + 8)
        const vmaddr = commands.readBigUInt64LE(cursor + 24)
        const vmsize = commands.readBigUInt64LE(cursor + 32)
        const fileoff = Number(commands.readBigUInt64LE(cursor + 40))
        const filesize = Number(commands.readBigUInt64LE(cursor + 48))
        const nsects = commands.readUInt32LE(cursor + 64)
        const flags = commands.readUInt32LE(cursor + 68)
        assert.equal(cmdsize, 72 + nsects * 80, 'LC_SEGMENT_64 cmdsize')
        if (segname === '__EMOON') {
          emoonSegments += 1
          assert.equal(nsects, 1, '__EMOON segment has one section')
          assert.equal(flags & 0xffffffe0, 0, '__EMOON segment reserved flags')
          segment = { segname, vmaddr, vmsize, fileoff, filesize, flags }
        }
        for (let si = 0; si < nsects; si += 1) {
          const at = cursor + 72 + si * 80
          const sectname = fixedName(commands, at)
          const owner = fixedName(commands, at + 16)
          assert.equal(owner, segname, 'section segname matches owning segment')
          if (sectname === '__packed') {
            packedSections += 1
            assert.equal(segname, '__EMOON', '__packed must be owned by __EMOON')
            section = {
              sectname,
              segname,
              addr: commands.readBigUInt64LE(at + 32),
              size: Number(commands.readBigUInt64LE(at + 40)),
              offset: commands.readUInt32LE(at + 48),
              flags: commands.readUInt32LE(at + 64),
              reserved1: commands.readUInt32LE(at + 68),
              reserved2: commands.readUInt32LE(at + 72),
              reserved3: commands.readUInt32LE(at + 76),
            }
          }
        }
      }
      cursor += cmdsize
    }
    assert.equal(cursor, commands.length, 'load commands consume sizeofcmds exactly')
    assert.equal(emoonSegments, 1, 'exactly one __EMOON segment')
    assert.equal(packedSections, 1, 'exactly one __EMOON,__packed section')
    assert.ok(segment && section, 'payload section present')
    assert.equal(section.flags, 0, '__packed flags must be zero')
    assert.equal(section.reserved1 | section.reserved2 | section.reserved3, 0, '__packed reserved fields must be zero')
    assert.equal(section.offset, segment.fileoff, 'section offset equals segment fileoff')
    assert.ok(section.offset + section.size <= segment.fileoff + segment.filesize, 'section inside segment file range')
    assert.ok(section.offset + section.size <= st.size, 'section inside file')
    assert.ok(section.addr >= segment.vmaddr && section.addr + BigInt(section.size) <= segment.vmaddr + segment.vmsize, 'section inside segment VM range')
    const image = Buffer.alloc(section.size)
    readExact(fd, image, 0, section.offset)
    return { fileSize: st.size, segment, section, image }
  } finally {
    closeSync(fd)
  }
}

function makeRuntimeEnv(root, name) {
  const home = path.join(root, `${name}-home`)
  const tmp = path.join(root, `${name}-tmp`)
  const userData = path.join(root, `${name}-userdata`)
  for (const dir of [home, tmp, userData]) mkdirSync(dir, { recursive: true, mode: 0o700 })
  chmodSync(home, 0o700)
  chmodSync(tmp, 0o700)
  chmodSync(userData, 0o700)
  return {
    home,
    tmp,
    userData,
    env: {
      HOME: home,
      TMPDIR: `${tmp}/`,
      PATH: '/no-tools',
      LANG: 'C',
      LC_ALL: 'C',
      EMOON_USER_DATA_DIR: userData,
    },
  }
}

function residualProcesses(uniqueNeedle) {
  const result = run('/bin/ps', ['-ax', '-o', 'pid=,command='], { timeout: 10000 })
  assert.equal(result.status, 0, `ps failed: ${result.stderr}`)
  // Match the executable at the start of the command line, not an arbitrary
  // substring: this test runner's own `--runtime /abs/.../emoon.exe` argument
  // would otherwise make every invocation look like a leaked emoon process.
  return result.stdout.split('\n').filter((line) => {
    const match = line.trim().match(/^(\d+)\s+(.*)$/)
    if (!match) return false
    const command = match[2].trim()
    return command === uniqueNeedle || command.startsWith(`${uniqueNeedle} `)
  })
}

function windowEvidenceLine(lines) {
  for (const line of lines) {
    const match = line.match(/layer=(-?\d+) onscreen=1 width=([0-9.]+) height=([0-9.]+)/)
    if (!match) continue
    const layer = Number(match[1])
    const width = Number(match[2])
    const height = Number(match[3])
    if (layer === 0 && width >= 300 && width <= 400 && height >= 200 && height <= 320) {
      return line
    }
  }
  return ''
}

async function runRuntime({ exe, args = [], env, cwd, label, timeoutMs = 30000, stopRegex = null, probeHelper, evidenceDir }) {
  const stdoutChunks = []
  const stderrChunks = []
  let stdout = ''
  let stderr = ''
  let exited = false
  let exitInfo = null
  let timedOut = false
  let stopRequested = false
  let spawnError = null
  const child = spawn('/usr/bin/sandbox-exec', ['-p', NETWORK_DENY_PROFILE, exe, ...args], {
    cwd,
    env,
    detached: true,
    stdio: ['ignore', 'pipe', 'pipe'],
  })
  const closePromise = new Promise((resolve) => {
    child.once('error', (error) => {
      spawnError = error
      exited = true
      exitInfo = { code: null, signal: null, error: error.message }
      resolve()
    })
    child.once('close', (code, signal) => {
      exited = true
      exitInfo = { code, signal }
      resolve()
    })
  })
  child.stdout.setEncoding('utf8')
  child.stderr.setEncoding('utf8')
  child.stdout.on('data', (chunk) => {
    stdout += chunk
    if (stopRegex && !stopRequested && stopRegex.test(stdout)) {
      stopRequested = true
      setTimeout(() => {
        try { process.kill(-child.pid, 'SIGTERM') } catch { try { child.kill('SIGTERM') } catch {} }
      }, 100)
    }
  })
  child.stderr.on('data', (chunk) => { stderr += chunk })
  const windowLines = []
  const deadline = Date.now() + timeoutMs
  const timer = setTimeout(() => {
    timedOut = true
    try { process.kill(-child.pid, 'SIGKILL') } catch { try { child.kill('SIGKILL') } catch {} }
  }, timeoutMs)
  while (!exited && Date.now() < deadline) {
    if (child.pid) {
      const probe = run(probeHelper, [String(child.pid)], { timeout: 3000 })
      if (probe.status === 0) {
        for (const line of probe.stdout.split('\n')) {
          if (line.trim() && !windowLines.includes(line)) windowLines.push(line)
        }
      }
      if (windowEvidenceLine(windowLines)) break
    }
    await sleep(80)
  }
  await closePromise
  clearTimeout(timer)
  if (windowLines.length === 0 && child.pid) {
    const probe = run(probeHelper, [String(child.pid)], { timeout: 3000 })
    if (probe.status === 0) {
      for (const line of probe.stdout.split('\n')) {
        if (line.trim() && !windowLines.includes(line)) windowLines.push(line)
      }
    }
  }
  const runResult = {
    label,
    stdout,
    stderr,
    exitInfo,
    timedOut,
    stopRequested,
    spawnError,
    windowEvidence: windowEvidenceLine(windowLines),
    windowLines,
    pid: child.pid ?? null,
    durationMs: timeoutMs - Math.max(0, deadline - Date.now()),
  }
  if (evidenceDir) {
    mkdirSync(evidenceDir, { recursive: true })
    writeFileSync(path.join(evidenceDir, `${label}.stdout.log`), stdout)
    writeFileSync(path.join(evidenceDir, `${label}.stderr.log`), stderr)
    writeFileSync(path.join(evidenceDir, `${label}.window.log`), `${windowLines.join('\n')}\n`)
  }
  return runResult
}

function assertCleanFixtureRun(result, label) {
  assert.equal(result.spawnError, null, `${label}: spawn error`)
  assert.equal(result.timedOut, false, `${label}: timed out\n${result.stdout}\n${result.stderr}`)
  assert.equal(result.exitInfo.signal, null, `${label}: killed by signal ${result.exitInfo.signal}`)
  assert.equal(result.exitInfo.code, 0, `${label}: expected exit 0, got ${result.exitInfo.code}\nstdout:\n${result.stdout}\nstderr:\n${result.stderr}`)
  assert.match(result.stdout, /MAC_WINDOW_APP_LOADED/, `${label}: fixture loaded log`)
  assert.match(result.stdout, /MAC_WINDOW_APP_QUIT/, `${label}: fixture quit log`)
  assert.match(result.stdout, /emoon: app 'emoon-macos-window-smoke' exited cleanly/, `${label}: clean runtime exit log`)
  assert.ok(result.windowEvidence, `${label}: WindowServer evidence missing; lines=${JSON.stringify(result.windowLines)}\nstdout:\n${result.stdout}\nstderr:\n${result.stderr}`)
}

function flipByteAt(file, position) {
  const fd = openSync(file, 'r+')
  try {
    const one = Buffer.alloc(1)
    assert.equal(readSync(fd, one, 0, 1, position), 1)
    one[0] ^= 0x01
    assert.equal(writeSync(fd, one, 0, 1, position), 1)
  } finally {
    closeSync(fd)
  }
}

async function main() {
  const options = parseOptions(process.argv.slice(2))
  const root = mkdtempSync(path.join(realpathSync(os.tmpdir()), 'emoon-phase6-'))
  const evidence = {
    schema: 'emoon.phase6.macho-relink-evidence',
    version: 1,
    started_at: new Date().toISOString(),
    checks: [],
    runs: {},
    corrupt: {},
  }
  let checks = 0
  function ok(label) {
    checks += 1
    evidence.checks.push(label)
    console.log(`ok ${checks} - ${label}`)
  }
  const evidenceDir = options.evidence ? `${options.evidence}.logs` : path.join(root, 'evidence')
  let passed = false
  try {
    const probeHelper = path.join(root, 'macos_window_probe')
    mustRun('/usr/bin/xcrun', [
      '--sdk', 'macosx', 'clang', '-fobjc-arc', '-O2',
      '-framework', 'Foundation', '-framework', 'CoreGraphics',
      windowProbeSource, '-o', probeHelper,
    ], 'compile CoreGraphics window probe', { timeout: 60000 })
    rmSync(evidenceDir, { recursive: true, force: true })
    ok('CoreGraphics window-probe helper compiled for WindowServer evidence')

    const planPath = options.plan
    const plan = JSON.parse(readFileSync(planPath, 'utf8'))
    assert.equal(plan.schema, 'emoon.macos-arm64.relink-plan')
    assert.equal(plan.version, 1)
    assert.equal(plan.payload_section.segment, '__EMOON')
    assert.equal(plan.payload_section.section, '__packed')
    assert.ok(Array.isArray(plan.link_arguments) && plan.link_arguments.length > 20)
    assert.ok(plan.link_arguments.includes('-isysroot'))
    assert.ok(plan.frameworks.includes('AppKit'))
    assert.ok(plan.frameworks.includes('Security'))
    assert.ok(plan.frameworks.includes('CoreFoundation'))
    assert.ok(plan.libraries.includes('-lemoon_node_shim'))
    assert.ok(plan.libraries.includes('-lemoon_gpui_ffi'))
    assert.ok(plan.linker_search_paths.length >= 2)
    assert.ok(Array.isArray(plan.inputs) && plan.inputs.length >= 40)
    const objectInputs = plan.inputs.filter((item) => item.kind === 'object')
    const staticInputs = plan.inputs.filter((item) => item.kind === 'static_library')
    assert.ok(objectInputs.length >= 0 && staticInputs.length >= 40)
    for (const input of plan.inputs) {
      assert.ok(existsSync(input.path), `plan input missing: ${input.path}`)
      assert.equal(statSync(input.path).size, input.size, `plan input size: ${input.path}`)
      assert.match(input.sha256, /^[a-f0-9]{64}$/, `plan input sha256: ${input.path}`)
    }
    assert.ok(Array.isArray(plan.response_expansions) && plan.response_expansions.length >= 1)
    assert.equal(plan.response_expansions[0].token, '@./native/libnode_shim/build/libnode.rsp')
    assert.ok(plan.response_expansions[0].expanded_arguments.length >= 40)
    const rawLink = readFileSync(path.join(path.dirname(planPath), 'link-argv.nul'))
    assert.equal(rawLink[rawLink.length - 1], 0)
    assert.ok(rawLink.toString('utf8').includes(plan.toolchain.compiler))
    assert.ok(existsSync(path.join(path.dirname(planPath), 'link-command.txt')))
    ok(`relink plan validated: ${plan.inputs.length} inputs (${objectInputs.length} objects, ${staticInputs.length} static libraries), ${plan.frameworks.length} framework entries, ${plan.response_expansions[0].expanded_arguments.length} expanded libnode archives, ${plan.link_arguments.length} exact link arguments`)

    const fixture = options.fixture
    const dist = path.join(root, 'dist')
    mkdirSync(path.join(dist, 'resources/app'), { recursive: true })
    cpSync(fixture, path.join(dist, 'resources/app'), { recursive: true, preserveTimestamps: true })
    writeFileSync(path.join(dist, 'resources/data.bin'), Buffer.from([0, 0xff, 0x80, 1, 2, 3, 0, 0x7f]))
    writeFileSync(path.join(dist, 'resources/plain.txt'), 'plain resource\n')
    chmodSync(path.join(dist, 'resources/plain.txt'), 0o640)
    writeFileSync(path.join(dist, 'resources/tool.sh'), '#!/bin/sh\necho packed-tool\n')
    chmodSync(path.join(dist, 'resources/tool.sh'), 0o755)
    const expectedFiles = collectExpectedFiles(dist)
    assert.ok(expectedFiles.has('resources/tool.sh') && expectedFiles.get('resources/tool.sh').exec)
    assert.ok(expectedFiles.has('resources/app/package.json'))

    const expectedImagePath = path.join(root, 'expected.image')
    const imageRun = mustRun(options.packer, [
      '--image-only', '--dir', dist, '--out', expectedImagePath,
      '--compression', 'deflate', '--level', '6',
    ], 'emoon-pack --image-only', { timeout: 60000 })
    const imageMatch = imageRun.stdout.trim().match(/^wrote v2 image: (\d+) files, (\d+) uncompressed bytes, payload (\d+) bytes, image (\d+) bytes$/)
    assert.ok(imageMatch, `unexpected image summary: ${imageRun.stdout}`)
    assert.equal(Number(imageMatch[1]), expectedFiles.size)
    const expectedImage = readFileSync(expectedImagePath)
    assert.equal(expectedImage.length, Number(imageMatch[4]))
    assert.equal(statSync(expectedImagePath).mode & 0o777, 0o600, 'image-only output mode must be 0600')
    const footer = expectedImage.subarray(expectedImage.length - 256)
    assert.equal(footer.subarray(0, 8).toString('latin1'), 'EMOONPK2')
    assert.equal(footer.subarray(248, 256).toString('latin1'), '2KPNOOME')
    assert.equal(Number(footer.readBigUInt64LE(64)), expectedImage.length)
    const key = footer.subarray(104, 136).toString('hex')
    assert.match(key, /^[a-f0-9]{64}$/)
    const expectedImageAgain = path.join(root, 'expected-again.image')
    mustRun(options.packer, [
      '--image-only', '--dir', dist, '--out', expectedImageAgain,
      '--compression', 'deflate', '--level', '6',
    ], 'emoon-pack --image-only deterministic rerun', { timeout: 60000 })
    assert.ok(readFileSync(expectedImageAgain).equals(expectedImage), 'image-only output must be deterministic')
    ok(`image-only mode deterministic: ${expectedFiles.size} files, image ${expectedImage.length} bytes, mode 0600, cache key ${key}`)

    const tailOut = path.join(root, 'unexpected-tail-append')
    const tailResult = run(options.packer, ['--runtime', options.runtime, '--dir', dist, '--out', tailOut], { timeout: 60000 })
    assert.equal(tailResult.status, 1, 'Mach-O tail-append must be rejected')
    assert.match(tailResult.stderr, /Mach-O runtimes cannot be tail-appended/)
    assert.equal(existsSync(tailOut), false, 'rejected Mach-O tail output must not exist')
    const bothResult = run(options.packer, ['--image-only', '--runtime', options.runtime, '--dir', dist, '--out', tailOut], { timeout: 30000 })
    assert.equal(bothResult.status, 2, '--image-only with --runtime must be a usage error')
    assert.match(bothResult.stderr, /cannot be combined/)
    ok('legacy tail-append rejects Mach-O runtime before writing output; --image-only --runtime is a usage error')

    const packedDir = path.join(root, 'packed')
    mkdirSync(packedDir, { recursive: true })
    const packedOut = path.join(packedDir, 'emoon')
    const relinkStart = Date.now()
    const relink = mustRun(process.execPath, [
      relinkTool, '--plan', planPath, '--dir', dist, '--out', packedOut,
      '--emoon-pack', options.packer, '--emoon-unpack-probe', options.probe,
    ], 'Mach-O relink/sign/verify', { timeout: 180000 })
    const relinkMs = Date.now() - relinkStart
    assert.equal(relink.stdout.trim(), packedOut)
    assert.match(relink.stderr, new RegExp(`image cache key ${key}`))
    assert.match(relink.stderr, /ad-hoc signed and strictly verified/)
    assert.deepEqual(readdirSync(packedDir), ['emoon'], 'relink temp directories cleaned up')
    assert.ok((statSync(packedOut).mode & 0o111) !== 0, 'relinked output must be executable')
    assert.ok(existsSync(path.join(path.dirname(packedOut), '..')) && !existsSync(path.join(packedDir, '.emoon-relink-tmp')))
    ok(`single Mach-O relink produced ${statSync(packedOut).size} bytes in ${relinkMs} ms; strict MoonBit probe reported valid; no temp siblings remain`)

    const insideOut = path.join(dist, 'resources', 'inside-output')
    const insideResult = run(process.execPath, [
      relinkTool, '--plan', planPath, '--dir', dist, '--out', insideOut, '--emoon-pack', options.packer,
    ], { timeout: 60000 })
    assert.equal(insideResult.status, 1, 'relink output inside distribution root must be rejected')
    assert.match(insideResult.stderr, /must not be inside the distribution root/)
    assert.equal(existsSync(insideOut), false)
    const badPlanPath = path.join(root, 'bad-plan.json')
    writeFileSync(badPlanPath, JSON.stringify({
      ...plan,
      toolchain: { ...plan.toolchain, compiler: '/usr/bin/false' },
    }))
    const failedRelinkOut = path.join(root, 'failed-relink-output')
    const failedRelink = run(process.execPath, [
      relinkTool, '--plan', badPlanPath, '--dir', dist, '--out', failedRelinkOut, '--emoon-pack', options.packer,
    ], { timeout: 60000 })
    assert.equal(failedRelink.status, 1, 'failed linker invocation must exit nonzero')
    assert.match(failedRelink.stderr, /Mach-O relink failed/)
    assert.equal(existsSync(failedRelinkOut), false, 'failed relink must not publish output')
    assert.equal(readdirSync(root).some((name) => name.startsWith('.emoon-relink-')), false, 'failed relink must remove its temporary sibling')
    ok('relink failure paths reject an output inside distribution and remove temp state when the linker fails, without publishing output')

    const codesignVerify = mustRun('/usr/bin/codesign', ['--verify', '--strict', '--verbose=4', packedOut], 'codesign strict verification of relinked output')
    const codesignDetails = run('/usr/bin/codesign', ['-dv', '--verbose=4', packedOut], { timeout: 30000 })
    assert.equal(codesignDetails.status, 0)
    assert.match(codesignDetails.stderr, /Signature=adhoc/, 'output must have ad-hoc signature')
    mustRun('/usr/bin/lipo', [packedOut, '-verify_arch', 'arm64'], 'lipo arm64 verification')
    const otool = mustRun('/usr/bin/otool', ['-l', packedOut], 'otool Mach-O header inspection', { timeout: 30000 })
    assert.match(otool.stdout, /segname __EMOON/)
    assert.match(otool.stdout, /sectname __packed/)
    const packedInspect = inspectMachO(packedOut)
    assert.equal(packedInspect.section.size, expectedImage.length)
    assert.ok(packedInspect.image.equals(expectedImage), '__EMOON,__packed must be byte-for-byte the generated v2 image')
    assert.equal(packedInspect.section.offset, packedInspect.segment.fileoff)
    assert.equal(packedInspect.section.flags, 0)
    assert.equal(packedInspect.section.reserved1 | packedInspect.section.reserved2 | packedInspect.section.reserved3, 0)
    const packedImageFooter = packedInspect.image.subarray(packedInspect.image.length - 256)
    assert.equal(Number(packedImageFooter.readBigUInt64LE(64)), packedInspect.section.size)
    ok(`codesign --verify --strict PASS, Signature=adhoc, arm64 confirmed by lipo, otool reports __EMOON,__packed, independent Mach-O parser confirms ${packedInspect.section.size} section bytes == image bytes (offset ${packedInspect.section.offset})`)

    const isolated = path.join(root, 'isolated')
    mkdirSync(isolated)
    const single = path.join(isolated, 'emoon')
    copyFileSync(packedOut, single)
    chmodSync(single, 0o755)
    assert.deepEqual(readdirSync(isolated), ['emoon'], 'isolated directory must contain only the single executable')
    assert.equal(sha256File(single), sha256File(packedOut))
    mustRun('/usr/bin/codesign', ['--verify', '--strict', single], 'copied single-file codesign verification')
    ok('single-file copy into a separate directory verifies with codesign --verify --strict; no distribution beside it')

    const env1 = makeRuntimeEnv(root, 'run1')
    const coldStart = Date.now()
    const cold = await runRuntime({
      exe: single, env: env1.env, cwd: isolated, label: 'cold', probeHelper, evidenceDir,
    })
    const coldMs = Date.now() - coldStart
    assertCleanFixtureRun(cold, 'cold')
    assert.deepEqual(residualProcesses(single), [], 'cold run left emoon processes behind')
    const cacheParent = path.join(env1.home, 'Library', 'Caches', 'emoon', 'packed-v2')
    const cacheRoot = path.join(cacheParent, key)
    assert.ok(existsSync(cacheRoot), `cold run did not create v2 key cache dir: ${cacheRoot}`)
    assert.equal(path.basename(cacheRoot), key)
    assert.equal(statSync(cacheParent).mode & 0o777, 0o700)
    verifyExtractedTree(cacheRoot, expectedFiles, 'cold extraction')
    const cacheEntries = readdirSync(cacheParent).sort()
    assert.deepEqual(cacheEntries, [key, `${key}.lock`].sort(), 'cache parent must contain only key dir and lock')
    assert.equal(statSync(path.join(cacheParent, `${key}.lock`)).mode & 0o777, 0o600)
    const cacheSnapshot = snapshotTree(cacheRoot)
    evidence.runs.cold = { durationMs: coldMs, exit: cold.exitInfo, cacheRoot, windowEvidence: cold.windowEvidence, stdout: cold.stdout }
    ok(`cold isolated run exit 0 in ${coldMs} ms with minimal env/sandbox; cache v2 key dir created at $HOME/Library/Caches/emoon/packed-v2/${key}; ${expectedFiles.size} files verified (content/mode/owner/nlink); WindowServer: ${cold.windowEvidence}`)

    const warmStart = Date.now()
    const warm = await runRuntime({
      exe: single, env: env1.env, cwd: isolated, label: 'warm', probeHelper, evidenceDir,
    })
    const warmMs = Date.now() - warmStart
    assertCleanFixtureRun(warm, 'warm')
    assert.deepEqual(residualProcesses(single), [], 'warm run left emoon processes behind')
    assert.deepEqual(snapshotTree(cacheRoot), cacheSnapshot, 'warm run must reuse cache without rewriting or re-extracting')
    assert.deepEqual(readdirSync(cacheParent).sort(), cacheEntries, 'warm run must not create another cache/staging entry')
    evidence.runs.warm = { durationMs: warmMs, exit: warm.exitInfo, cacheRoot, windowEvidence: warm.windowEvidence, stdout: warm.stdout }
    ok(`warm isolated run exit 0 in ${warmMs} ms; cache root inode/mtime/content snapshot unchanged and no new staging/cache entries -> re-extraction avoided; WindowServer: ${warm.windowEvidence}`)

    const movedDir = path.join(root, 'moved binary dir')
    mkdirSync(movedDir)
    const moved = path.join(movedDir, 'emoon-copy')
    copyFileSync(packedOut, moved)
    chmodSync(moved, 0o755)
    mustRun('/usr/bin/codesign', ['--verify', '--strict', moved], 'moved copy codesign verification')
    const movedRun = await runRuntime({
      exe: moved, env: env1.env, cwd: movedDir, label: 'moved', probeHelper, evidenceDir,
    })
    assertCleanFixtureRun(movedRun, 'moved')
    assert.deepEqual(snapshotTree(cacheRoot), cacheSnapshot, 'moved run must reuse same cache')
    assert.deepEqual(residualProcesses(moved), [], 'moved run left emoon processes behind')
    evidence.runs.moved = { exit: movedRun.exitInfo, windowEvidence: movedRun.windowEvidence, stdout: movedRun.stdout }
    ok(`copied executable in another directory ("moved binary dir") exit 0 and reuses the same cache; WindowServer: ${movedRun.windowEvidence}`)

    const symlinkDir = path.join(root, 'symlink dir')
    mkdirSync(symlinkDir)
    const symlinkExe = path.join(symlinkDir, 'emoon-link')
    symlinkSync(single, symlinkExe)
    const symlinkRun = await runRuntime({
      exe: symlinkExe, env: env1.env, cwd: symlinkDir, label: 'symlink', probeHelper, evidenceDir,
    })
    assertCleanFixtureRun(symlinkRun, 'symlink')
    assert.deepEqual(snapshotTree(cacheRoot), cacheSnapshot, 'symlink invocation must resolve real executable and reuse cache')
    assert.deepEqual(residualProcesses(single), [], 'symlink run left emoon processes behind')
    evidence.runs.symlink = { exit: symlinkRun.exitInfo, windowEvidence: symlinkRun.windowEvidence, stdout: symlinkRun.stdout }
    ok(`symlink invocation resolved to the real executable, exit 0, and reused the same cache; WindowServer: ${symlinkRun.windowEvidence}`)

    const packedAppDirEnv = makeRuntimeEnv(root, 'packed-appdir')
    const packedAppDir = await runRuntime({
      exe: single, args: ['--app-dir', fixture], env: packedAppDirEnv.env, cwd: isolated,
      label: 'packed-app-dir', probeHelper, evidenceDir,
    })
    assertCleanFixtureRun(packedAppDir, 'packed --app-dir')
    assert.equal(existsSync(path.join(packedAppDirEnv.home, 'Library', 'Caches', 'emoon')), false, 'packed --app-dir must not invoke self-extraction/cache')
    assert.deepEqual(snapshotTree(cacheRoot), cacheSnapshot, 'packed --app-dir must not touch the packed cache')
    assert.deepEqual(residualProcesses(single), [], 'packed --app-dir left emoon processes behind')
    evidence.runs.packedAppDir = { exit: packedAppDir.exitInfo, windowEvidence: packedAppDir.windowEvidence, stdout: packedAppDir.stdout }
    ok(`packed executable --app-dir ${fixture}: exit 0, no self-extraction cache created, existing packed cache untouched; WindowServer: ${packedAppDir.windowEvidence}`)

    const bareAppDirEnv = makeRuntimeEnv(root, 'bare-appdir')
    const bareAppDir = await runRuntime({
      exe: options.runtime, args: ['--app-dir', fixture], env: bareAppDirEnv.env, cwd: root,
      label: 'bare-app-dir', probeHelper, evidenceDir,
    })
    assertCleanFixtureRun(bareAppDir, 'bare --app-dir')
    assert.equal(existsSync(path.join(bareAppDirEnv.home, 'Library', 'Caches', 'emoon')), false, 'bare --app-dir must not extract')
    assert.deepEqual(residualProcesses(options.runtime), [], 'bare --app-dir left emoon processes behind')
    evidence.runs.bareAppDir = { exit: bareAppDir.exitInfo, windowEvidence: bareAppDir.windowEvidence, stdout: bareAppDir.stdout }
    ok(`bare runtime --app-dir regression: exit 0 and no cache directory created; WindowServer: ${bareAppDir.windowEvidence}`)

    const bareNoArgsEnv = makeRuntimeEnv(root, 'bare-noargs')
    const bareEmbedded = await runRuntime({
      exe: options.runtime, args: ['--self-test', '--width', '320', '--height', '200'],
      env: bareNoArgsEnv.env, cwd: root,
      label: 'bare-noargs-selftest', timeoutMs: 20000,
      probeHelper, evidenceDir,
    })
    assert.equal(bareEmbedded.spawnError, null)
    assert.equal(bareEmbedded.timedOut, false, `bare no-args embedded app timed out\n${bareEmbedded.stdout}\n${bareEmbedded.stderr}`)
    assert.equal(bareEmbedded.exitInfo.signal, null, 'bare embedded self-test was killed by a signal')
    assert.equal(bareEmbedded.exitInfo.code, 0, `bare embedded self-test failed\nstdout:\n${bareEmbedded.stdout}\nstderr:\n${bareEmbedded.stderr}`)
    assert.match(bareEmbedded.stdout, /emoon: self_test app=emoon-minimal-electron-app entry=main\.js backend=headless-rgba8 size=320x200 rect_ok=true cmd_count=[1-9]\d* bg_pixel_ok=true/, 'bare runtime without --app-dir still runs the embedded VFS self-test')
    assert.match(bareEmbedded.stdout, /emoon: clean ordered shutdown complete/)
    assert.doesNotMatch(bareEmbedded.stdout, /invalid distribution/)
    assert.equal(existsSync(path.join(bareNoArgsEnv.home, 'Library', 'Caches', 'emoon')), false, 'bare no-args must not create a packed cache')
    assert.deepEqual(residualProcesses(options.runtime), [], 'bare no-args self-test left emoon processes behind')
    evidence.runs.bareNoArgsSelfTest = {
      exit: bareEmbedded.exitInfo, stdout: bareEmbedded.stdout, stderr: bareEmbedded.stderr,
    }
    ok('bare runtime without --app-dir still runs the embedded VFS minimal app self-test (exit 0, embedded VFS rendered, no cache created)')

    async function corruptVariant(name, offset, expectProbeMessage) {
      const dir = path.join(root, name)
      mkdirSync(dir)
      const file = path.join(dir, 'emoon')
      copyFileSync(packedOut, file)
      chmodSync(file, 0o755)
      flipByteAt(file, offset)
      mustRun('/usr/bin/codesign', ['--force', '--sign', '-', file], `${name}: ad-hoc re-sign after corruption`)
      mustRun('/usr/bin/codesign', ['--verify', '--strict', file], `${name}: code signature must verify after re-sign`)
      const probe = run(options.probe, ['--probe', file], { timeout: 60000 })
      assert.equal(probe.status, 1, `${name}: strict probe must reject corrupted carrier`)
      assert.match(probe.stderr, /invalid packed image/, `${name}: strict probe stderr`)
      assert.doesNotMatch(probe.stderr, /\bbare\b/, `${name}: strict probe must not classify corrupt carrier as bare`)
      assert.match(probe.stderr, expectProbeMessage, `${name}: probe reason`)
      const localEnv = makeRuntimeEnv(root, name)
      const result = await runRuntime({
        exe: file, env: localEnv.env, cwd: dir, label: name, probeHelper, evidenceDir,
      })
      assert.equal(result.spawnError, null)
      assert.equal(result.timedOut, false)
      assert.equal(result.exitInfo.signal, null, `${name}: corrupt carrier must reach runtime error exit, not crash by signal`)
      assert.equal(result.exitInfo.code, 1, `${name}: corrupt packed carrier must exit 1\nstdout:\n${result.stdout}\nstderr:\n${result.stderr}`)
      assert.match(result.stdout, /emoon: invalid distribution or extraction failure/, `${name}: runtime must report invalid distribution`)
      assert.doesNotMatch(result.stdout, /MAC_WINDOW_APP_LOADED|emoon: app '.*' exited cleanly|managed window/, `${name}: corrupt carrier must not launch app as bare`)
      assert.equal(existsSync(path.join(localEnv.home, 'Library', 'Caches', 'emoon', 'packed-v2', key)), false, `${name}: corrupt carrier must not publish the extracted cache root`)
      assert.deepEqual(residualProcesses(file), [], `${name}: left emoon processes behind`)
      ok(`${name}: re-signed corrupt Mach-O passes codesign --verify --strict but strict probe rejects (${probe.stderr.trim()}) and runtime exits 1 with "${result.stdout.trim().split('\n')[0]}" without launching a window or publishing cache`)
      return { offset, probe: probe.stderr.trim(), exit: result.exitInfo, stdout: result.stdout, stderr: result.stderr }
    }

    evidence.corrupt.payload = await corruptVariant('corrupt-payload', packedInspect.section.offset + 3, /invalid packed image/)
    evidence.corrupt.footer = await corruptVariant('corrupt-footer', packedInspect.section.offset + packedInspect.section.size - 256, /invalid packed image/)
    evidence.artifact = { size: statSync(packedOut).size, sha256: sha256File(packedOut), section_offset: packedInspect.section.offset, section_size: packedInspect.section.size, cache_key: key, relink_ms: relinkMs }
    passed = true

    if (options.out) {
      const outParent = path.dirname(options.out)
      mkdirSync(outParent, { recursive: true })
      const finalRelink = mustRun(process.execPath, [
        relinkTool, '--plan', planPath, '--dir', dist, '--out', options.out,
        '--emoon-pack', options.packer, '--emoon-unpack-probe', options.probe,
      ], 'final artifact relink', { timeout: 180000 })
      assert.ok(existsSync(options.out))
      mustRun('/usr/bin/codesign', ['--verify', '--strict', options.out], 'final artifact codesign verification')
      assert.ok(inspectMachO(options.out).image.equals(expectedImage))
      assert.ok((statSync(options.out).mode & 0o111) !== 0)
      evidence.artifact.final = {
        path: options.out,
        size: statSync(options.out).size,
        sha256: sha256File(options.out),
        codesign_verify_strict: true,
        stdout: finalRelink.stdout.trim(),
      }
      ok(`final artifact published by fresh relink after PASS: ${options.out} (${statSync(options.out).size} bytes, sha256 ${sha256File(options.out).slice(0, 16)}...)`)
    }
  } finally {
    rmSync(root, { recursive: true, force: true })
    assert.equal(existsSync(root), false, `disposable test root was not removed: ${root}`)
  }
  evidence.finished_at = new Date().toISOString()
  evidence.checks_count = checks
  if (options.evidence) {
    writeFileSync(options.evidence, `${JSON.stringify(evidence, null, 2)}\n`)
  }
  console.log(`Macho relink Phase 6 PASS (${checks} checks); disposable HOME/TMPDIR/test root removed`)
}

try {
  await main()
} catch (error) {
  console.error(error?.stack || String(error))
  process.exitCode = 1
}

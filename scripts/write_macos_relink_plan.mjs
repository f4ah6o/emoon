#!/usr/bin/env node
// Generate the immutable relink inputs manifest for a built macOS arm64
// emoon runtime. Invoked by scripts/build_macos_runtime.sh after the cc
// wrapper captured the exact final link invocation.
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import crypto from 'node:crypto'
import { spawnSync } from 'node:child_process'

function fail(message) {
  console.error(`write_macos_relink_plan: ${message}`)
  process.exit(1)
}

function parseOptions(argv) {
  const options = {}
  for (let index = 0; index < argv.length; index += 1) {
    const flag = argv[index]
    if (!['--capture', '--out-dir', '--build-root', '--working-directory', '--source-executable', '--compiler', '--libnode-stage'].includes(flag)) {
      fail(`unknown argument: ${flag}`)
    }
    if (index + 1 >= argv.length) fail(`missing value for ${flag}`)
    options[flag.slice(2)] = argv[++index]
  }
  for (const required of ['capture', 'out-dir', 'build-root', 'working-directory', 'source-executable', 'compiler']) {
    if (!options[required]) fail(`missing --${required}`)
  }
  return options
}

function run(command, args) {
  const result = spawnSync(command, args, { encoding: 'utf8' })
  return result.status === 0 ? result.stdout.trim() : ''
}

function shellQuote(value) {
  if (/^[A-Za-z0-9_./:=+,-]+$/.test(value)) return value
  return `'${value.replaceAll("'", "'\\''")}'`
}

function sha256File(file, offset = 0, length = -1) {
  return new Promise((resolve, reject) => {
    const hash = crypto.createHash('sha256')
    const stream = fs.createReadStream(file, length >= 0 ? { start: offset, end: offset + length - 1 } : {})
    stream.on('error', reject)
    stream.on('data', (chunk) => hash.update(chunk))
    stream.on('end', () => resolve(hash.digest('hex')))
  })
}

async function mapLimit(items, limit, worker) {
  const results = new Array(items.length)
  let next = 0
  async function runWorker() {
    while (next < items.length) {
      const index = next
      next += 1
      results[index] = await worker(items[index], index)
    }
  }
  await Promise.all(Array.from({ length: Math.min(limit, items.length) }, runWorker))
  return results
}

const options = parseOptions(process.argv.slice(2))
const workingDirectory = fs.realpathSync(options['working-directory'])
const buildRoot = fs.realpathSync(options['build-root'])
const sourceExecutable = path.resolve(options['source-executable'])
const compiler = path.resolve(options.compiler)
const capturePath = path.resolve(options.capture)
const outDir = path.resolve(options['out-dir'])

if (!fs.existsSync(capturePath)) fail(`final link capture is missing: ${capturePath}`)
const rawBytes = fs.readFileSync(capturePath)
if (rawBytes.length === 0 || rawBytes[rawBytes.length - 1] !== 0) fail('final link capture is not NUL-terminated')
const argv = []
let start = 0
for (let index = 0; index < rawBytes.length; index += 1) {
  if (rawBytes[index] === 0) {
    argv.push(rawBytes.subarray(start, index).toString('utf8'))
    start = index + 1
  }
}
if (argv.length < 5) fail('final link capture is too short')
if (argv[0] !== compiler) fail(`captured compiler ${argv[0]} differs from --compiler ${compiler}`)

const outputIndexes = []
for (let index = 0; index < argv.length; index += 1) {
  if (argv[index] === '-o') outputIndexes.push(index)
}
if (outputIndexes.length !== 1 || outputIndexes[0] + 1 >= argv.length) fail('expected exactly one -o <output> in captured link invocation')
const outputIndex = outputIndexes[0]
const outputArgument = argv[outputIndex + 1]
if (path.resolve(workingDirectory, outputArgument) !== sourceExecutable) {
  fail(`captured output ${outputArgument} differs from --source-executable ${sourceExecutable}`)
}
const linkArguments = argv.slice(1).filter((_, index) => {
  const actual = index + 1
  return actual !== outputIndex && actual !== outputIndex + 1
})
if (linkArguments.includes('-o')) fail('link arguments still contain -o')
if (linkArguments.includes('-c')) fail('captured invocation is not a final link')
if (linkArguments.includes('-sectcreate')) fail('bare source link already contains -sectcreate; refusing to build an ambiguous relink plan')

const header = fs.readFileSync(sourceExecutable)
if (header.length < 32 || header.readUInt32LE(0) !== 0xfeedfacf || header.readUInt32LE(4) !== 0x0100000c) {
  fail('source executable is not a thin little-endian arm64 Mach-O')
}

const sysrootIndex = linkArguments.indexOf('-isysroot')
let sdkRoot = ''
if (sysrootIndex >= 0 && sysrootIndex + 1 < linkArguments.length) sdkRoot = linkArguments[sysrootIndex + 1]

const responseTokenPath = path.join(path.dirname(capturePath), 'final-link-node-response.txt')
let responseToken = ''
if (fs.existsSync(responseTokenPath)) responseToken = fs.readFileSync(responseTokenPath, 'utf8').trim()
const libnodeStage = options['libnode-stage'] ? fs.realpathSync(options['libnode-stage']) : ''

const fileArguments = new Map()
const frameworks = []
const libraries = []
const linkerSearchPaths = []
const linkerOptions = []
for (let index = 0; index < linkArguments.length; index += 1) {
  const arg = linkArguments[index]
  if (arg === '-framework' && index + 1 < linkArguments.length) {
    frameworks.push(linkArguments[index + 1])
    linkerOptions.push(arg, linkArguments[index + 1])
    index += 1
    continue
  }
  if (arg === '-isysroot' && index + 1 < linkArguments.length) {
    linkerOptions.push(arg, linkArguments[index + 1])
    index += 1
    continue
  }
  if (arg.startsWith('-L') && arg.length > 2) {
    linkerSearchPaths.push(arg.slice(2))
    linkerOptions.push(arg)
    continue
  }
  if (arg.startsWith('-l') && arg.length > 2) {
    libraries.push(arg)
    linkerOptions.push(arg)
    continue
  }
  if (arg.startsWith('-')) {
    linkerOptions.push(arg)
    continue
  }
  const absolute = path.resolve(workingDirectory, arg)
  let stat
  try {
    stat = fs.statSync(absolute)
  } catch {
    fail(`link input does not exist: ${arg}`)
  }
  if (!stat.isFile()) fail(`link input is not a regular file: ${arg}`)
  fileArguments.set(arg, { argument: arg, absolute, stat })
}

const responseArchives = []
if (responseToken) {
  for (const arg of linkArguments) {
    const info = fileArguments.get(arg)
    if (!info) continue
    if (libnodeStage && info.stat.isFile() && arg.startsWith(path.join(libnodeStage, 'lib') + path.sep) && arg.endsWith('.a')) {
      responseArchives.push(arg)
    }
  }
  if (responseArchives.length === 0) fail('node response token was captured but no expanded libnode archives were found')
}

const inputs = await mapLimit([...fileArguments.values()], 4, async (entry) => {
  const resolvedPath = fs.realpathSync(entry.absolute)
  const sha256 = await sha256File(resolvedPath)
  const kind = entry.argument.endsWith('.o')
    ? 'object'
    : entry.argument.endsWith('.a')
      ? 'static_library'
      : entry.argument.includes('.dylib') || entry.argument.includes('.tbd')
        ? 'dynamic_library'
        : 'link_input'
  return {
    kind,
    argument: entry.argument,
    path: entry.absolute,
    resolved_path: resolvedPath,
    size: entry.stat.size,
    mode: `0${(entry.stat.mode & 0o777).toString(8).padStart(3, '0')}`,
    sha256,
  }
})

const sourceStat = fs.statSync(sourceExecutable)
const sourceSha = await sha256File(sourceExecutable)
const sdkVersion = sdkRoot
  ? run('/usr/bin/xcrun', ['--sdk', 'macosx', '--show-sdk-version']) || path.basename(sdkRoot)
  : ''
const sdkBuild = sdkRoot
  ? run('/usr/bin/xcrun', ['--sdk', 'macosx', '--show-sdk-build-version'])
  : ''
const hostInfo = {
  os: run('/usr/bin/sw_vers', ['-productName']) || os.type(),
  os_version: run('/usr/bin/sw_vers', ['-productVersion']),
  os_build: run('/usr/bin/sw_vers', ['-buildVersion']),
  arch: os.arch(),
}
const xcodeVersion = run('/usr/bin/xcodebuild', ['-version'])

const plan = {
  schema: 'emoon.macos-arm64.relink-plan',
  version: 1,
  generated_by: 'scripts/write_macos_relink_plan.mjs',
  host: hostInfo,
  toolchain: {
    compiler,
    compiler_version: run(compiler, ['--version']),
    sdk_root: sdkRoot,
    sdk_version: sdkVersion,
    sdk_build: sdkBuild,
    xcode_version: xcodeVersion,
  },
  working_directory: workingDirectory,
  build_root: buildRoot,
  source_executable: {
    path: sourceExecutable,
    size: sourceStat.size,
    mode: `0${(sourceStat.mode & 0o777).toString(8).padStart(3, '0')}`,
    sha256: sourceSha,
  },
  output_argument: outputArgument,
  compiler_argv_prefix: [compiler],
  link_arguments: linkArguments,
  payload_section: {
    segment: '__EMOON',
    section: '__packed',
    inject_arguments: ['-sectcreate', '__EMOON', '__packed', '<image>'],
  },
  linker_options: linkerOptions,
  frameworks,
  libraries,
  linker_search_paths: linkerSearchPaths,
  inputs,
  response_expansions: responseToken
    ? [
        {
          token: responseToken,
          origin: 'scripts/build_macos_runtime.sh cc wrapper expands libnode static archives',
          expanded_arguments: responseArchives,
        },
      ]
    : [],
  notes: [
    'Original link arguments are preserved in order in link_arguments, excluding the compiler path and -o <output>.',
    'Relink invokes compiler + link_arguments + -sectcreate __EMOON __packed <image> -o <staged-output>.',
    'link-argv.nul is the raw NUL-delimited argv captured from the final cc invocation.',
  ],
}

fs.mkdirSync(outDir, { recursive: true })
const rawOut = path.join(outDir, 'link-argv.nul')
const commandOut = path.join(outDir, 'link-command.txt')
const planOut = path.join(outDir, 'plan.json')
fs.writeFileSync(rawOut, rawBytes, { mode: 0o600 })
fs.writeFileSync(commandOut, `${[compiler, ...linkArguments, '-o', sourceExecutable].map(shellQuote).join(' ')}\n`, { mode: 0o600 })
fs.writeFileSync(planOut, `${JSON.stringify(plan, null, 2)}\n`, { mode: 0o600 })

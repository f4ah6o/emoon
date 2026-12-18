import { createHash } from 'node:crypto'
import { chmodSync, closeSync, copyFileSync, lstatSync, mkdirSync, openSync,
  readdirSync, readFileSync, readSync, realpathSync, renameSync, rmSync, statSync,
  writeFileSync } from 'node:fs'
import { basename, dirname, isAbsolute, join, relative, resolve, sep } from 'node:path'
import { pathToFileURL } from 'node:url'

const usage = [
  'Usage: node scripts/stage_electron_dist.mjs --dir INPUT --out FRESH_OUTPUT --asar /absolute/path/to/asar.js',
  '       [--platform auto|linux|macos] [--helper /path/to/helper] [--dry-run] [--metadata /path/to/report.json]',
  '',
  'INPUT is either an Electron linux-unpacked directory or a macOS .app bundle',
  '(also accepts the bundle\'s Contents/Resources directory). The staged output',
  'uses the emoon distribution contract <out>/resources/app. Electron and',
  'Chromium runtime binaries/frameworks are never staged.',
].join('\n')

function parseArgs(argv) {
  const valueFlags = new Set(['--dir', '--out', '--asar', '--platform', '--helper', '--metadata'])
  const booleanFlags = new Set(['--dry-run'])
  const result = {}
  for (let i = 0; i < argv.length;) {
    const flag = argv[i]
    if (booleanFlags.has(flag)) {
      if (result[flag] !== undefined) throw Error(`duplicate ${flag}`)
      result[flag] = true
      i += 1
      continue
    }
    if (!valueFlags.has(flag)) throw Error(usage)
    const value = argv[i + 1]
    if (value === undefined || value.startsWith('--')) throw Error(usage)
    if (result[flag] !== undefined) throw Error(`duplicate ${flag}`)
    result[flag] = value
    i += 2
  }
  if (!result['--dir'] || !result['--asar']) throw Error(usage)
  const dryRun = result['--dry-run'] === true
  if (!dryRun && !result['--out']) throw Error(usage)
  const platform = result['--platform'] ?? 'auto'
  if (!['auto', 'linux', 'macos'].includes(platform)) throw Error('--platform must be auto, linux, or macos')
  return {
    dir: result['--dir'],
    out: result['--out'],
    asar: result['--asar'],
    platform,
    helper: result['--helper'],
    metadata: result['--metadata'],
    dryRun,
  }
}

function insideOrEqual(parent, child) {
  const rel = relative(parent, child)
  return rel === '' || (rel !== '..' && !rel.startsWith('..' + sep) && !isAbsolute(rel))
}

function pathExists(path) {
  try {
    lstatSync(path)
    return true
  } catch (error) {
    if (error?.code === 'ENOENT') return false
    throw error
  }
}

function readExact(fd, buffer, position) {
  let offset = 0
  while (offset < buffer.length) {
    const count = readSync(fd, buffer, offset, buffer.length - offset, position + offset)
    if (count === 0) throw Error('unexpected end of file')
    offset += count
  }
}

function sha256File(path) {
  const hash = createHash('sha256')
  const fd = openSync(path, 'r')
  try {
    const chunk = Buffer.alloc(1024 * 1024)
    let position = 0
    for (;;) {
      const count = readSync(fd, chunk, 0, chunk.length, position)
      if (count === 0) break
      hash.update(chunk.subarray(0, count))
      position += count
    }
  } finally {
    closeSync(fd)
  }
  return hash.digest('hex')
}

function scanTree(root) {
  const entries = []
  function walk(abs, rel) {
    const stat = lstatSync(abs)
    const type = stat.isDirectory() ? 'directory' : stat.isFile() ? 'file' :
      stat.isSymbolicLink() ? 'symlink' : null
    if (!type) throw Error(`unsupported file type: ${rel || '.'}`)
    entries.push({ abs, rel, type, mode: stat.mode, size: type === 'file' ? stat.size : 0 })
    if (type === 'directory') {
      const names = readdirSync(abs).sort()
      for (const name of names) walk(join(abs, name), rel ? rel + '/' + name : name)
    }
  }
  walk(root, '')
  return entries
}

function validateLinks(root, entries) {
  for (const entry of entries) {
    if (entry.type !== 'symlink') continue
    let target
    try {
      target = realpathSync.native(entry.abs)
    } catch (error) {
      if (error?.code === 'ELOOP') throw Error(`link cycle: ${entry.rel}`)
      if (error?.code === 'ENOENT') throw Error(`missing link: ${entry.rel}`)
      throw Error(`invalid link ${entry.rel}: ${error.message}`)
    }
    if (!insideOrEqual(root, target)) throw Error(`outside link: ${entry.rel}`)
    const targetStat = statSync(entry.abs)
    if (targetStat.isDirectory()) {
      const parent = realpathSync.native(dirname(entry.abs))
      if (insideOrEqual(target, parent)) throw Error(`link cycle: ${entry.rel}`)
    }
  }
}

function hasElfMagic(path) {
  let fd
  try {
    fd = openSync(path, 'r')
    const magic = Buffer.alloc(4)
    return readSync(fd, magic, 0, 4, 0) === 4 &&
      magic[0] === 0x7f && magic[1] === 0x45 && magic[2] === 0x4c && magic[3] === 0x46
  } catch {
    return false
  } finally {
    if (fd !== undefined) closeSync(fd)
  }
}

function detectElectronExecutable(entries) {
  const helpers = new Set(['chrome-sandbox', 'chrome_crashpad_handler', 'crashpad_handler'])
  const sharedLibrary = /\.so(\..*)?$/
  const candidates = entries.filter(entry => entry.rel && !entry.rel.includes('/') &&
    entry.type === 'file' && (entry.mode & 0o111) !== 0 && !helpers.has(entry.rel) &&
    !sharedLibrary.test(entry.rel))
  if (candidates.length === 1) return candidates[0].rel
  if (candidates.length > 1) {
    const upstream = candidates.filter(entry => entry.rel === 'electron')
    if (upstream.length === 1) return upstream[0].rel
    const elf = candidates.filter(entry => hasElfMagic(entry.abs))
    if (elf.length === 1) return elf[0].rel
  }
  if (candidates.length === 0) throw Error('missing Electron executable in linux-unpacked root')
  throw Error('ambiguous Electron executable in linux-unpacked root')
}

const CPU_TYPE_ARM64 = 0x0100000c
const CPU_TYPE_X86_64 = 0x01000007

function cpuName(cpuType) {
  if (cpuType === CPU_TYPE_ARM64) return 'arm64'
  if (cpuType === CPU_TYPE_X86_64) return 'x86_64'
  return `0x${(cpuType >>> 0).toString(16)}`
}

function readMachOInfo(path) {
  let fd
  try {
    fd = openSync(path, 'r')
    const header = Buffer.alloc(4096)
    const count = readSync(fd, header, 0, header.length, 0)
    if (count < 8) return { format: 'other', archs: [] }
    const leMagic = header.readUInt32LE(0)
    if (leMagic === 0xfeedfacf || leMagic === 0xfeedface) {
      if (count < 8) return { format: 'other', archs: [] }
      return { format: 'mach-o', archs: [cpuName(header.readUInt32LE(4))] }
    }
    const beMagic = header.readUInt32BE(0)
    if (beMagic === 0xcafebabe || beMagic === 0xcafebabf) {
      const nfat = header.readUInt32BE(4)
      if (nfat === 0 || nfat > 64) return { format: 'other', archs: [] }
      const entrySize = beMagic === 0xcafebabf ? 32 : 20
      const archs = []
      for (let i = 0; i < nfat; i += 1) {
        const offset = 8 + i * entrySize
        if (offset + 4 > count) break
        archs.push(cpuName(header.readUInt32BE(offset)))
      }
      return { format: 'fat', archs }
    }
    return { format: 'other', archs: [] }
  } catch {
    return { format: 'other', archs: [] }
  } finally {
    if (fd !== undefined) closeSync(fd)
  }
}

function detectNodeApi(path) {
  const buffer = readFileSync(path)
  return {
    nodeApi: buffer.includes(Buffer.from('napi_register_module_v1', 'latin1')),
    legacyNodeModule: buffer.includes(Buffer.from('node_module_register', 'latin1')),
  }
}

function detectForeignBinaryFormat(path) {
  let fd
  try {
    fd = openSync(path, 'r')
    const magic = Buffer.alloc(4)
    if (readSync(fd, magic, 0, 4, 0) < 2) return 'other'
    if (magic[0] === 0x4d && magic[1] === 0x5a) return 'pe'
    if (magic[0] === 0x7f && magic[1] === 0x45 && magic[2] === 0x4c && magic[3] === 0x46) return 'elf'
    return 'other'
  } catch {
    return 'other'
  } finally {
    if (fd !== undefined) closeSync(fd)
  }
}

// Packages may ship prebuilt addons for every platform (for example
// prebuilds/darwin-arm64, darwin-x64, win32-x64). Only the darwin-arm64
// selection is loadable by this macOS arm64 distribution; the others are
// inert package data, recorded separately instead of being treated as active
// native modules.
function isForeignPrebuild(rel) {
  return /(^|\/)(?:prebuilds|prebuilt)\/(?:darwin-x64|darwin-ia32|win32-[^/]+|linux-[^/]+|freebsd-[^/]+|android-[^/]+)\//.test(rel)
}

// Electron/Chromium runtime payloads that must never reach the staged
// distribution. License notices and application resources are not listed.
const ELECTRON_CHROMIUM_PATTERNS = [
  /(^|\/)Electron Framework\.framework(\/|$)/,
  /(^|\/)Electron\.app(\/|$)/,
  /(^|\/)Electron Helper[^/]*\.app(\/|$)/,
  /(^|\/)Chromium Embedded Framework\.framework(\/|$)/,
  /(^|\/)chrome_crashpad_handler$/,
  /(^|\/)chrome-sandbox$/,
  /(^|\/)libffmpeg\.(?:dylib|so)$/,
  /(^|\/)libEGL\.dylib$/,
  /(^|\/)libGLESv2\.dylib$/,
  /(^|\/)libvk_swiftshader\.dylib$/,
  /(^|\/)vk_swiftshader_icd\.json$/,
  /(^|\/)icudtl\.dat$/,
  /(^|\/)v8_context_snapshot\.bin$/,
  /(^|\/)snapshot_blob\.bin$/,
  /(^|\/)(?:resources|chrome_100_percent|chrome_200_percent)\.pak$/,
  /(^|\/)electron\.icns$/,
  // Electron's fallback/default application archive is not the staged app.
  /(^|\/)default_app\.asar$/,
]

function isElectronChromiumRuntimePath(rel) {
  const normalized = rel.replaceAll('\\', '/')
  return ELECTRON_CHROMIUM_PATTERNS.some(pattern => pattern.test(normalized))
}

const LICENSE_FILE = /(?:^|[.\-_])(?:licen[cs]es?|copying|notice)(?:$|[.\-_])/i

function isLicensePath(rel) {
  const name = rel.slice(rel.lastIndexOf('/') + 1)
  return LICENSE_FILE.test(name) || /\.license$/i.test(name)
}

function readAsarHeader(archive) {
  const fd = openSync(archive, 'r')
  try {
    const prefix = Buffer.alloc(8)
    readExact(fd, prefix, 0)
    if (prefix.readUInt32LE(0) !== 4) throw Error('invalid app.asar header')
    const headerSize = prefix.readUInt32LE(4)
    const archiveSize = statSync(archive).size
    if (headerSize < 8 || headerSize > archiveSize - 8) throw Error('invalid app.asar header')
    const headerBuffer = Buffer.alloc(headerSize)
    readExact(fd, headerBuffer, 8)
    const jsonLength = headerBuffer.readUInt32LE(4)
    if (jsonLength > headerSize - 8) throw Error('invalid app.asar header')
    let header
    try {
      header = JSON.parse(headerBuffer.toString('utf8', 8, 8 + jsonLength))
    } catch {
      throw Error('invalid app.asar header')
    }
    return header
  } finally {
    closeSync(fd)
  }
}

function isRecord(value) {
  return value !== null && typeof value === 'object' && !Array.isArray(value)
}

function collectArchiveEntries(header) {
  if (!isRecord(header) || !isRecord(header.files)) throw Error('invalid app.asar header')
  const entries = []
  function validateSegment(name, path) {
    if (!name || name === '.' || name === '..' || name.includes('/') || name.includes('\\') || name.includes('\0'))
      throw Error(`escaping path in resources/app.asar: /${path}`)
  }
  function walk(files, parts) {
    for (const [name, node] of Object.entries(files)) {
      const pathParts = [...parts, name]
      const path = pathParts.join('/')
      validateSegment(name, path)
      if (!isRecord(node)) throw Error(`invalid app.asar entry: /${path}`)
      const hasFiles = Object.hasOwn(node, 'files')
      const hasLink = Object.hasOwn(node, 'link')
      if (hasFiles && hasLink) throw Error(`invalid app.asar entry: /${path}`)
      if (hasFiles) {
        if (!isRecord(node.files)) throw Error(`invalid app.asar directory: /${path}`)
        entries.push({ path, type: 'directory', node })
        walk(node.files, pathParts)
      } else if (hasLink) {
        if (typeof node.link !== 'string') throw Error(`invalid app.asar link: /${path}`)
        entries.push({ path, type: 'link', node })
      } else {
        entries.push({ path, type: 'file', node })
      }
    }
  }
  walk(header.files, [])
  return entries
}

function tagged(kind, message) {
  const error = Error(message)
  error.kind = kind
  return error
}

function validateArchive(header, unpackedRoot) {
  const entries = collectArchiveEntries(header)

  function normalizeArchiveLink(link) {
    if (!link || link.startsWith('/') || link.startsWith('\\') || /^[A-Za-z]:[\\/]/.test(link))
      throw tagged('outside', 'archive link target escapes the package root')
    const parts = []
    for (const part of link.split(/[\\/]+/)) {
      if (!part || part === '.') continue
      if (part === '..') throw tagged('escaping', 'archive link target contains ..')
      if (part.includes('\0')) throw tagged('escaping', 'archive link target contains NUL')
      parts.push(part)
    }
    if (parts.length === 0) throw tagged('missing', 'archive link target is empty')
    return parts.join('/')
  }

  function lookupRaw(path, depth = 0, visited = new Set()) {
    if (depth > 40) throw tagged('cycle', 'too many archive link levels')
    let node = { files: header.files }
    const parts = path === '' ? [] : path.split('/')
    for (let i = 0; i < parts.length; i++) {
      if (!isRecord(node) || !isRecord(node.files) || !Object.hasOwn(node.files, parts[i]))
        throw tagged('missing', 'archive link target does not exist')
      node = node.files[parts[i]]
      if (!isRecord(node)) throw tagged('missing', 'archive link target is invalid')
      if (i < parts.length - 1 && Object.hasOwn(node, 'link')) {
        const target = normalizeArchiveLink(node.link)
        const rest = parts.slice(i + 1).join('/')
        const rewritten = rest ? target + '/' + rest : target
        if (visited.has(rewritten)) throw tagged('cycle', 'circular archive link')
        visited.add(rewritten)
        return lookupRaw(rewritten, depth + 1, visited)
      }
    }
    return node
  }

  function resolveTerminal(path) {
    let current = path
    const seen = new Set()
    for (let depth = 0; depth < 40; depth++) {
      if (seen.has(current)) throw tagged('cycle', 'circular archive link')
      seen.add(current)
      const node = lookupRaw(current)
      if (!Object.hasOwn(node, 'link')) return node
      current = normalizeArchiveLink(node.link)
    }
    throw tagged('cycle', 'too many archive link levels')
  }

  const labels = {
    outside: 'outside link',
    escaping: 'escaping path',
    missing: 'missing link',
    cycle: 'link cycle',
  }
  for (const entry of entries) {
    if (entry.type !== 'link') continue
    try {
      resolveTerminal(entry.path)
    } catch (error) {
      if (labels[error.kind]) throw Error(`archive ${labels[error.kind]} at /${entry.path}`)
      throw error
    }
  }

  let packageJson
  try {
    packageJson = resolveTerminal('package.json')
  } catch (error) {
    if (error.kind === 'missing') throw Error('missing app/package.json in resources/app.asar')
    if (labels[error.kind]) throw Error(`archive ${labels[error.kind]} at /package.json`)
    throw error
  }
  if (Object.hasOwn(packageJson, 'files')) throw Error('app/package.json must be a file')

  for (const entry of entries) {
    if (entry.type !== 'file' || !entry.node.unpacked) continue
    const unpacked = join(unpackedRoot, ...entry.path.split('/'))
    let stat
    try {
      stat = statSync(unpacked)
    } catch (error) {
      if (error?.code === 'ENOENT') throw Error(`missing unpacked file for app.asar entry /${entry.path}`)
      throw error
    }
    if (!stat.isFile()) throw Error(`unpacked app.asar entry is not a file: /${entry.path}`)
  }
  return entries
}

function inodeKey(stat) {
  return `${stat.dev}:${stat.ino}`
}

function copyTree(root, output, skipped, blockedInodes) {
  function copyNode(source, destination, rel, depth) {
    if (rel && skipped.has(rel)) return
    if (depth > 1024) throw Error(`link cycle while copying: ${rel}`)
    const stat = lstatSync(source)
    if (stat.isSymbolicLink()) return copyResolved(source, destination, rel, depth + 1)
    if (stat.isDirectory()) return copyDirectory(source, destination, rel, stat.mode, depth)
    if (stat.isFile()) {
      if (!blockedInodes.has(inodeKey(stat))) {
        copyFileSync(source, destination)
        chmodSync(destination, stat.mode & 0o777)
      }
      return
    }
    throw Error(`unsupported file type: ${rel || '.'}`)
  }
  function copyDirectory(source, destination, rel, mode, depth) {
    if (rel) mkdirSync(destination)
    const names = readdirSync(source).sort()
    for (const name of names) {
      copyNode(join(source, name), join(destination, name), rel ? rel + '/' + name : name, depth + 1)
    }
    chmodSync(destination, mode & 0o777)
  }
  function copyResolved(source, destination, rel, depth) {
    if (rel && skipped.has(rel)) return
    const stat = statSync(source)
    if (stat.isDirectory()) return copyDirectory(source, destination, rel, stat.mode, depth)
    if (stat.isFile()) {
      if (!blockedInodes.has(inodeKey(stat))) {
        copyFileSync(source, destination)
        chmodSync(destination, stat.mode & 0o777)
      }
      return
    }
    throw Error(`unsupported link target: ${rel}`)
  }
  copyNode(root, output, '', 0)
}

function restoreExecutableModes(entries, unpackedRoot, appOutput) {
  for (const entry of entries) {
    if (entry.type !== 'file') continue
    const destination = join(appOutput, ...entry.path.split('/'))
    if (entry.node.unpacked) {
      const source = join(unpackedRoot, ...entry.path.split('/'))
      chmodSync(destination, statSync(source).mode & 0o777)
    } else if (entry.node.executable) {
      chmodSync(destination, statSync(destination).mode | 0o111)
    }
  }
}

async function loadAsarModule(path) {
  if (!isAbsolute(path)) throw Error('--asar must be an absolute path')
  if (!statSync(path).isFile()) throw Error('--asar must be a JavaScript file')
  const imported = await import(pathToFileURL(path).href)
  const asar = imported.default ?? imported
  if (typeof asar.extractAll !== 'function') throw Error('--asar module does not export extractAll')
  return asar
}

function detectInputLayout(args) {
  const input = realpathSync.native(args.dir)
  if (!statSync(input).isDirectory()) throw Error('--dir must be a directory')
  let appBundle = null
  let resources = null
  const base = basename(input)
  if (base.endsWith('.app') && pathExists(join(input, 'Contents'))) {
    appBundle = input
    resources = join(input, 'Contents', 'Resources')
  } else if (base === 'Resources' && basename(dirname(input)) === 'Contents' &&
    dirname(input).endsWith('.app/Contents') && pathExists(join(dirname(dirname(input)), 'Contents'))) {
    appBundle = dirname(dirname(input))
    resources = input
  } else if (base === 'Contents' && dirname(input).endsWith('.app')) {
    appBundle = dirname(input)
    resources = join(input, 'Resources')
  }
  const detected = resources !== null ? 'macos' : 'linux'
  if (args.platform !== 'auto' && args.platform !== detected) {
    throw Error(`--platform ${args.platform} does not match input layout (${detected})`)
  }
  if (detected === 'linux') {
    return { layout: 'linux', input, appBundle: null, resources: null, bundleContents: null }
  }
  if (!pathExists(resources)) throw Error(`missing macOS app resources directory: ${resources}`)
  const resourcesReal = realpathSync.native(resources)
  if (!statSync(resourcesReal).isDirectory()) throw Error('macOS app Resources is not a directory')
  return { layout: 'macos', input, appBundle, resources: resourcesReal, bundleContents: join(appBundle, 'Contents') }
}

function inspectOutput(output, layout, helperReport) {
  const entries = scanTree(output)
  validateLinks(output, entries)
  const files = entries.filter(entry => entry.type === 'file')
  const directories = entries.filter(entry => entry.type === 'directory')
  const bytes = files.reduce((sum, entry) => sum + entry.size, 0)

  const electronArtifacts = entries
    .filter(entry => entry.rel && isElectronChromiumRuntimePath(entry.rel))
    .map(entry => entry.rel)
  if (layout === 'macos' && electronArtifacts.length > 0) {
    throw Error(`staged distribution contains Electron/Chromium runtime artifact: ${electronArtifacts[0]}`)
  }

  const appRoot = join(output, 'resources', 'app')
  const packageJsonPath = join(appRoot, 'package.json')
  let packageStat
  try {
    packageStat = statSync(packageJsonPath)
  } catch {
    throw Error('missing app/package.json in materialized resources/app')
  }
  if (!packageStat.isFile()) throw Error('resources/app/package.json must be a file')
  let manifest
  try {
    manifest = JSON.parse(readFileSync(packageJsonPath, 'utf8'))
  } catch (error) {
    throw Error(`invalid resources/app/package.json: ${error.message}`)
  }
  if (!isRecord(manifest) || typeof manifest.main !== 'string' || manifest.main.length === 0)
    throw Error('resources/app/package.json has no main entry')
  const entryPath = resolve(appRoot, manifest.main)
  if (!insideOrEqual(appRoot, entryPath)) throw Error(`resources/app/package.json main escapes the app root: ${manifest.main}`)
  let entryStat
  try {
    entryStat = statSync(entryPath)
  } catch {
    throw Error(`missing application entry point: resources/app/${manifest.main}`)
  }
  if (!entryStat.isFile()) throw Error(`application entry point is not a file: resources/app/${manifest.main}`)

  const nativeModules = []
  for (const entry of files) {
    if (!entry.rel.endsWith('.node')) continue
    const macho = readMachOInfo(entry.abs)
    const api = detectNodeApi(entry.abs)
    if (layout === 'macos') {
      if (!macho.archs.includes('arm64')) {
        if (isForeignPrebuild(entry.rel)) {
          nativeModules.push({
            path: entry.rel,
            size: entry.size,
            format: macho.format === 'other' ? detectForeignBinaryFormat(entry.abs) : macho.format,
            archs: macho.archs,
            nodeApi: api.nodeApi,
            legacyNodeModule: api.legacyNodeModule,
            active: false,
            reason: 'foreign-platform prebuild; not selected on darwin-arm64',
          })
          continue
        }
        if (macho.format === 'other') throw Error(`native module is not a Mach-O binary: ${entry.rel}`)
        throw Error(`native module is not arm64: ${entry.rel} (${macho.archs.join(',') || macho.format})`)
      }
    }
    nativeModules.push({
      path: entry.rel,
      size: entry.size,
      format: macho.format,
      archs: macho.archs,
      nodeApi: api.nodeApi,
      legacyNodeModule: api.legacyNodeModule,
      active: true,
    })
  }

  const licenses = files.filter(entry => isLicensePath(entry.rel)).map(entry => entry.rel).sort()
  return {
    package: {
      name: typeof manifest.name === 'string' ? manifest.name : null,
      version: typeof manifest.version === 'string' ? manifest.version : null,
      main: manifest.main,
      type: typeof manifest.type === 'string' ? manifest.type : null,
      entryExists: true,
    },
    counts: { files: files.length, directories: directories.length, bytes },
    nativeModules,
    licenses: {
      count: licenses.length,
      sample: licenses.slice(0, 40),
    },
    electronChromiumArtifacts: electronArtifacts,
  }
}

function writeJsonAtomic(path, value) {
  const text = `${JSON.stringify(value, null, 2)}\n`
  const temporary = `${path}.tmp-${process.pid}`
  writeFileSync(temporary, text)
  renameSync(temporary, path)
}

async function stage(argv) {
  const args = parseArgs(argv)
  const asar = await loadAsarModule(args.asar)

  const layoutInfo = detectInputLayout(args)
  const { layout } = layoutInfo
  const input = layoutInfo.input
  const requestedOutput = args.out ? resolve(args.out) : null
  let output = null
  let outputParentReal = null
  if (requestedOutput) {
    const outputName = basename(requestedOutput)
    if (!outputName || outputName === '.' || outputName === '..') throw Error('--out must name a fresh output directory')
    const outputParent = dirname(requestedOutput)
    if (!pathExists(outputParent)) throw Error(`--out parent must be a directory: ${outputParent}`)
    outputParentReal = realpathSync.native(outputParent)
    if (!statSync(outputParentReal).isDirectory()) throw Error('--out parent must be a directory')
    output = join(outputParentReal, outputName)
    const containmentRoot = layout === 'macos' ? (layoutInfo.appBundle ?? layoutInfo.resources) : input
    if (insideOrEqual(containmentRoot, output)) throw Error('--out must be outside --dir')
    if (pathExists(output)) throw Error('--out already exists; expected a fresh output directory')
  }

  const resourcesRoot = layout === 'macos' ? layoutInfo.resources : input
  const archive = layout === 'macos' ? join(resourcesRoot, 'app.asar') : join(input, 'resources', 'app.asar')
  if (!pathExists(archive)) throw Error('missing resources/app.asar')
  const archiveStat = statSync(archive)
  if (!archiveStat.isFile()) throw Error('resources/app.asar must be a file')
  if (pathExists(join(resourcesRoot, layout === 'macos' ? 'app' : 'resources/app')))
    throw Error('resources/app must not exist alongside resources/app.asar')

  let electronExecutable = null
  const inputEntries = scanTree(resourcesRoot)
  validateLinks(resourcesRoot, inputEntries)
  if (layout === 'linux') {
    electronExecutable = detectElectronExecutable(inputEntries)
  }

  const unpackedRoot = layout === 'macos'
    ? join(resourcesRoot, 'app.asar.unpacked')
    : join(input, 'resources', 'app.asar.unpacked')
  const archiveEntries = validateArchive(readAsarHeader(archive), unpackedRoot)

  const skipped = new Set()
  const excludedResources = []
  if (layout === 'linux') {
    skipped.add('resources/app.asar')
    skipped.add(electronExecutable)
  } else {
    skipped.add('app.asar')
    for (const entry of inputEntries) {
      if (!entry.rel) continue
      if (isElectronChromiumRuntimePath(entry.rel)) {
        skipped.add(entry.rel)
        excludedResources.push({ path: `Contents/Resources/${entry.rel}`, reason: 'Electron/Chromium runtime artifact' })
      }
    }
  }

  let helperReport = null
  if (args.helper) {
    const helperSource = resolve(args.helper)
    let helperStat
    try {
      helperStat = statSync(helperSource)
    } catch {
      throw Error(`--helper not found: ${helperSource}`)
    }
    if (!helperStat.isFile()) throw Error(`--helper must be a regular file: ${helperSource}`)
    if ((helperStat.mode & 0o111) === 0) throw Error(`--helper must be executable: ${helperSource}`)
    const helperName = basename(helperSource)
    if (!/^[A-Za-z0-9._-]+$/.test(helperName) || helperName === '.' || helperName === '..')
      throw Error(`--helper has an unsupported file name: ${helperName}`)
    const helperMachO = readMachOInfo(helperSource)
    if (layout === 'macos' && (helperMachO.format === 'other' || !helperMachO.archs.includes('arm64')))
      throw Error(`--helper must be an arm64 Mach-O executable: ${helperSource}`)
    helperReport = {
      name: helperName,
      source: helperSource,
      stagedPath: `resources/helpers/${helperName}`,
      size: helperStat.size,
      mode: '0755',
      sha256: sha256File(helperSource),
      format: helperMachO.format,
      archs: helperMachO.archs,
    }
  }

  let metadataPath = null
  if (args.metadata) {
    metadataPath = resolve(args.metadata)
    const metadataParent = dirname(metadataPath)
    if (!pathExists(metadataParent) || !statSync(metadataParent).isDirectory())
      throw Error(`--metadata parent must be a directory: ${metadataParent}`)
    if (output && insideOrEqual(output, metadataPath))
      throw Error('--metadata must be outside the staged output directory')
    if (insideOrEqual(resourcesRoot, metadataPath) || (layout === 'macos' && insideOrEqual(layoutInfo.appBundle, metadataPath)))
      throw Error('--metadata must be outside --dir')
  }

  const archiveFileEntries = archiveEntries.filter(entry => entry.type === 'file')
  const report = {
    schema: 'emoon.electron-dist-stage',
    version: 1,
    layout,
    dryRun: args.dryRun === true,
    input: {
      given: args.dir,
      real: input,
      appBundle: layoutInfo.appBundle,
      resources: layout === 'macos' ? layoutInfo.resources : join(input, 'resources'),
      electronExecutable: layout === 'linux' ? electronExecutable : null,
    },
    output,
    asar: {
      path: archive,
      size: archiveStat.size,
      entries: archiveEntries.length,
      files: archiveFileEntries.length,
      unpackedFiles: archiveFileEntries.filter(entry => entry.node.unpacked).length,
    },
    excluded: layout === 'macos' ? {
      appBundleEntries: readdirSync(layoutInfo.bundleContents).sort()
        .filter(name => name !== 'Resources')
        .map(name => ({ path: `Contents/${name}`, reason: 'not part of the staged application resources; Electron/Chromium frameworks and the Electron executable are excluded' })),
      resources: excludedResources,
    } : {
      appBundleEntries: [],
      resources: [
        ...(electronExecutable ? [{ path: electronExecutable, reason: 'Electron executable; emoon is the runtime' }] : []),
        { path: 'resources/app.asar', reason: 'materialized into resources/app' },
      ],
    },
    helper: helperReport,
  }

  if (args.dryRun) {
    const planned = inputEntries.filter(entry => entry.rel && !skipped.has(entry.rel))
    const plannedFiles = planned.filter(entry => entry.type === 'file')
    report.planned = {
      copiedFiles: plannedFiles.length,
      copiedBytes: plannedFiles.reduce((sum, entry) => sum + entry.size, 0),
      extractedArchiveFiles: archiveFileEntries.length,
      helper: helperReport ? helperReport.stagedPath : null,
    }
    report.package = {
      name: null,
      version: null,
      main: null,
      entryExists: true,
      note: 'dry-run: package.json is validated inside app.asar; see asar.files',
    }
    report.counts = null
    report.nativeModules = []
    report.licenses = { count: 0, sample: [] }
    report.electronChromiumArtifacts = []
    if (metadataPath) writeJsonAtomic(metadataPath, report)
    process.stdout.write(`${JSON.stringify(report, null, 2)}\n`)
    return
  }

  mkdirSync(output)
  try {
    const blockedInodes = new Set([inodeKey(archiveStat)])
    if (layout === 'linux') {
      const executableStat = statSync(join(input, electronExecutable))
      blockedInodes.add(inodeKey(executableStat))
      copyTree(input, output, skipped, blockedInodes)
    } else {
      const outputResources = join(output, 'resources')
      mkdirSync(outputResources)
      copyTree(resourcesRoot, outputResources, skipped, blockedInodes)
    }
    const appOutput = join(output, 'resources', 'app')
    await asar.extractAll(archive, appOutput)
    restoreExecutableModes(archiveEntries, unpackedRoot, appOutput)

    if (helperReport) {
      const helpersDir = join(output, 'resources', 'helpers')
      mkdirSync(helpersDir, { recursive: true })
      const helperDestination = join(helpersDir, helperReport.name)
      copyFileSync(helperReport.source, helperDestination)
      chmodSync(helperDestination, 0o755)
      const stagedHelper = statSync(helperDestination)
      if (!stagedHelper.isFile() || (stagedHelper.mode & 0o111) === 0)
        throw Error(`staged helper is missing executable permission: ${helperReport.name}`)
      helperReport.stagedMode = `0${(stagedHelper.mode & 0o777).toString(8)}`
      helperReport.stagedBytes = stagedHelper.size
    }

    const inspected = inspectOutput(output, layout, helperReport)
    Object.assign(report, inspected)
    report.verification = {
      packageJson: 'resources/app/package.json',
      mainEntryExists: true,
      electronChromiumArtifactsAbsent: true,
      helperExecutable: helperReport ? true : null,
      activeNativeModules: inspected.nativeModules.filter(entry => entry.active !== false).length,
      inactiveForeignPrebuilds: inspected.nativeModules.filter(entry => entry.active === false).length,
      nativeModulesArchitectures: inspected.nativeModules.map(entry => ({ path: entry.path, archs: entry.archs, nodeApi: entry.nodeApi, active: entry.active })),
    }
    if (metadataPath) writeJsonAtomic(metadataPath, report)
    process.stdout.write(
      `staged ${layout} distribution at ${output}: ${inspected.counts.files} files, ${inspected.counts.bytes} bytes, ` +
      `${inspected.nativeModules.length} native modules, ${inspected.licenses.count} license files` +
      `${helperReport ? `, helper ${helperReport.stagedPath} (${helperReport.stagedMode})` : ''}\n`,
    )
  } catch (error) {
    rmSync(output, { recursive: true, force: true })
    throw error
  }
}

try {
  await stage(process.argv.slice(2))
} catch (error) {
  console.error(error?.message ?? String(error))
  process.exitCode = 1
}

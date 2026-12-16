import { chmodSync, closeSync, copyFileSync, lstatSync, mkdirSync, openSync,
  readdirSync, readSync, realpathSync, rmSync, statSync } from 'node:fs'
import { basename, dirname, isAbsolute, join, relative, resolve, sep } from 'node:path'
import { pathToFileURL } from 'node:url'

const usage = 'Usage: node scripts/stage_electron_dist.mjs --dir LINUX_UNPACKED --out FRESH_OUTPUT --asar /absolute/path/to/asar.js'

function parseArgs(argv) {
  const result = {}
  for (let i = 0; i < argv.length; i += 2) {
    const flag = argv[i]
    const value = argv[i + 1]
    if (!['--dir', '--out', '--asar'].includes(flag) || value === undefined || value.startsWith('--'))
      throw Error(usage)
    if (result[flag] !== undefined) throw Error(`duplicate ${flag}`)
    result[flag] = value
  }
  if (!result['--dir'] || !result['--out'] || !result['--asar']) throw Error(usage)
  return { dir: result['--dir'], out: result['--out'], asar: result['--asar'] }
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

function scanTree(root) {
  const entries = []
  function walk(abs, rel) {
    const stat = lstatSync(abs)
    const type = stat.isDirectory() ? 'directory' : stat.isFile() ? 'file' :
      stat.isSymbolicLink() ? 'symlink' : null
    if (!type) throw Error(`unsupported file type: ${rel || '.'}`)
    entries.push({ abs, rel, type, mode: stat.mode })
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

async function stage(argv) {
  const args = parseArgs(argv)
  const asar = await loadAsarModule(args.asar)

  const input = realpathSync.native(args.dir)
  if (!statSync(input).isDirectory()) throw Error('--dir must be a linux-unpacked directory')

  const requestedOutput = resolve(args.out)
  const outputName = basename(requestedOutput)
  if (!outputName || outputName === '.' || outputName === '..') throw Error('--out must name a fresh output directory')
  const outputParent = realpathSync.native(dirname(requestedOutput))
  if (!statSync(outputParent).isDirectory()) throw Error('--out parent must be a directory')
  const output = join(outputParent, outputName)
  if (insideOrEqual(input, output)) throw Error('--out must be outside --dir')
  if (pathExists(output)) throw Error('--out already exists; expected a fresh output directory')

  const entries = scanTree(input)
  validateLinks(input, entries)
  const electronExecutable = detectElectronExecutable(entries)

  const archive = join(input, 'resources', 'app.asar')
  if (!pathExists(archive)) throw Error('missing resources/app.asar')
  const archiveStat = statSync(archive)
  if (!archiveStat.isFile()) throw Error('resources/app.asar must be a file')
  if (pathExists(join(input, 'resources', 'app')))
    throw Error('resources/app must not exist alongside resources/app.asar')

  const unpackedRoot = join(input, 'resources', 'app.asar.unpacked')
  const archiveEntries = validateArchive(readAsarHeader(archive), unpackedRoot)

  mkdirSync(output)
  try {
    const executableStat = statSync(join(input, electronExecutable))
    const blockedInodes = new Set([inodeKey(archiveStat), inodeKey(executableStat)])
    copyTree(input, output, new Set(['resources/app.asar', electronExecutable]), blockedInodes)
    const appOutput = join(output, 'resources', 'app')
    await asar.extractAll(archive, appOutput)
    restoreExecutableModes(archiveEntries, unpackedRoot, appOutput)
    const packageJson = join(appOutput, 'package.json')
    if (!pathExists(packageJson) || !statSync(packageJson).isFile())
      throw Error('missing app/package.json in materialized resources/app')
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

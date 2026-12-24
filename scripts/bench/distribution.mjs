#!/usr/bin/env node
/**
 * Distribution & ELF forensics analyzer for emoon single-file executables.
 *
 * Parses emoon-pack v1 (EMOONPCK / EMOONMF1) footer & manifest directly from a
 * packaged binary without extracting it, and optionally inspects ELF sections
 * of the runtime prefix (or --runtime binary) via `readelf -S`.
 *
 * Usage:
 *   node scripts/bench/distribution.mjs --binary <dist/dsh> [--runtime <emoon.exe>] \
 *     [--json-out <file>] [--md-out <file>]
 */

import { execFileSync } from 'node:child_process'
import { existsSync, openSync, readSync, closeSync, statSync, writeFileSync } from 'node:fs'
import { extname, resolve } from 'node:path'
import { pathToFileURL } from 'node:url'
import { parseArgs } from 'node:util'

const V1_FOOTER_SIZE = 160
const V1_FOOTER_MAGIC = Buffer.from('EMOONPCK', 'ascii')
const V1_MANIFEST_MAGIC = Buffer.from('EMOONMF1', 'ascii')

function readRange(fd, offset, length) {
  const buf = Buffer.allocUnsafe(length)
  let done = 0
  while (done < length) {
    const n = readSync(fd, buf, done, length - done, offset + done)
    if (n <= 0) throw new Error(`Unexpected EOF reading ${length} bytes at ${offset}`)
    done += n
  }
  return buf
}

export function parsePackedV1Metadata(binaryPath) {
  const abs = resolve(binaryPath)
  const st = statSync(abs)
  if (st.size < V1_FOOTER_SIZE) {
    throw new Error(`Binary too short for v1 footer: ${st.size} bytes`)
  }
  const fd = openSync(abs, 'r')
  try {
    const footer = readRange(fd, st.size - V1_FOOTER_SIZE, V1_FOOTER_SIZE)
    if (!footer.subarray(0, 8).equals(V1_FOOTER_MAGIC)) {
      throw new Error('Missing EMOONPCK v1 footer magic')
    }
    const formatVersion = footer.readUInt32LE(8)
    const payloadOffset = Number(footer.readBigUInt64LE(16))
    const payloadSize = Number(footer.readBigUInt64LE(24))
    const manifestOffset = Number(footer.readBigUInt64LE(32))
    const manifestSize = Number(footer.readBigUInt64LE(40))
    const entryCount = Number(footer.readBigUInt64LE(112))

    const manifest = readRange(fd, manifestOffset, manifestSize)
    if (manifest.length < 24 || !manifest.subarray(0, 8).equals(V1_MANIFEST_MAGIC)) {
      throw new Error('Invalid EMOONMF1 manifest magic')
    }

    let pos = 24
    const entries = []
    for (let i = 0; i < entryCount; i++) {
      const pathLen = manifest.readUInt32LE(pos)
      const executable = manifest.readUInt32LE(pos + 4) === 1
      const plainSize = Number(manifest.readBigUInt64LE(pos + 8))
      const compressedOffset = Number(manifest.readBigUInt64LE(pos + 16))
      const compressedLength = Number(manifest.readBigUInt64LE(pos + 24))
      const sha256 = manifest.subarray(pos + 32, pos + 64).toString('hex')
      pos += 64
      const relPath = manifest.subarray(pos, pos + pathLen).toString('utf8')
      pos += pathLen
      entries.push({
        path: relPath,
        executable,
        size: plainSize,
        compressedOffset,
        compressedLength,
        sha256,
      })
    }

    return {
      formatVersion,
      totalBytes: st.size,
      runtimeBytes: payloadOffset,
      imageBytes: st.size - payloadOffset,
      payloadBytes: payloadSize,
      manifestBytes: manifestSize,
      footerBytes: V1_FOOTER_SIZE,
      entryCount: entries.length,
      entries,
    }
  } finally {
    closeSync(fd)
  }
}

export function classifyPath(relPath) {
  if (relPath.endsWith('.d.ts') || relPath.endsWith('.d.mts') || relPath.endsWith('.d.cts')) {
    return 'typescript-defs'
  }
  if (relPath.endsWith('.js.map') || relPath.endsWith('.mjs.map') || relPath.endsWith('.cjs.map') || relPath.endsWith('.css.map') || relPath.endsWith('.map')) {
    return 'sourcemaps'
  }
  const ext = extname(relPath).toLowerCase()
  if (ext === '.js' || ext === '.mjs' || ext === '.cjs') return 'javascript'
  if (ext === '.ts' || ext === '.tsx' || ext === '.mts' || ext === '.cts') return 'typescript-src'
  if (ext === '.node' || ext === '.so' || ext === '.dylib' || ext === '.dll') return 'native-addon'
  if (ext === '.wasm') return 'wasm'
  if (ext === '.json') return 'json'
  if (ext === '.md' || ext === '.markdown' || ext === '.txt' || ext === '.rst') return 'docs-text'
  if (ext === '.png' || ext === '.jpg' || ext === '.jpeg' || ext === '.webp' || ext === '.svg' || ext === '.ico' || ext === '.gif') return 'images'
  if (ext === '.woff' || ext === '.woff2' || ext === '.ttf' || ext === '.otf') return 'fonts'
  if (ext === '.css' || ext === '.html') return 'web-assets'
  if (ext === '') return 'no-ext-binary-or-script'
  return `other(${ext})`
}

export function extractPackageName(relPath) {
  const marker = 'node_modules/'
  const idx = relPath.lastIndexOf(marker)
  if (idx === -1) {
    const parts = relPath.split('/')
    return parts.length >= 2 ? `<root>/${parts[0]}/${parts[1]}` : `<root>/${parts[0]}`
  }
  const rest = relPath.slice(idx + marker.length)
  const parts = rest.split('/')
  if (parts[0].startsWith('@') && parts.length >= 2) {
    return `${parts[0]}/${parts[1]}`
  }
  return parts[0] || '<unknown>'
}

export function analyzeEntries(entries) {
  let totalUncompressed = 0
  let totalCompressed = 0
  const byCategory = new Map()
  const byPackage = new Map()
  const bySha = new Map()

  for (const e of entries) {
    totalUncompressed += e.size
    totalCompressed += e.compressedLength

    const cat = classifyPath(e.path)
    const c = byCategory.get(cat) ?? { category: cat, count: 0, uncompressedBytes: 0, compressedBytes: 0 }
    c.count += 1
    c.uncompressedBytes += e.size
    c.compressedBytes += e.compressedLength
    byCategory.set(cat, c)

    const pkg = extractPackageName(e.path)
    const p = byPackage.get(pkg) ?? { package: pkg, count: 0, uncompressedBytes: 0, compressedBytes: 0 }
    p.count += 1
    p.uncompressedBytes += e.size
    p.compressedBytes += e.compressedLength
    byPackage.set(pkg, p)

    const g = bySha.get(e.sha256) ?? { sha256: e.sha256, count: 0, size: e.size, compressedBytes: 0, samplePaths: [] }
    g.count += 1
    g.compressedBytes += e.compressedLength
    if (g.samplePaths.length < 3) g.samplePaths.push(e.path)
    bySha.set(e.sha256, g)
  }

  let duplicateGroupCount = 0
  let duplicateExtraFiles = 0
  let duplicateWastedUncompressedBytes = 0
  let duplicateWastedCompressedBytes = 0
  const topDuplicates = []

  for (const g of bySha.values()) {
    if (g.count > 1) {
      duplicateGroupCount += 1
      const extra = g.count - 1
      duplicateExtraFiles += extra
      const wastedUncomp = extra * g.size
      const avgComp = g.compressedBytes / g.count
      const wastedComp = Math.round(extra * avgComp)
      duplicateWastedUncompressedBytes += wastedUncomp
      duplicateWastedCompressedBytes += wastedComp
      topDuplicates.push({
        sha256: g.sha256.slice(0, 16),
        count: g.count,
        singleSize: g.size,
        wastedUncompressedBytes: wastedUncomp,
        wastedCompressedBytes: wastedComp,
        samplePaths: g.samplePaths,
      })
    }
  }
  topDuplicates.sort((a, b) => b.wastedCompressedBytes - a.wastedCompressedBytes)

  const categories = [...byCategory.values()].sort((a, b) => b.compressedBytes - a.compressedBytes)
  const packages = [...byPackage.values()].sort((a, b) => b.compressedBytes - a.compressedBytes)
  const topFiles = [...entries]
    .sort((a, b) => b.compressedLength - a.compressedLength)
    .slice(0, 50)
    .map((e) => ({
      path: e.path,
      uncompressedBytes: e.size,
      compressedBytes: e.compressedLength,
      ratio: e.size > 0 ? Number((e.compressedLength / e.size).toFixed(4)) : 0,
      executable: e.executable,
    }))

  return {
    totalUncompressedBytes: totalUncompressed,
    totalCompressedBytes: totalCompressed,
    compressionRatio: totalUncompressed > 0 ? Number((totalCompressed / totalUncompressed).toFixed(4)) : 0,
    uniqueContentCount: bySha.size,
    duplicates: {
      groupCount: duplicateGroupCount,
      extraFileCount: duplicateExtraFiles,
      wastedUncompressedBytes: duplicateWastedUncompressedBytes,
      wastedCompressedBytes: duplicateWastedCompressedBytes,
      topGroups: topDuplicates.slice(0, 25),
    },
    categories,
    topPackages: packages.slice(0, 30),
    topFiles,
  }
}

export function parseReadelfSections(text) {
  const sections = []
  for (const line of text.split('\n')) {
    // Example: "  [16] .text             PROGBITS        0000000000401000 401000 32a1b40 00  AX  0   0 16"
    const m = /^\s*\[\s*\d+\]\s+(\S+)\s+(\S+)\s+[0-9a-fA-F]+\s+[0-9a-fA-F]+\s+([0-9a-fA-F]+)/.exec(line)
    if (!m) continue
    const size = parseInt(m[3], 16)
    if (Number.isFinite(size) && size > 0) {
      sections.push({ name: m[1], type: m[2], bytes: size })
    }
  }
  sections.sort((a, b) => b.bytes - a.bytes)
  return sections
}

function inspectElfSections(runtimePath) {
  if (!runtimePath || !existsSync(runtimePath)) return null
  try {
    const out = execFileSync('readelf', ['-W', '-S', resolve(runtimePath)], {
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'pipe'],
    })
    const sections = parseReadelfSections(out)
    const totalSectionBytes = sections.reduce((s, x) => s + x.bytes, 0)
    return {
      path: resolve(runtimePath),
      fileBytes: statSync(resolve(runtimePath)).size,
      totalSectionBytes,
      topSections: sections.slice(0, 25),
    }
  } catch (err) {
    return { path: resolve(runtimePath), error: String(err?.message ?? err) }
  }
}

function fmtMiB(bytes) {
  return `${(bytes / (1024 * 1024)).toFixed(2)} MiB`
}

export function renderMarkdown(report) {
  const lines = []
  lines.push('# Distribution Forensics Report')
  lines.push('')
  lines.push(`- **Binary**: \`${report.binary}\``)
  lines.push(`- **Total executable**: ${report.totalBytes.toLocaleString()} B (${fmtMiB(report.totalBytes)})`)
  lines.push(`- **Runtime prefix**: ${report.runtimeBytes.toLocaleString()} B (${fmtMiB(report.runtimeBytes)})`)
  lines.push(`- **Embedded image**: ${report.imageBytes.toLocaleString()} B (${fmtMiB(report.imageBytes)}) = Payload ${fmtMiB(report.payloadBytes)} + Manifest ${fmtMiB(report.manifestBytes)} + Footer ${report.footerBytes} B`)
  lines.push(`- **Entries**: ${report.entryCount.toLocaleString()} files (${report.analysis.uniqueContentCount.toLocaleString()} unique SHA-256)`)
  lines.push(`- **Uncompressed payload**: ${fmtMiB(report.analysis.totalUncompressedBytes)} -> Compressed ${fmtMiB(report.analysis.totalCompressedBytes)} (ratio ${report.analysis.compressionRatio})`)
  lines.push(`- **Exact SHA-256 duplicates**: ${report.analysis.duplicates.extraFileCount.toLocaleString()} extra files across ${report.analysis.duplicates.groupCount.toLocaleString()} groups (${fmtMiB(report.analysis.duplicates.wastedUncompressedBytes)} uncompressed / ${fmtMiB(report.analysis.duplicates.wastedCompressedBytes)} compressed)`)
  lines.push('')
  lines.push('## Categories (by compressed bytes)')
  lines.push('| Category | Files | Uncompressed | Compressed |')
  lines.push('|---|---:|---:|---:|')
  for (const c of report.analysis.categories) {
    lines.push(`| ${c.category} | ${c.count} | ${fmtMiB(c.uncompressedBytes)} | ${fmtMiB(c.compressedBytes)} |`)
  }
  lines.push('')
  lines.push('## Top 20 Packages (by compressed bytes)')
  lines.push('| Package | Files | Uncompressed | Compressed |')
  lines.push('|---|---:|---:|---:|')
  for (const p of report.analysis.topPackages.slice(0, 20)) {
    lines.push(`| ${p.package} | ${p.count} | ${fmtMiB(p.uncompressedBytes)} | ${fmtMiB(p.compressedBytes)} |`)
  }
  if (report.elf?.topSections?.length) {
    lines.push('')
    lines.push('## Top 15 Runtime ELF Sections')
    lines.push('| Section | Type | Size |')
    lines.push('|---|---|---:|')
    for (const s of report.elf.topSections.slice(0, 15)) {
      lines.push(`| ${s.name} | ${s.type} | ${fmtMiB(s.bytes)} |`)
    }
  }
  lines.push('')
  return lines.join('\n')
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  const { values } = parseArgs({
    options: {
      binary: { type: 'string', default: '' },
      runtime: { type: 'string', default: '' },
      'json-out': { type: 'string', default: '' },
      'md-out': { type: 'string', default: '' },
    },
  })
  if (!values.binary) {
    console.error('Usage: distribution.mjs --binary <dist/dsh> [--runtime <emoon.exe>] [--json-out <file>] [--md-out <file>]')
    process.exit(2)
  }
  const meta = parsePackedV1Metadata(values.binary)
  const analysis = analyzeEntries(meta.entries)
  const elf = inspectElfSections(values.runtime || values.binary)
  const report = {
    schema: 1,
    generatedAt: new Date().toISOString(),
    binary: resolve(values.binary),
    formatVersion: meta.formatVersion,
    totalBytes: meta.totalBytes,
    runtimeBytes: meta.runtimeBytes,
    imageBytes: meta.imageBytes,
    payloadBytes: meta.payloadBytes,
    manifestBytes: meta.manifestBytes,
    footerBytes: meta.footerBytes,
    entryCount: meta.entryCount,
    analysis,
    elf,
  }
  const jsonText = JSON.stringify(report, null, 2) + '\n'
  if (values['json-out']) writeFileSync(resolve(values['json-out']), jsonText)
  if (values['md-out']) writeFileSync(resolve(values['md-out']), renderMarkdown(report))
  console.log(
    JSON.stringify({
      totalBytes: report.totalBytes,
      runtimeBytes: report.runtimeBytes,
      imageBytes: report.imageBytes,
      payloadBytes: report.payloadBytes,
      manifestBytes: report.manifestBytes,
      entryCount: report.entryCount,
      uniqueContentCount: analysis.uniqueContentCount,
      duplicateExtraFiles: analysis.duplicates.extraFileCount,
      duplicateWastedCompressedBytes: analysis.duplicates.wastedCompressedBytes,
    }),
  )
}

#!/usr/bin/env node
/**
 * Gate 1 Baseline Pinning & Upstream Audit for DeepSeek Harness Desktop.
 *
 * Pins upstream deepseek-ai/deepseek-harness SHA, Electron/Node/V8 versions,
 * extracts static import & native-addon inventories, and (when build artifacts
 * are present or --build is passed) generates the SHA-256 asset manifest.
 */

import { createHash } from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { existsSync, mkdirSync, readdirSync, readFileSync, statSync, writeFileSync } from 'node:fs'
import { join, relative, resolve } from 'node:path'

const REPO_ROOT = resolve(import.meta.dirname, '../..')
const DOCS_DIR = join(REPO_ROOT, 'docs')

export const PINNED_BASELINE = {
  target: 'linux-x64',
  upstreamRepo: 'https://github.com/deepseek-ai/deepseek-harness.git',
  upstreamSha: '5cbf6b8d614020bb10f4c1343b0f26c61a40767f',
  packageName: '@deepseek-ai/dsh-desktop',
  packageVersion: '0.3.0-rc.2',
  entry: 'lib/main.js',
  electronVersion: '44.11.5',
  nodeVersion: '24.22.3',
  v8Version: '15.2.124.45',
  chromeVersion: '152.0.7977.169',
}

function sha256Buffer(buf) {
  return createHash('sha256').update(buf).digest('hex')
}

function walkFiles(dir, baseDir = dir, out = []) {
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    const full = join(dir, entry.name)
    if (entry.isDirectory()) {
      walkFiles(full, baseDir, out)
    } else if (entry.isFile()) {
      const buf = readFileSync(full)
      out.push({
        relativePath: relative(baseDir, full).replaceAll('\\', '/'),
        byteLength: buf.byteLength,
        sha256: sha256Buffer(buf),
      })
    }
  }
  out.sort((a, b) => a.relativePath.localeCompare(b.relativePath))
  return out
}

function parseArgs(argv) {
  const opts = {
    cloneDir: '/tmp/dsh-upstream',
    buildDir: null,
    build: false,
    skipClone: false,
  }
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i]
    if (a === '--clone-dir' && argv[i + 1]) opts.cloneDir = resolve(argv[++i])
    else if (a === '--build-dir' && argv[i + 1]) opts.buildDir = resolve(argv[++i])
    else if (a === '--build') opts.build = true
    else if (a === '--skip-clone') opts.skipClone = true
  }
  return opts
}

function ensureUpstreamCheckout(cloneDir) {
  if (!existsSync(join(cloneDir, '.git'))) {
    mkdirSync(cloneDir, { recursive: true })
    execFileSync('git', ['init'], { cwd: cloneDir, stdio: 'inherit' })
    execFileSync('git', ['remote', 'add', 'origin', PINNED_BASELINE.upstreamRepo], { cwd: cloneDir, stdio: 'inherit' })
  }
  execFileSync('git', ['fetch', '--depth', '1', 'origin', PINNED_BASELINE.upstreamSha], { cwd: cloneDir, stdio: 'inherit' })
  execFileSync('git', ['checkout', '--force', 'FETCH_HEAD'], { cwd: cloneDir, stdio: 'inherit' })
}

function scanDesktopImports(desktopDir) {
  const srcDir = join(desktopDir, 'src')
  const electronNamed = new Set()
  const nodeBuiltins = new Set()
  const externalPackages = new Set()
  const preloadEntries = []

  const tsFiles = []
  function collectTs(dir) {
    for (const e of readdirSync(dir, { withFileTypes: true })) {
      const full = join(dir, e.name)
      if (e.isDirectory()) collectTs(full)
      else if (e.isFile() && /\.(ts|tsx|mts|js|mjs|cjs)$/.test(e.name)) tsFiles.push(full)
    }
  }
  collectTs(srcDir)

  const importRe = /import\s+(?:type\s+)?([\s\S]*?)\s+from\s+['"]([^'"]+)['"]/g
  for (const file of tsFiles) {
    const rel = relative(srcDir, file).replaceAll('\\', '/')
    if (rel.startsWith('preload-') && rel.endsWith('.ts')) preloadEntries.push(rel)
    const content = readFileSync(file, 'utf8')
    let m
    while ((m = importRe.exec(content)) !== null) {
      const clause = m[1]
      const spec = m[2]
      if (spec === 'electron') {
        const brace = clause.match(/\{([\s\S]*?)\}/)
        if (brace) {
          for (const raw of brace[1].split(',')) {
            const cleaned = raw.replace(/\btype\s+/g, '').trim().split(/\s+as\s+/)[0].trim()
            if (cleaned) electronNamed.add(cleaned)
          }
        }
      } else if (spec.startsWith('node:')) {
        nodeBuiltins.add(spec)
      } else if (!spec.startsWith('.') && !spec.startsWith('/')) {
        const parts = spec.split('/')
        const pkg = spec.startsWith('@') ? parts.slice(0, 2).join('/') : parts[0]
        externalPackages.add(pkg)
      }
    }
  }

  return {
    sourceFileCount: tsFiles.length,
    preloadEntries: preloadEntries.sort(),
    electronApis: [...electronNamed].sort(),
    nodeBuiltins: [...nodeBuiltins].sort(),
    externalPackages: [...externalPackages].sort(),
  }
}

function main() {
  const opts = parseArgs(process.argv.slice(2))
  mkdirSync(DOCS_DIR, { recursive: true })

  if (!opts.skipClone) {
    ensureUpstreamCheckout(opts.cloneDir)
  }

  const desktopDir = join(opts.cloneDir, 'apps', 'desktop')
  const pkgJsonPath = join(desktopDir, 'package.json')
  const lockPath = join(opts.cloneDir, 'pnpm-lock.yaml')
  const pkgJson = JSON.parse(readFileSync(pkgJsonPath, 'utf8'))
  const lockSha256 = existsSync(lockPath) ? sha256Buffer(readFileSync(lockPath)) : null
  const imports = scanDesktopImports(desktopDir)

  const nativeDir = join(desktopDir, 'native')
  const nativeAddons = existsSync(nativeDir) ? readdirSync(nativeDir).sort() : []

  let manifest = null
  let totalArtifactBytes = 0
  if (opts.build) {
    execFileSync('pnpm', ['install', '--frozen-lockfile'], { cwd: opts.cloneDir, stdio: 'inherit' })
    execFileSync('pnpm', ['--filter', '@deepseek-ai/dsh-desktop', 'build'], { cwd: opts.cloneDir, stdio: 'inherit' })
    opts.buildDir = join(desktopDir, 'lib')
  }
  if (opts.buildDir && existsSync(opts.buildDir)) {
    const entries = walkFiles(opts.buildDir)
    totalArtifactBytes = entries.reduce((sum, e) => sum + e.byteLength, 0)
    manifest = {
      generatedAt: new Date().toISOString(),
      upstreamSha: PINNED_BASELINE.upstreamSha,
      rootDir: opts.buildDir,
      fileCount: entries.length,
      totalBytes: totalArtifactBytes,
      files: entries,
    }
    writeFileSync(
      join(DOCS_DIR, 'dsh-desktop-baseline.manifest.json'),
      JSON.stringify(manifest, null, 2) + '\n',
    )
  }

  const report = {
    generatedAt: new Date().toISOString(),
    pinned: {
      ...PINNED_BASELINE,
      actualPackageVersion: pkgJson.version,
      actualMain: pkgJson.main,
      actualElectronRange: pkgJson.devDependencies?.electron ?? null,
      pnpmLockSha256: lockSha256,
    },
    runtimeDependencies: Object.keys(pkgJson.dependencies ?? {}).sort(),
    nativeAddons,
    imports,
    manifestSummary: manifest
      ? { fileCount: manifest.fileCount, totalBytes: manifest.totalBytes }
      : null,
  }

  writeFileSync(
    join(DOCS_DIR, 'dsh-desktop-baseline.json'),
    JSON.stringify(report, null, 2) + '\n',
  )

  const md = [
    '# DeepSeek Harness Desktop — Gate 1 Baseline Report (`linux-x64`)',
    '',
    '## Pinned Versions',
    '',
    '| Field | Value |',
    '|---|---|',
    `| Target | \`${report.pinned.target}\` |`,
    `| Upstream Repo | \`${report.pinned.upstreamRepo}\` |`,
    `| Upstream Commit SHA | \`${report.pinned.upstreamSha}\` |`,
    `| Package | \`${report.pinned.packageName}@${report.pinned.actualPackageVersion}\` |`,
    `| Main Entry | \`${report.pinned.actualMain}\` |`,
    `| Electron | \`${report.pinned.electronVersion}\` (range: \`${report.pinned.actualElectronRange}\`) |`,
    `| Node.js (Electron-matched) | \`${report.pinned.nodeVersion}\` |`,
    `| V8 (Electron-matched) | \`${report.pinned.v8Version}\` |`,
    `| Chrome (Electron-matched) | \`${report.pinned.chromeVersion}\` |`,
    `| \`pnpm-lock.yaml\` SHA-256 | \`${report.pinned.pnpmLockSha256 ?? 'n/a'}\` |`,
    '',
    '## Static Import & Native Addon Inventory (`apps/desktop/src`)',
    '',
    `- **Source files scanned**: ${imports.sourceFileCount}`,
    `- **Preload scripts**: ${imports.preloadEntries.map(p => `\`${p}\``).join(', ')}`,
    `- **Native addons (\`apps/desktop/native/\`)**: ${nativeAddons.map(n => `\`${n}\``).join(', ') || 'none'}`,
    `- **Production npm dependencies**: ${report.runtimeDependencies.map(d => `\`${d}\``).join(', ')}`,
    '',
    '### Imported `electron` APIs',
    '',
    imports.electronApis.map(api => `- \`${api}\``).join('\n'),
    '',
    '### Imported `node:*` Builtins',
    '',
    imports.nodeBuiltins.map(b => `- \`${b}\``).join('\n'),
    '',
    '### External / Workspace Packages Imported by `apps/desktop/src`',
    '',
    imports.externalPackages.map(p => `- \`${p}\``).join('\n'),
    '',
  ].join('\n')

  writeFileSync(join(DOCS_DIR, 'dsh-desktop-baseline.md'), md)
  console.log(`Baseline written to ${join(DOCS_DIR, 'dsh-desktop-baseline.md')} (${imports.electronApis.length} electron APIs, ${imports.nodeBuiltins.length} node builtins)`)
}

main()

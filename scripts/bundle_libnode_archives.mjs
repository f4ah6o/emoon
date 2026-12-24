#!/usr/bin/env node
/**
 * Bundle the emoon C++ shim with the static archives required by the SDK,
 * using the SDK manifest's `link_order` instead of an alphabetical glob.
 *
 * Why: an alphabetical `lib/*.a` glob pulls ICU runtime/tool objects from
 * `libicutools.a` before `libicuucx.a` (and stub data from the wrong archive),
 * which mixes two ICU common-data states and made DeepSeek Harness crash in
 * ICU `u_strToLower_78` after the welcome click. The manifest `link_order`
 * keeps runtime `libicuucx.a` first and lets the linker resolve only needed
 * archive members; `libicutools.a` (ICU build-time tools, never part of the
 * Node runtime) is excluded from the final emoon bundle.
 */

import { execFileSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { existsSync, lstatSync, readdirSync, readFileSync, realpathSync, writeFileSync } from 'node:fs'
import { basename, dirname, join, resolve, sep } from 'node:path'

const DSH_EXCLUDED_ARCHIVES = new Set(['libicutools.a'])
// Node's `--with-intl=small-icu` embedtest link intentionally includes the
// 64-byte `icudt78_dat` stub from libicustubdata.a; the real small-ICU data is
// `icusmdt78_dat` from libicudata.a and is registered by node_i18n at startup.
// Opt-in only for diagnostics: EMOON_LINK_EXCLUDE_ICU_STUB=1 drops the stub.
const OPTIONAL_EXCLUDED_ARCHIVES = new Set(
  process.env.EMOON_LINK_EXCLUDE_ICU_STUB === '1' ? ['libicustubdata.a'] : [],
)

function parseArgs(argv) {
  const opts = { excludes: [] }
  for (let i = 0; i < argv.length; i++) {
    const k = argv[i]
    const v = argv[++i]
    if (!v) throw Error(`missing value for ${k}`)
    if (k === '--sdk-dir') opts.sdkDir = v
    else if (k === '--shim-obj') opts.shimObj = v
    else if (k === '--out') opts.out = v
    else if (k === '--map-out') opts.mapOut = v
    else if (k === '--report-out') opts.reportOut = v
    else if (k === '--exclude') opts.excludes.push(v)
    else throw Error(`unknown option ${k}`)
  }
  if (!opts.sdkDir || !opts.shimObj || !opts.out) {
    throw Error(
      'Usage: bundle_libnode_archives.mjs --sdk-dir <dir> --shim-obj <file> --out <file> [--map-out <file>] [--report-out <file>] [--exclude <basename>]',
    )
  }
  return opts
}

function isInside(root, abs) {
  const rootReal = realpathSync(root)
  const absReal = realpathSync(abs)
  return absReal === rootReal || absReal.startsWith(rootReal + sep)
}

function resolveArchive(sdkRoot, rel) {
  if (typeof rel !== 'string' || !rel || rel.startsWith('/') || rel.includes('..') || rel.includes('\\')) {
    throw Error(`invalid archive path in sdk-manifest: ${JSON.stringify(rel)}`)
  }
  const abs = resolve(sdkRoot, rel)
  if (!existsSync(abs)) throw Error(`archive from sdk-manifest missing on disk: ${rel}`)
  const st = lstatSync(abs)
  if (st.isSymbolicLink() || !st.isFile()) throw Error(`archive must be a regular file: ${rel}`)
  if (!isInside(sdkRoot, abs)) throw Error(`archive escapes SDK root: ${rel}`)
  return abs
}

function sha256File(abs) {
  return createHash('sha256').update(readFileSync(abs)).digest('hex')
}

function main() {
  const opts = parseArgs(process.argv.slice(2))
  const sdkRoot = resolve(opts.sdkDir)
  const shimObj = resolve(opts.shimObj)
  if (!existsSync(shimObj)) throw Error(`shim object not found: ${shimObj}`)
  const sdkManifestPath = join(sdkRoot, 'sdk-manifest.json')
  let linkOrder = null
  let source = 'lib-glob-fallback'
  if (existsSync(sdkManifestPath)) {
    const manifest = JSON.parse(readFileSync(sdkManifestPath, 'utf8'))
    if (Array.isArray(manifest.link_order) && manifest.link_order.length > 0) {
      linkOrder = manifest.link_order
      source = 'sdk-manifest.link_order'
    }
  }
  const excludedNames = new Set([
    ...DSH_EXCLUDED_ARCHIVES,
    ...OPTIONAL_EXCLUDED_ARCHIVES,
    ...opts.excludes,
  ])
  let selected = []
  const excluded = []
  if (linkOrder) {
    for (const rel of linkOrder) {
      const name = basename(rel)
      if (excludedNames.has(name)) {
        excluded.push(rel)
        continue
      }
      selected.push(resolveArchive(sdkRoot, rel))
    }
  } else {
    const libDir = join(sdkRoot, 'lib')
    // fallback: sorted lib/*.a, still dropping ICU tools/stub
    for (const name of readdirSync(libDir).filter((f) => f.endsWith('.a')).sort()) {
      if (excludedNames.has(name)) {
        excluded.push(`lib/${name}`)
        continue
      }
      selected.push(resolveArchive(sdkRoot, `lib/${name}`))
    }
  }
  if (selected.length === 0) throw Error('no static archives selected for emoon bundle')

  const out = resolve(opts.out)
  const mapOut = opts.mapOut ? resolve(opts.mapOut) : `${out}.map`
  const ldArgs = ['-r', '--force-group-allocation', '-o', out, shimObj, '--start-group', ...selected, '--end-group', `-Map=${mapOut}`]
  const ld = execFileSync('ld', ldArgs, { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] })
  void ld
  execFileSync('objcopy', ['-w', '-L', '*simdutf*', out], { stdio: ['ignore', 'pipe', 'pipe'] })

  const mapText = readFileSync(mapOut, 'utf8')
  const icuMembers = []
  const seen = new Set()
  for (const line of mapText.split('\n')) {
    const m = /lib(?:tools\/icu|icutools|icuucx|icustubdata|icudata)\.a\(([^)]+)\)/.exec(line)
    if (m && !seen.has(m[0])) {
      seen.add(m[0])
      icuMembers.push(m[0])
    }
  }
  const nmUndef = execFileSync('nm', ['-u', out], { encoding: 'utf8', maxBuffer: 128 * 1024 * 1024 })
  const icuUndefined = [...new Set(nmUndef.split('\n').map((l) => l.trim().split(/\s+/).pop()).filter((s) => s && (s.includes('icudt') || s.includes('icusmdt'))) )]
  const icuMemberSummary = {
    icutools: icuMembers.filter((m) => /icutools\.a\(/.test(m) || /icutools\./.test(m)),
    icuucx: icuMembers.filter((m) => /icuucx\.a\(/.test(m)),
    icustubdata: icuMembers.filter((m) => /icustubdata\.a\(/.test(m)),
    icudata: icuMembers.filter((m) => /icudata\.a\(/.test(m)),
  }
  if (icuMemberSummary.icutools.length > 0) {
    throw Error(
      `ICU tools objects were extracted into the emoon bundle (${icuMemberSummary.icutools.slice(0, 3).join(', ')}); refusing glob/tool-order link`,
    )
  }
  if (!icuMemberSummary.icuucx.some((m) => /icuucx\..*udata\.o\)/.test(m))) {
    throw Error(
      `ICU runtime udata object was not taken from libicuucx.a (members=${icuMemberSummary.icuucx.slice(0, 3).join(', ')})`,
    )
  }
  if (!icuMemberSummary.icudata.some((m) => /icusmdt78_dat/.test(m))) {
    throw Error('small-ICU data object icusmdt78_dat was not linked from libicudata.a')
  }
  const report = {
    schemaVersion: 1,
    sdkDir: sdkRoot,
    archiveSelection: source,
    selectedArchives: selected.map((p) => ({ name: basename(p), path: p, sha256: sha256File(p) })),
    excludedArchives: excluded,
    optionalExcludedArchives: [...OPTIONAL_EXCLUDED_ARCHIVES],
    bundleBytes: readFileSync(out).length,
    mapPath: mapOut,
    icuMemberSummary,
    icuUndefinedSymbols: icuUndefined,
  }
  if (opts.reportOut) writeFileSync(resolve(opts.reportOut), `${JSON.stringify(report, null, 2)}\n`, 'utf8')
  console.log(
    `[emoon-bundle] source=${source} selected=${selected.length} excluded=${excluded.join(',') || 'none'} bundle=${report.bundleBytes}B icuMembers={icuucx:${icuMemberSummary.icuucx.length},icustubdata:${icuMemberSummary.icustubdata.length},icudata:${icuMemberSummary.icudata.length},icutools:${icuMemberSummary.icutools.length}} icuUndefined=${icuUndefined.join(',') || 'none'}`,
  )
}

try {
  main()
} catch (err) {
  console.error(`[emoon-bundle] error: ${err?.message ?? String(err)}`)
  process.exit(1)
}

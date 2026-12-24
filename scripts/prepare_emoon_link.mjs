#!/usr/bin/env node
/**
 * Resolve BuildPlan/SDK link settings for the final emoon executable and
 * generate a `cc` wrapper that applies them to MoonBit's native link.
 *
 * Supported inputs (in priority order):
 *   1. formal nodecute `sdk-manifest.json` (+ build-plan.json) - producer or
 *      emoon-built formal SDK;
 *   2. legacy emoon `nodecute-manifest.json` - no export/GC metadata, keeps
 *      the previous behavior.
 *
 * Why a compiler wrapper: cmd/emoon/moon.pkg hard-codes `-rdynamic` and the
 * MoonBit native linker flags are not driven by the stage manifest. The wrapper
 * applies the DSH compatibility link policy and, in opt-in diagnostic modes,
 * can inject `--gc-sections`, remove `-rdynamic`, and pass
 * `--dynamic-list=<sdk export list>`.
 *
 * DeepSeek Harness compatibility default: the DSH desktop-host loads the
 * `node-addon-require-builtin` addon, which resolves V8 current-context symbols
 * via dlsym at runtime. Restricting dynamic exports makes that addon fail with
 * `Unsupported/no-context`, and H7 showed that `--gc-sections` still correlated
 * with a DSH Workspace SIGSEGV after the welcome click. Until real DSH proves
 * otherwise, the emoon/DSH link keeps `-rdynamic` and does NOT apply
 * `--gc-sections` or an export list. Diagnostics opt in with
 * `EMOON_LINK_ENABLE_GC_SECTIONS=1`, `EMOON_LINK_STRICT_EXPORT=1`,
 * `EMOON_LINK_KEEP_RDYNAMIC=1`, `EMOON_LINK_DISABLE_GC_SECTIONS=1`, or
 * `EMOON_LINK_DISABLE_DYNAMIC_LIST=1`.
 */

import {
  chmodSync,
  existsSync,
  lstatSync,
  mkdirSync,
  readFileSync,
  realpathSync,
  symlinkSync,
  unlinkSync,
  writeFileSync,
} from 'node:fs'
import { createHash } from 'node:crypto'
import { join, resolve, sep } from 'node:path'
import { pathToFileURL } from 'node:url'
import { verifySdkManifest } from './verify_real_libnode_wbtest.mjs'

function shellQuote(s) {
  return `'${String(s).replace(/'/g, `'\\''`)}'`
}

function isPlainObject(v) {
  return v !== null && typeof v === 'object' && !Array.isArray(v)
}

function assertStringArray(value, label) {
  if (value === undefined) return []
  if (!Array.isArray(value) || value.some((v) => typeof v !== 'string' || !v)) {
    throw Error(`${label} must be an array of non-empty strings`)
  }
  return value
}

function isInside(root, abs) {
  const rootReal = realpathSync(root)
  const absReal = realpathSync(abs)
  return absReal === rootReal || absReal.startsWith(rootReal + sep)
}

function resolveSdkFile(sdkRoot, rel, label) {
  if (typeof rel !== 'string' || !rel || rel.includes('\0') || rel.includes('\\') || rel.startsWith('/')) {
    throw Error(`${label} must be a relative POSIX path, got ${JSON.stringify(rel)}`)
  }
  const abs = resolve(sdkRoot, rel)
  if (!existsSync(abs)) throw Error(`${label} missing in SDK: ${rel}`)
  const st = lstatSync(abs)
  if (st.isSymbolicLink() || !st.isFile()) throw Error(`${label} must be a regular file: ${rel}`)
  if (!isInside(sdkRoot, abs)) throw Error(`${label} escapes SDK root: ${rel}`)
  return abs
}

export function resolveEmoonLinkPlan({ sdkDir, env = process.env }) {
  const sdkRoot = resolve(sdkDir)
  const libnodeA = join(sdkRoot, 'lib', 'libnode.a')
  if (!existsSync(libnodeA)) throw Error(`libnode.a not found in SDK: ${libnodeA}`)

  let sdkFormat = 'stock'
  let manifest = null
  let plan = null
  let profile = ''
  let exportPolicy = 'full'
  let gcSections = false
  let lto = 'none'
  let compileFlags = []
  let linkFlags = []
  let exportListRel = null
  let sdkManifestVerified = false

  const sdkManifestPath = join(sdkRoot, 'sdk-manifest.json')
  const buildPlanPath = join(sdkRoot, 'build-plan.json')
  const nodecuteManifestPath = join(sdkRoot, 'nodecute-manifest.json')

  if (existsSync(sdkManifestPath)) {
    const verified = verifySdkManifest(sdkRoot, { requireManifest: true })
    manifest = JSON.parse(readFileSync(sdkManifestPath, 'utf8'))
    sdkFormat = isPlainObject(manifest) && manifest.schemaVersion === 1 ? 'nodecute-sdk' : 'sdk-manifest'
    sdkManifestVerified = Boolean(verified?.present)
    profile = String(manifest.profile || '')
    exportPolicy = String(manifest.export_policy || 'full')
    gcSections = Boolean(manifest.gc_sections)
    lto = String(manifest.lto ?? 'none')
    compileFlags = assertStringArray(manifest.compile_flags, 'sdk-manifest.compile_flags')
    linkFlags = assertStringArray(manifest.link_flags, 'sdk-manifest.link_flags')
    exportListRel = manifest.export_list_path || null
  } else if (existsSync(buildPlanPath)) {
    plan = JSON.parse(readFileSync(buildPlanPath, 'utf8'))
    sdkFormat = 'build-plan'
    profile = String(plan.profile || '')
    exportPolicy = String(plan.export_policy || 'full')
    gcSections = Boolean(plan.gc_sections)
    lto = String(plan.lto ?? 'none')
    compileFlags = assertStringArray(plan.compile_flags, 'build-plan.compile_flags')
    linkFlags = assertStringArray(plan.link_flags, 'build-plan.link_flags')
  } else if (existsSync(nodecuteManifestPath)) {
    manifest = JSON.parse(readFileSync(nodecuteManifestPath, 'utf8'))
    sdkFormat = 'emoon-nodecute-manifest'
    profile = String(manifest.profile || '')
  }

  const appliedCompile = []
  const appliedLink = []
  const pushUnique = (arr, value) => {
    if (!arr.includes(value)) arr.push(value)
  }

  for (const flag of compileFlags) {
    if (!/^-[A-Za-z0-9=._+-]+$/.test(flag)) {
      throw Error(`unsupported compile flag in SDK metadata: ${JSON.stringify(flag)}`)
    }
    if (flag.startsWith('-flto') && (lto === 'none' || lto === 'false' || lto === 'false' || lto === '0')) {
      throw Error(`compile flag ${flag} requires LTO, but SDK lto=${lto}`)
    }
    pushUnique(appliedCompile, flag)
  }

  const ltoEnabled = !['none', 'false', '0', ''].includes(lto.toLowerCase())
  if (ltoEnabled && !appliedCompile.some((f) => f.startsWith('-flto'))) pushUnique(appliedCompile, '-flto')

  const gcRequested = gcSections || linkFlags.includes('-Wl,--gc-sections')
  // DSH compatibility default: keep every section; GC is diagnostic opt-in
  // (`-rdynamic` is kept and no export list is applied by default).
  let applyGc =
    gcRequested &&
    env.EMOON_LINK_ENABLE_GC_SECTIONS === '1' &&
    env.EMOON_LINK_DISABLE_GC_SECTIONS !== '1'
  let dynamicListAbs = null
  if (exportListRel) {
    dynamicListAbs = resolveSdkFile(sdkRoot, exportListRel, 'export_list_path')
  }

  for (const flag of linkFlags) {
    if (flag === '-Wl,--gc-sections') {
      continue
    }
    if (flag.startsWith('-Wl,--dynamic-list=')) {
      const rel = flag.slice('-Wl,--dynamic-list='.length)
      if (!rel) throw Error('empty --dynamic-list path in SDK link_flags')
      // BuildPlans name the export list as a linker-relative file
      // (nodecute-napi.dynamic-list), while the SDK stages it under lib/ and
      // records that path in export_list_path. Producer artifacts also keep a
      // report copy at the SDK root, so compare file *content* (not path) and
      // always link the manifest-verified export list.
      const candidates = [rel, `lib/${rel}`]
      if (dynamicListAbs) {
        const found = candidates.find((c) => existsSync(resolve(sdkRoot, c)))
        if (found) {
          const chosen = resolveSdkFile(sdkRoot, found, 'link_flags dynamic-list')
          const sha = (p) => createHash('sha256').update(readFileSync(p)).digest('hex')
          if (sha(chosen) !== sha(dynamicListAbs)) {
            throw Error(
              `link_flags dynamic-list '${rel}' content does not match sdk-manifest export_list_path '${exportListRel}'`,
            )
          }
        }
      } else {
        const found = candidates.find((c) => existsSync(resolve(sdkRoot, c)))
        if (!found) throw Error(`link_flags dynamic-list missing in SDK: ${rel}`)
        dynamicListAbs = resolveSdkFile(sdkRoot, found, 'link_flags dynamic-list')
      }
      continue
    }
    if (flag.startsWith('-flto')) {
      if (!ltoEnabled) throw Error(`link flag ${flag} requires LTO, but SDK lto=${lto}`)
      continue
    }
    if (flag === '-Wl,-dead_strip') {
      if (applyGc && !appliedLink.includes(flag)) appliedLink.push(flag)
      continue
    }
    throw Error(`unsupported link flag in SDK metadata: ${JSON.stringify(flag)}`)
  }

  if (applyGc) pushUnique(appliedLink, '-Wl,--gc-sections')
  if (ltoEnabled) pushUnique(appliedLink, '-flto')
  if (process.platform === 'linux' && env.EMOON_LINK_DISABLE_RELR !== '1') {
    pushUnique(appliedLink, '-Wl,-z,pack-relative-relocs')
  }

  const exportRestricted = exportPolicy === 'napi-only' || Boolean(dynamicListAbs)
  // DSH compatibility default: keep -rdynamic and do not restrict exports.
  // Strict export restriction is a measured diagnostic opt-in only.
  const strictExport = exportRestricted && env.EMOON_LINK_STRICT_EXPORT === '1'
  const removeRdynamic = strictExport && env.EMOON_LINK_KEEP_RDYNAMIC !== '1'
  if (exportPolicy === 'napi-only') {
    if (!dynamicListAbs) {
      throw Error('export_policy=napi-only requires an export list in the SDK')
    }
  }
  if (strictExport && dynamicListAbs && env.EMOON_LINK_DISABLE_DYNAMIC_LIST !== '1') {
    pushUnique(appliedLink, `-Wl,--dynamic-list=${dynamicListAbs}`)
  }

  return {
    schemaVersion: 1,
    sdkDir: sdkRoot,
    sdkFormat,
    profile,
    exportPolicy,
    gcSections: applyGc,
    lto,
    compileFlags: appliedCompile,
    linkFlags: appliedLink,
    removeRdynamic,
    strictExport,
    dshCompatKeepRdynamic: exportRestricted && !strictExport,
    dshCompatGcDisabled: gcRequested && !applyGc,
    exportListPath: exportListRel,
    exportListAbs: dynamicListAbs,
    sdkManifestVerified,
  }
}

export function writeLinkWrapper({ wrapDir, plan }) {
  const dir = resolve(wrapDir)
  mkdirSync(dir, { recursive: true })
  writeFileSync(join(dir, 'compile-flags.txt'), `${plan.compileFlags.join(' ')}\n`, 'utf8')
  const compileArgs = plan.compileFlags.map(shellQuote).join(' ')
  const linkArgs = plan.linkFlags.map(shellQuote).join(' ')
  const removeRdynamic = plan.removeRdynamic ? 1 : 0
  const wrapper = `#!/usr/bin/env bash
set -eu
real_cc="\${EMOON_REAL_CC:-cc}"
is_link=1
args=()
for arg in "$@"; do
  case "$arg" in
    -c) is_link=0 ;;
    -rdynamic) if [ "${removeRdynamic}" = "1" ]; then continue; fi ;;
  esac
  args+=("$arg")
done
if [ "$is_link" = "1" ]; then
  args+=(${linkArgs})
else
  args+=(${compileArgs})
fi
exec "$real_cc" "\${args[@]}"
`
  const wrapperPath = join(dir, 'cc')
  writeFileSync(wrapperPath, wrapper, { encoding: 'utf8', mode: 0o755 })
  chmodSync(wrapperPath, 0o755)
  // MoonBit resolves the native archiver next to the selected C compiler; a
  // wrapper directory that only has `cc` makes the build fail with
  // "failed to resolve native archiver executable .../ar".
  for (const tool of ['ar', 'ranlib']) {
    const src = process.env[tool.toUpperCase()] || `/usr/bin/${tool}`
    if (!existsSync(src)) continue
    const dst = join(dir, tool)
    try {
      unlinkSync(dst)
    } catch {}
    symlinkSync(src, dst)
  }
  return { wrapperPath, compileFlagsFile: join(dir, 'compile-flags.txt') }
}

function parseArgs(argv) {
  const opts = {}
  for (let i = 0; i < argv.length; i++) {
    const k = argv[i]
    const v = argv[++i]
    if (!v) throw Error(`missing value for ${k}`)
    if (k === '--sdk-dir') opts.sdkDir = v
    else if (k === '--wrap-dir') opts.wrapDir = v
    else if (k === '--meta-out') opts.metaOut = v
    else throw Error(`unknown option ${k}`)
  }
  if (!opts.sdkDir || !opts.wrapDir || !opts.metaOut) {
    throw Error(
      'Usage: prepare_emoon_link.mjs --sdk-dir <dir> --wrap-dir <dir> --meta-out <file>',
    )
  }
  return opts
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  try {
    const opts = parseArgs(process.argv.slice(2))
    const plan = resolveEmoonLinkPlan(opts)
    const { wrapperPath, compileFlagsFile } = writeLinkWrapper({ wrapDir: opts.wrapDir, plan })
    writeFileSync(resolve(opts.metaOut), `${JSON.stringify(plan, null, 2)}\n`, 'utf8')
    console.log(
      `[emoon-link] format=${plan.sdkFormat} profile=${plan.profile || 'none'} export=${plan.exportPolicy} gc=${plan.gcSections} lto=${plan.lto} remove_rdynamic=${plan.removeRdynamic} compile=${JSON.stringify(plan.compileFlags)} link=${JSON.stringify(plan.linkFlags)}`,
    )
    console.log(`[emoon-link] cc wrapper: ${wrapperPath} compile flags: ${compileFlagsFile}`)
  } catch (err) {
    console.error(`[emoon-link] error: ${err?.message ?? String(err)}`)
    process.exit(1)
  }
}

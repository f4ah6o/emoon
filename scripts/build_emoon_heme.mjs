#!/usr/bin/env node
// Build an isolated copy of f4ah6o/emoon with the Pure MoonBit `f4ah6o/heme`
// Renderer backend enabled (E1). Never mutates the source git tree, never
// fetches blood-browser, and never auto-regenerates transpiled code.
import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import {
  cpSync,
  existsSync,
  mkdirSync,
  readFileSync,
  readdirSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from 'node:fs'
import { join, resolve } from 'node:path'

const ROOT = resolve(import.meta.dirname, '..')
const args = process.argv.slice(2)
function opt(name, fallback = '') {
  const i = args.indexOf(name)
  return i >= 0 && i + 1 < args.length ? args[i + 1] : fallback
}
const hasFlag = (name) => args.includes(name)

const hemeDir = resolve(opt('--heme-dir', ''))
const outDir = resolve(opt('--out-dir', '/tmp/emoon-heme-build'))
const skipShaCheck = hasFlag('--skip-sha-check')

assert.ok(hemeDir && existsSync(join(hemeDir, 'moon.mod')), `missing --heme-dir with moon.mod: ${hemeDir}`)
const lockPath = join(ROOT, 'heme_workspace', 'heme.lock.json')
const lock = JSON.parse(readFileSync(lockPath, 'utf8'))

if (!skipShaCheck) {
  const actualSha = execFileSync('git', ['-C', hemeDir, 'rev-parse', 'HEAD'], { encoding: 'utf8' }).trim()
  assert.equal(
    actualSha,
    lock.pinned_commit,
    `heme HEAD (${actualSha}) does not match heme_workspace/heme.lock.json (${lock.pinned_commit})`,
  )
}

rmSync(outDir, { recursive: true, force: true })
mkdirSync(outDir, { recursive: true })

const SKIP = new Set(['.git', '_build', '_work', 'node_modules', 'heme_workspace'])
for (const entry of readdirSync(ROOT)) {
  if (SKIP.has(entry)) continue
  const src = join(ROOT, entry)
  const dst = join(outDir, entry)
  if (entry === 'native') {
    mkdirSync(dst, { recursive: true })
    for (const sub of readdirSync(src)) {
      const subSrc = join(src, sub)
      const subDst = join(dst, sub)
      cpSync(subSrc, subDst, {
        recursive: true,
        filter: (p) => !p.endsWith('/build'),
      })
      const buildSrc = join(subSrc, 'build')
      if (existsSync(buildSrc)) {
        symlinkSync(buildSrc, join(subDst, 'build'))
      }
    }
  } else {
    cpSync(src, dst, { recursive: true })
  }
}

// Stage heme_renderer package inside the isolated emoon module.
cpSync(join(ROOT, 'heme_workspace', 'heme_renderer'), join(outDir, 'heme_renderer'), { recursive: true })
const pkgIn = join(outDir, 'heme_renderer', 'moon.pkg.in')
if (existsSync(pkgIn)) {
  writeFileSync(join(outDir, 'heme_renderer', 'moon.pkg'), readFileSync(pkgIn, 'utf8'))
  rmSync(pkgIn)
}

// Wire local workspace dependency on pinned f4ah6o/heme.
writeFileSync(
  join(outDir, 'moon.work'),
  `members = [\n  ".",\n  ${JSON.stringify(hemeDir)},\n]\n`,
)

// Add f4ah6o/heme@0.1.0 to moon.mod imports.
const moonModPath = join(outDir, 'moon.mod')
let moonMod = readFileSync(moonModPath, 'utf8')
assert.ok(moonMod.includes('import {'), 'moon.mod missing import block')
moonMod = moonMod.replace('import {\n', 'import {\n  "f4ah6o/heme@0.1.0",\n')
writeFileSync(moonModPath, moonMod)

// Add f4ah6o/emoon/heme_renderer to cmd/emoon/moon.pkg.
const cmdPkgPath = join(outDir, 'cmd', 'emoon', 'moon.pkg')
let cmdPkg = readFileSync(cmdPkgPath, 'utf8')
assert.ok(cmdPkg.includes('import {'), 'cmd/emoon/moon.pkg missing import block')
cmdPkg = cmdPkg.replace('import {\n', 'import {\n  "f4ah6o/emoon/heme_renderer",\n')
writeFileSync(cmdPkgPath, cmdPkg)

// Activate heme Preload + Renderer backends (separate Contexts) at startup.
writeFileSync(
  join(outDir, 'cmd', 'emoon', 'renderer_backend_default.mbt'),
  `///|\nfn register_build_renderer_backend() -> Unit {\n  @heme_renderer.register_heme_window_backends()\n}\n`,
)

const ccWrapDir = join(outDir, 'native', 'libnode_shim', 'build', 'cc-wrap')
const buildEnv = { ...process.env }
if (existsSync(join(ccWrapDir, 'cc'))) {
  buildEnv.EMOON_REAL_CC = execFileSync('sh', ['-c', 'command -v cc'], { encoding: 'utf8' }).trim()
  buildEnv.PATH = `${ccWrapDir}:${buildEnv.PATH ?? ''}`
}

const run = (cmd, argv) =>
  execFileSync(cmd, argv, { cwd: outDir, stdio: 'inherit', env: buildEnv })

run('moon', ['test', '--target', 'native', '-p', 'f4ah6o/emoon/heme_renderer'])
run('moon', ['build', '--target', 'native', '--release', 'cmd/emoon'])

const candidates = [
  join(outDir, '_build', 'native', 'release', 'build', 'f4ah6o', 'emoon', 'cmd', 'emoon', 'emoon.exe'),
  join(outDir, '_build', 'native', 'release', 'build', 'cmd', 'emoon', 'emoon.exe'),
]
const binPath = candidates.find((p) => existsSync(p))
assert.ok(binPath, `built binary not found in: ${candidates.join(', ')}`)
const stableBin = join(outDir, 'emoon-heme.exe')
rmSync(stableBin, { force: true })
symlinkSync(binPath, stableBin)
console.log(`EMOON_HEME_BINARY=${stableBin} -> ${binPath}`)

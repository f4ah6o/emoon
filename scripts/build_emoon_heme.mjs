#!/usr/bin/env node
// Build an isolated copy of f4ah6o/emoon with the Pure MoonBit `f4ah6o/heme`
// backend enabled.
//   Default (E1/E2): Preload + Renderer on `heme`, Main on `libnode`.
//   --standalone (E3): Main + Preload + Renderer all on `heme` with ZERO
//                      `libnode`, ZERO V8, and ZERO QuickJS linked.
// Never mutates the source git tree, never fetches blood-browser, and never
// auto-regenerates transpiled code.
import assert from 'node:assert/strict'
import { execFileSync, spawnSync } from 'node:child_process'
import {
  chmodSync,
  cpSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  readdirSync,
  realpathSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from 'node:fs'
import { tmpdir } from 'node:os'
import { basename, dirname, join, resolve } from 'node:path'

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
const standalone = hasFlag('--standalone')
const packAppArg = opt('--pack-app', '')
const packAppDir = packAppArg ? resolve(packAppArg) : ''
const packOutArg = opt('--pack-out', '')
const packOut = packOutArg ? resolve(packOutArg) : join(outDir, 'emoon-heme-standalone-packed')
const packLevel = Number(opt('--pack-level', '3'))
const packerBin = resolve(opt('--packer', join(ROOT, 'native', 'packed', 'build', 'emoon-pack')))

assert.ok(hemeDir && existsSync(join(hemeDir, 'moon.mod')), `missing --heme-dir with moon.mod: ${hemeDir}`)
if (packAppDir) {
  assert.ok(standalone, '--pack-app requires --standalone')
  assert.ok(
    existsSync(join(packAppDir, 'package.json')),
    `missing --pack-app directory with package.json: ${packAppDir}`,
  )
  assert.ok(
    existsSync(packerBin),
    `emoon-pack binary not found (run \`make -C native/packed\` first): ${packerBin}`,
  )
  assert.ok(
    Number.isInteger(packLevel) && packLevel >= 1 && packLevel <= 19,
    `invalid --pack-level (expected integer 1..19): ${packLevel}`,
  )
}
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

const SKIP = new Set(['.git', '_build', '_work', 'node_modules', 'heme_workspace', 'third_party'])
for (const entry of readdirSync(ROOT)) {
  if (SKIP.has(entry)) continue
  const src = join(ROOT, entry)
  const dst = join(outDir, entry)
  if (entry === 'native') {
    mkdirSync(dst, { recursive: true })
    for (const sub of readdirSync(src)) {
      if (standalone && sub === 'libnode_shim') continue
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

if (standalone) {
  // E3 Standalone no-libnode mode: replace libnode FFI stub with pure POSIX
  // fail-closed stub and strip all libnode_shim/libnode.rsp linker flags.
  cpSync(
    join(ROOT, 'heme_workspace', 'nolibnode_ffi_stub.c'),
    join(outDir, 'libnode_ffi', 'emoon_node_ffi_stub.c'),
  )
  rmSync(join(outDir, 'libnode_ffi', 'owner_reply.c'), { force: true })
  const linkFlags = process.platform === 'darwin' ? '-lpthread -lm' : '-lpthread -ldl -lm'
  writeFileSync(
    join(outDir, 'libnode_ffi', 'moon.pkg'),
    `import {\n  "moonbitlang/core/encoding/utf8",\n}\n\nsupported_targets = "native"\n\npkgtype(kind: "library")\n\noptions(\n  "native-stub": [ "emoon_node_ffi_stub.c", "posix_os_helpers.c" ],\n  link: {\n    "native": {\n      "stub-cc-flags": "-O2 -std=c11",\n      "cc-link-flags": "${linkFlags}",\n    },\n  },\n)\n`,
  )
  for (const relPkg of [
    join('electron_v2', 'moon.pkg'),
    join('cmd', 'emoon', 'moon.pkg'),
  ]) {
    const p = join(outDir, relPkg)
    let txt = readFileSync(p, 'utf8')
    txt = txt.replace(
      /-L\.\/native\/libnode_shim\/build\s+-lemoon_node_shim\s+@\.\/native\/libnode_shim\/build\/libnode\.rsp\s*/g,
      '',
    )
    assert.doesNotMatch(txt, /libnode_shim|libnode\.rsp/, `failed to strip libnode linker flags from ${relPkg}`)
    writeFileSync(p, txt)
  }

  // Stage Pure MoonBit heme Main host and wire both window + main hooks.
  cpSync(
    join(ROOT, 'heme_workspace', 'heme_main_host.mbt'),
    join(outDir, 'cmd', 'emoon', 'heme_main_host.mbt'),
  )
  const hookPath = join(outDir, 'cmd', 'emoon', 'renderer_backend_default.mbt')
  let hookSrc = readFileSync(hookPath, 'utf8')
  hookSrc = hookSrc.replace(
    'fn register_build_renderer_backend() -> Unit {\n  ()\n}',
    'fn register_build_renderer_backend() -> Unit {\n  @heme_renderer.register_heme_window_backends()\n}',
  )
  hookSrc = hookSrc.replace(
    'fn run_build_node_cli(_args : Array[String]) -> Int? {\n  None\n}',
    'fn run_build_node_cli(args : Array[String]) -> Int? {\n  run_heme_node_cli(args)\n}',
  )
  hookSrc = hookSrc.replace(
    /fn run_build_main_backend\([\s\S]*?\) -> Int\? \{\n  None\n\}/,
    `fn run_build_main_backend(\n  rt : @electron_v2.ElectronV2Runtime,\n  app_dir : String,\n  manifest : @electron_v2.AppManifest,\n  user_data_dir : String,\n  exec_path : String,\n  packaged : Bool,\n  app_args : Array[String],\n  test_driver : String,\n) -> Int? {\n  run_heme_main_backend(\n    rt, app_dir, manifest, user_data_dir, exec_path, packaged, app_args, test_driver,\n  )\n}`,
  )
  writeFileSync(hookPath, hookSrc)
} else {
  // E2 mode: Preload + Renderer on heme, Main on libnode.
  const hookPath = join(outDir, 'cmd', 'emoon', 'renderer_backend_default.mbt')
  let hookSrc = readFileSync(hookPath, 'utf8')
  hookSrc = hookSrc.replace(
    'fn register_build_renderer_backend() -> Unit {\n  ()\n}',
    'fn register_build_renderer_backend() -> Unit {\n  @heme_renderer.register_heme_window_backends()\n}',
  )
  writeFileSync(hookPath, hookSrc)
}

const buildEnv = { ...process.env }
if (!standalone) {
  const ccWrapDir = join(outDir, 'native', 'libnode_shim', 'build', 'cc-wrap')
  if (existsSync(join(ccWrapDir, 'cc'))) {
    buildEnv.EMOON_REAL_CC = execFileSync('sh', ['-c', 'command -v cc'], { encoding: 'utf8' }).trim()
    buildEnv.PATH = `${ccWrapDir}:${buildEnv.PATH ?? ''}`
  }
}

const run = (cmd, argv) => {
  const res = spawnSync(cmd, argv, { cwd: outDir, encoding: 'utf8', env: buildEnv, maxBuffer: 64 * 1024 * 1024 })
  if (res.status !== 0) {
    const combined = `${res.stdout ?? ''}\n${res.stderr ?? ''}`
    const filtered = []
    let inWarning = false
    for (const line of combined.split('\n')) {
      if (/^Warning: \[/.test(line)) {
        inWarning = true
        continue
      }
      if (inWarning) {
        if (/^\s*─+╯\s*$/.test(line)) inWarning = false
        continue
      }
      filtered.push(line)
    }
    console.error(filtered.join('\n').slice(-20000))
    process.exit(res.status ?? 1)
  }
}

if (!standalone) {
  run('moon', ['test', '--target', 'native', '-p', 'f4ah6o/emoon/heme_renderer'])
}
run('moon', ['build', '--target', 'native', '--release', 'cmd/emoon'])

const candidates = [
  join(outDir, '_build', 'native', 'release', 'build', 'f4ah6o', 'emoon', 'cmd', 'emoon', 'emoon.exe'),
  join(outDir, '_build', 'native', 'release', 'build', 'cmd', 'emoon', 'emoon.exe'),
]
const binPath = candidates.find((p) => existsSync(p))
assert.ok(binPath, `built binary not found in: ${candidates.join(', ')}`)
const stableName = standalone ? 'emoon-heme-standalone.exe' : 'emoon-heme.exe'
const stableBin = join(outDir, stableName)
rmSync(stableBin, { force: true })
symlinkSync(binPath, stableBin)
console.log(`EMOON_HEME_BINARY=${stableBin} -> ${binPath}`)

if (packAppDir) {
  const stageDir = mkdtempSync(join(tmpdir(), 'emoon-heme-pack-stage-'))
  try {
    mkdirSync(join(stageDir, 'resources'), { recursive: true })
    cpSync(packAppDir, join(stageDir, 'resources', 'app'), {
      recursive: true,
      filter: (p) => basename(p) !== '.git',
    })
    mkdirSync(dirname(packOut), { recursive: true })
    const realRuntime = realpathSync(binPath)
    const packRes = spawnSync(
      packerBin,
      ['--runtime', realRuntime, '--dir', stageDir, '--level', String(packLevel), '--out', packOut],
      { encoding: 'utf8', maxBuffer: 16 * 1024 * 1024 },
    )
    assert.equal(
      packRes.status,
      0,
      `emoon-pack failed (status=${packRes.status}): ${packRes.stderr || packRes.stdout}`,
    )
    chmodSync(packOut, 0o755)
    console.log(`EMOON_HEME_PACKED_BINARY=${packOut}`)
  } finally {
    rmSync(stageDir, { recursive: true, force: true })
  }
}

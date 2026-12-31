#!/usr/bin/env node
// Verifies cross-file consistency across integration.lock.json, moon.work,
// moon.mod, flake.nix, scripts/bootstrap_workspace.sh, and GitHub Actions CI.
import assert from 'node:assert/strict'
import { accessSync, constants, existsSync, readFileSync } from 'node:fs'
import { resolve } from 'node:path'

const ROOT = resolve('.')
const HEX_40 = /^[0-9a-f]{40}$/

function read(rel) {
  const full = resolve(ROOT, rel)
  assert.ok(existsSync(full), `missing required file: ${rel}`)
  return readFileSync(full, 'utf8')
}

const lock = JSON.parse(read('integration.lock.json'))
assert.equal(lock.schemaVersion, 1, 'integration.lock.json schemaVersion must be 1')
assert.ok(Array.isArray(lock.workspaceMembers), 'workspaceMembers must be an array')
assert.ok(lock.workspaceMembers.includes('./emoon'), 'workspaceMembers must include ./emoon')
assert.ok(lock.workspaceMembers.includes('./heme'), 'workspaceMembers must include ./heme')
assert.ok(lock.workspaceMembers.includes('./gpui.mbt'), 'workspaceMembers must include ./gpui.mbt')

for (const key of ['heme', 'gpui']) {
  const entry = lock.repositories?.[key]
  assert.ok(entry, `integration.lock.json missing repositories.${key}`)
  assert.match(entry.sha, HEX_40, `repositories.${key}.sha must be 40-char lowercase hex`)
  assert.ok(typeof entry.url === 'string' && entry.url.startsWith('https://'), `repositories.${key}.url invalid`)
}

const moonWork = read('moon.work')
assert.ok(moonWork.includes('"."'), 'moon.work must include "."')
assert.ok(moonWork.includes('"../heme"'), 'moon.work must include "../heme"')

const moonMod = read('moon.mod')
assert.ok(moonMod.includes('name = "f4ah6o/emoon"'), 'moon.mod name mismatch')
assert.ok(moonMod.includes('preferred_target = "native"'), 'moon.mod must target native')
assert.ok(moonMod.includes('"f4ah6o/heme@'), 'moon.mod must import f4ah6o/heme')
assert.ok(moonMod.includes('"f4ah6o/gpui@'), 'moon.mod must import f4ah6o/gpui')

const flake = read('flake.nix')
for (const pkg of ['pkgs.zstd', 'pkgs.openssl', 'pkgs.wayland', 'pkgs.libxkbcommon', 'pkgs.xorg.libX11', 'pkgs.pango', 'pkgs.fontconfig', 'pkgs.freetype', 'pkgs.nodejs_22']) {
  assert.ok(flake.includes(pkg), `flake.nix missing required dependency: ${pkg}`)
}

const bootstrapPath = resolve(ROOT, 'scripts/bootstrap_workspace.sh')
accessSync(bootstrapPath, constants.X_OK)
const bootstrap = read('scripts/bootstrap_workspace.sh')
assert.ok(bootstrap.includes('integration.lock.json'), 'bootstrap_workspace.sh must reference integration.lock.json')
assert.ok(bootstrap.includes('--mode'), 'bootstrap_workspace.sh must support --mode')

const workflows = [
  '.github/workflows/ci.yml',
  '.github/workflows/e1-heme-renderer.yml',
  '.github/workflows/fiddle-linux-verify.yml',
  '.github/workflows/perf-bench.yml',
  '.github/workflows/bump-gpui.yml',
]
for (const wf of workflows) {
  const text = read(wf)
  assert.ok(
    text.includes('bootstrap_workspace.sh --mode locked'),
    `${wf} must bootstrap workspace in locked mode`,
  )
  assert.equal(
    text.includes('patch_gpui_mbtx'),
    false,
    `${wf} must not reference removed patch_gpui_mbtx.mbtx`,
  )
}

console.log(JSON.stringify({
  ok: true,
  checkedFiles: [
    'integration.lock.json',
    'moon.work',
    'moon.mod',
    'flake.nix',
    'scripts/bootstrap_workspace.sh',
    ...workflows,
  ],
  lockedPins: {
    heme: lock.repositories.heme.sha,
    gpui: lock.repositories.gpui.sha,
    minimalRepro: lock.upstream?.minimalRepro?.ref ?? null,
  },
  gpuiMoonModImport: /"f4ah6o\/gpui@[^"]+"/.exec(moonMod)?.[0] ?? null,
  hemeMoonModImport: /"f4ah6o\/heme@[^"]+"/.exec(moonMod)?.[0] ?? null,
}, null, 2))

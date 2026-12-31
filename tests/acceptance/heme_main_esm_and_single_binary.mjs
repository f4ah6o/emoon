#!/usr/bin/env node
// Acceptance tests for unified Pure MoonBit `f4ah6o/heme` standalone runtime:
// 1. Token-aware ESM transformation in Main & ELECTRON_RUN_AS_NODE=1
//    (default/named/namespace imports, exports, plus string/comment literals
//    containing `import`/`export` that must NOT be rewritten).
// 2. Unpacked built-in VFS (`/@emoon-vfs`) self-test and manifest verification.
// 3. Single-binary self-extracting packed executable (`emoon-pack`) with CLI
//    argument forwarding into the unpacked app's `process.argv`.
// 4. `ipcMain.on` + `event.returnValue` (`sendSync`) wiring in heme Main.
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { chmodSync, existsSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'

const ROOT = resolve(import.meta.dirname, '../..')
const args = process.argv.slice(2)
function opt(name, fallback = '') {
  const i = args.indexOf(name)
  return i >= 0 && i + 1 < args.length ? args[i + 1] : fallback
}

const defaultBin = existsSync(join(ROOT, '_build/native/release/build/f4ah6o/emoon/cmd/emoon/emoon.exe'))
  ? join(ROOT, '_build/native/release/build/f4ah6o/emoon/cmd/emoon/emoon.exe')
  : join(ROOT, '_build/native/release/build/cmd/emoon/emoon.exe')
const binary = resolve(opt('--binary', defaultBin))
const packer = resolve(opt('--packer', join(ROOT, 'native/packed/build/emoon-pack')))

assert.ok(existsSync(binary), `emoon binary not found: ${binary}`)

const workDir = mkdtempSync(join(tmpdir(), 'emoon-heme-esm-single-'))
try {
  // 1. Token-aware ESM in ELECTRON_RUN_AS_NODE=1 (.mjs with imports, exports, and decoy strings/comments)
  {
    const esmDir = join(workDir, 'cli-esm')
    mkdirSync(esmDir, { recursive: true })
    writeFileSync(
      join(esmDir, 'helper.mjs'),
      [
        "import path from 'node:path'",
        'export const GREETING = "import fake from \'should-not-rewrite\'"',
        '// export default function commentDecoy() {}',
        '/* import * as blockCommentDecoy from "nope" */',
        'export function combine(a, b) { return path.join(a, b) }',
        'export default "default-ok"',
      ].join('\n') + '\n',
    )
    writeFileSync(
      join(esmDir, 'entry.mjs'),
      [
        "import assert from 'node:assert/strict'",
        "import defVal, { GREETING, combine as joinParts } from './helper.mjs'",
        "import * as helperNs from './helper.mjs'",
        'assert.equal(defVal, "default-ok")',
        'assert.equal(GREETING, "import fake from \'should-not-rewrite\'")',
        'assert.equal(joinParts("alpha", "beta"), "alpha/beta")',
        'assert.equal(helperNs.default, "default-ok")',
        'console.log("ESM_CLI_PASS:" + process.argv.slice(2).join(","))',
      ].join('\n') + '\n',
    )
    const r = spawnSync(binary, [join(esmDir, 'entry.mjs'), '--flag=one', 'two'], {
      env: { PATH: '/usr/bin:/bin', ELECTRON_RUN_AS_NODE: '1' },
      encoding: 'utf8',
      timeout: 15000,
    })
    assert.equal(r.status, 0, `ESM CLI failed (status=${r.status}):\nstdout:\n${r.stdout}\nstderr:\n${r.stderr}`)
    assert.match(r.stdout, /ESM_CLI_PASS:--flag=one,two/)
  }

  // 2. Main process ESM app (`"type": "module"`) + `ipcMain.on` / `_sendSync` verification
  {
    const appDir = join(workDir, 'main-esm-app')
    mkdirSync(appDir, { recursive: true })
    writeFileSync(
      join(appDir, 'package.json'),
      JSON.stringify({ name: 'main-esm-test', version: '1.0.0', type: 'module', main: 'main.js' }, null, 2) + '\n',
    )
    writeFileSync(
      join(appDir, 'util.js'),
      [
        'export const LITERAL = "export const notAnExport = 1"',
        'export function double(n) { return n * 2 }',
      ].join('\n') + '\n',
    )
    writeFileSync(
      join(appDir, 'main.js'),
      [
        "import { app, ipcMain } from 'electron'",
        "import { LITERAL, double as dbl } from './util.js'",
        'ipcMain.on("sync:double", (event, n) => { event.returnValue = dbl(n) })',
        'const syncRes = ipcMain._sendSync(1, "sync:double", JSON.stringify([21]))',
        'console.log("MAIN_ESM_SYNC=" + syncRes + " LITERAL=" + LITERAL + " ARGS=" + JSON.stringify(process.argv.slice(1)))',
        'app.quit()',
      ].join('\n') + '\n',
    )
    const userData = join(workDir, 'ud-main-esm')
    mkdirSync(userData, { recursive: true })
    const r = spawnSync(binary, ['--app-dir', appDir, '--custom-arg=42'], {
      env: { PATH: '/usr/bin:/bin', EMOON_USER_DATA_DIR: userData },
      encoding: 'utf8',
      timeout: 15000,
    })
    const combined = `${r.stdout}\n${r.stderr}`
    assert.equal(r.status, 0, `Main ESM app failed (status=${r.status}):\n${combined}`)
    assert.match(combined, /emoon: main_backend backend=heme libnode=false v8_main_contexts=0/)
    assert.match(combined, /MAIN_ESM_SYNC=42 LITERAL=export const notAnExport = 1/)
    assert.match(combined, /--custom-arg=42/)
  }

  // 3. Built-in VFS self-test (unpacked binary)
  {
    const r = spawnSync(binary, ['--self-test'], {
      env: { PATH: '/usr/bin:/bin' },
      encoding: 'utf8',
      timeout: 15000,
    })
    assert.equal(r.status, 0, `--self-test failed (status=${r.status}):\n${r.stdout}\n${r.stderr}`)
  }

  // 4. Packed single-binary CLI argument forwarding (Linux ELF emoon-pack)
  if (process.platform === 'linux' && existsSync(packer)) {
    const stageDir = join(workDir, 'packed-stage')
    const appDir = join(stageDir, 'resources', 'app')
    mkdirSync(appDir, { recursive: true })
    writeFileSync(
      join(appDir, 'package.json'),
      JSON.stringify({ name: 'packed-cli-args', version: '1.0.0', type: 'module', main: 'main.js' }, null, 2) + '\n',
    )
    writeFileSync(
      join(appDir, 'main.js'),
      [
        "import { app } from 'electron'",
        'console.log("PACKED_ARGS=" + JSON.stringify(process.argv.slice(1)))',
        'app.quit()',
      ].join('\n') + '\n',
    )
    const packedBin = join(workDir, 'packed-cli-app')
    const packRes = spawnSync(packer, ['--runtime', binary, '--dir', stageDir, '--level', '1', '--out', packedBin], {
      encoding: 'utf8',
      timeout: 30000,
    })
    assert.equal(packRes.status, 0, `emoon-pack failed:\n${packRes.stdout}\n${packRes.stderr}`)
    chmodSync(packedBin, 0o755)
    rmSync(stageDir, { recursive: true, force: true })

    const xdgCache = join(workDir, 'xdg-cache')
    const userData = join(workDir, 'ud-packed')
    mkdirSync(xdgCache, { recursive: true })
    mkdirSync(userData, { recursive: true })
    const runRes = spawnSync(packedBin, ['--hello-packed', 'arg2'], {
      cwd: workDir,
      env: {
        PATH: '/nonexistent',
        HOME: workDir,
        XDG_CACHE_HOME: xdgCache,
        EMOON_USER_DATA_DIR: userData,
      },
      encoding: 'utf8',
      timeout: 20000,
    })
    const combined = `${runRes.stdout}\n${runRes.stderr}`
    assert.equal(runRes.status, 0, `packed single binary failed (status=${runRes.status}):\n${combined}`)
    assert.match(combined, /PACKED_ARGS=\["--hello-packed","arg2"\]/)
  }

  console.log(
    JSON.stringify(
      {
        status: 'PASS',
        binary,
        checks: [
          'esm_cli_token_aware',
          'main_esm_and_send_sync',
          'builtin_vfs_self_test',
          process.platform === 'linux' && existsSync(packer) ? 'packed_single_binary_cli_args' : 'packed_single_binary_skipped_non_linux',
        ],
      },
      null,
      2,
    ),
  )
} finally {
  rmSync(workDir, { recursive: true, force: true })
}

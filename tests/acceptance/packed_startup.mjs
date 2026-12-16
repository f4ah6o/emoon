// Linux: node tests/acceptance/packed_startup.mjs <emoon-pack> <emoon>
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { mkdirSync, mkdtempSync, renameSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'

assert.equal(process.argv.length, 4, 'expected packer and runtime')
const [packer, runtime] = process.argv.slice(2).map(p => resolve(p))
const cwd = mkdtempSync(join(tmpdir(), 'emoon-portable-'))
const dist = join(cwd, 'dist')
const app = join(dist, 'resources/app')
const env = { HOME: cwd, PATH: '/no-node', XDG_CACHE_HOME: join(cwd, 'cache'),
  EMOON_USER_DATA_DIR: join(cwd, 'profile'), TMPDIR: cwd }
function run(exe, args) {
  const r = spawnSync(exe, args, { env, cwd, timeout: 30000, encoding: 'utf8' })
  assert.ifError(r.error)
  assert.equal(r.status, 0, `${r.signal ?? ""} ${r.stderr} ${r.stdout}`)
  return r.stdout
}
try {
  mkdirSync(app, { recursive: true })
  writeFileSync(join(app, 'package.json'), JSON.stringify({
    name: 'portable-test', version: '1.0.0', main: 'entry.js', type: 'module',
  }))
  writeFileSync(join(dist, 'resources/probe'), Buffer.from([0,255,128]))
  writeFileSync(join(app, 'entry.js'), [
    "import { app } from 'electron'",
    "import assert from 'node:assert/strict'",
    "import { readFileSync } from 'node:fs'",
    "import { execFileSync, spawn } from 'node:child_process'",
    "import { once } from 'node:events'",
    "import { join } from 'node:path'",
    "assert.equal(app.getAppPath(), join(process.resourcesPath, 'app'))",
    "assert.deepEqual([...readFileSync(join(process.resourcesPath, 'probe'))], [0,255,128])",
    "const child = execFileSync(process.execPath, ['-p', 'process.execPath'], {",
    "  env: {...process.env, ELECTRON_RUN_AS_NODE: '1'}, timeout: 5000, encoding: 'utf8' })",
    "assert.equal(child.trim(), process.execPath)",
    "const worker = spawn(process.execPath, ['-e',",
    "  \"process.once('message', msg => { process.send([msg, process.execPath]); process.disconnect() })\"], {",
    "  env: {...process.env, ELECTRON_RUN_AS_NODE: '1'}, timeout: 5000,",
    "  stdio: ['ignore','pipe','pipe','ipc'] })",
    "const closed = once(worker, 'close')",
    "const reply = once(worker, 'message')",
    "worker.send({type: 'ping', seq: 19})",
    "Promise.all([reply, closed]).then(([[msg], status]) => {",
    "  assert.deepEqual(msg, [{type:'ping', seq:19}, process.execPath])",
    "  assert.deepEqual(status, [0,null])",
    "  console.log('portable ready:', app.isPackaged)",
    "})",
  ].join('\n'))
  assert.match(run(runtime, ['--app-dir', app]), /portable ready: false/)
  const out = join(cwd, 'packed')
  run(packer, ['--runtime', runtime, '--dir', dist, '--out', out])
  rmSync(dist, { recursive: true })
  assert.match(run(out, []), /portable ready: true/)
  const moved = join(cwd, 'renamed app')
  renameSync(out, moved)
  assert.match(run(moved, []), /portable ready: true/)
  console.log('Packed startup PASS')
} finally {
  rmSync(cwd, { recursive: true, force: true })
}

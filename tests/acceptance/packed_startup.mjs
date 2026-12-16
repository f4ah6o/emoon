// Linux: node tests/acceptance/packed_startup.mjs <emoon-pack> <emoon>
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { closeSync, mkdirSync, mkdtempSync, openSync, readSync, renameSync, rmSync,
  lstatSync, readdirSync, readFileSync, symlinkSync, unlinkSync,
  statSync, truncateSync, writeFileSync, writeSync } from 'node:fs'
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
  // Reject stale bytes even when size and permissions match. Never follow a
  // substituted link when invalidating the old tree or publishing a repair.
  const base = join(env.XDG_CACHE_HOME, 'emoon/packed-v1')
  const keys = readdirSync(base).filter(name => /^[a-f0-9]{64}$/.test(name))
  assert.equal(keys.length, 1)
  const probe = join(base, keys[0], 'resources/probe')
  const valid = Buffer.from([0, 255, 128])
  const corrupt = Buffer.from([1, 255, 128])
  writeFileSync(probe, corrupt)
  assert.match(run(moved, []), /portable ready: true/)
  assert.deepEqual(readFileSync(probe), valid)
  const outside = join(cwd, 'outside')
  writeFileSync(outside, corrupt)
  unlinkSync(probe)
  symlinkSync(outside, probe)
  assert.match(run(moved, []), /portable ready: true/)
  assert.ok(lstatSync(probe).isFile())
  assert.deepEqual(readFileSync(probe), valid)
  assert.deepEqual(readFileSync(outside), corrupt)
  // A previously verified cache must never hide damage to the executable.
  const rejectDamage = () => {
    const r = spawnSync(moved, [], { env, cwd, timeout: 10000, encoding: 'utf8' })
    assert.ifError(r.error)
    assert.equal(r.status, 1, r.stderr)
    assert.match(r.stdout, /invalid distribution or extraction failure/)
    assert.doesNotMatch(r.stdout, /portable ready/)
  }
  const size = statSync(moved).size
  for (const offset of [statSync(runtime).size, size - 161, size - 160]) {
    const byte = Buffer.alloc(1)
    function flip() {
      const fd = openSync(moved, 'r+')
      try {
        assert.equal(readSync(fd, byte, 0, 1, offset), 1)
        byte[0] ^= 1
        assert.equal(writeSync(fd, byte, 0, 1, offset), 1)
      } finally { closeSync(fd) }
    }
    flip()
    rejectDamage()
    flip()
  }
  assert.match(run(moved, []), /portable ready: true/)
  truncateSync(moved, size - 1)
  rejectDamage()
  console.log('Packed startup PASS')
} finally {
  rmSync(cwd, { recursive: true, force: true })
}

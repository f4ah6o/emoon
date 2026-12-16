import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { mkdtempSync, writeFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
const dir = mkdtempSync(join(tmpdir(), 'emoon-exit-'))
try {
  writeFileSync(join(dir, 'package.json'), JSON.stringify({ name: 'exit-test', version: '1.0.0', type: 'module', main: 'main.js' }))
  for (const [code, expected] of [['app.exit(0)', 0], ['app.exit(7)', 1], ["throw Error('failure')", 1]]) {
    writeFileSync(join(dir, 'main.js'), `import { app } from 'electron'; setImmediate(() => { ${code} })`)
    const child = spawnSync(process.argv[2], ['--app-dir', dir], { timeout: 10000, env: { ...process.env, HOME: dir } })
    assert.ifError(child.error)
    assert.equal(child.signal, null)
    assert.equal(child.status, expected, code)
  }
  console.log('embedded Main success/failure distinction PASS')
} finally {
  rmSync(dir, { recursive: true, force: true })
}

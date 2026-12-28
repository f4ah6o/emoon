import { test } from 'node:test'
import assert from 'node:assert/strict'
import { mkdtempSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { execFileSync, spawn } from 'node:child_process'
import { createInterface } from 'node:readline'
import { once } from 'node:events'
import { fileURLToPath } from 'node:url'

test('concurrent native diagnostic JSON lines exceed PIPE_BUF without mixing', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'emoon-layout-lines-'))
  try {
    const binary = join(dir, 'writer')
    execFileSync(process.env.CC || 'cc', ['-std=c11','-Wall','-Wextra','-Werror','-pthread',
      fileURLToPath(new URL('../../tests/fixtures/layout-diagnostics/concurrent.c', import.meta.url)),
      '-o', binary])
    const child = spawn(binary, [], {stdio: ['ignore','pipe','inherit']})
    const exit = once(child, 'exit')
    const seen = new Set()
    for await (const line of createInterface({input: child.stdout})) {
      assert.ok(line.startsWith('emoon: layout '))
      const [{writer, seq, text}] = JSON.parse(line.slice('emoon: layout '.length))
      assert.ok(writer >= 0 && writer < 4 && seq >= 0 && seq < 60)
      assert.equal(text, String.fromCharCode(97 + writer).repeat(32768))
      assert.ok(!seen.has(writer + ':' + seq))
      seen.add(writer + ':' + seq)
    }
    assert.deepEqual(await exit, [0, null])
    assert.equal(seen.size, 240)
  } finally {
    rmSync(dir, {recursive: true, force: true})
  }
})

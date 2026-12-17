import { test } from 'node:test'
import assert from 'node:assert/strict'
import { EventEmitter } from 'node:events'
import { isolated } from './d05-isolation.mjs'
import { fixture } from './d05-model.mjs'

test('D05 refuses inherited namespace, external interface, route or non-private PID', () => {
  const lo = [{ address: '127.0.0.1', internal: true }]
  const check = (net, pid, interfaces, routes = [[], []]) => isolated('host', net, pid, interfaces, routes)
  assert.ok(check('private', 1, {lo}))
  assert.ok(!check('host', 1, {lo}))
  assert.ok(!check('private', 2, {lo}))
  assert.ok(!check('private', 1, {lo, eth0: []}))
  assert.ok(!check('private', 1, {lo}, [[], [{dst:'default'}]]))
})

class Response extends EventEmitter {
  body = ''
  writeHead(status) { this.status = status }
  write(chunk) { this.body += chunk }
  end(chunk = '') { this.write(chunk); this.writableEnded = true; this.emit('close') }
}
function turn(m, prompt, folder = m.folder) {
  const res = new Response()
  const messages = [{ role: 'user', content: [folder, prompt] }]
  if (prompt === m.second) messages.unshift({ role: 'assistant', content: m.final })
  m.respond({ tools: [{}], messages }, res)
  return res
}

test('D05 gates final SSE on GUI and requires unfinished response close after stop', () => {
  const m = fixture('abc')
  m.respond({}, new Response())
  assert.equal(m.turns, 0)
  const first = turn(m, m.first)
  assert.ok(first.body.includes(m.partial) && !first.body.includes(m.final))
  assert.ok(!first.writableEnded)
  m.release()
  assert.ok(first.body.includes(m.final) && first.body.includes('message_stop') && first.writableEnded)
  const held = turn(m, m.second)
  assert.ok(held.body.includes(m.held) && !m.disconnected)
  m.stopping = true
  held.emit('close')
  assert.ok(m.disconnected && !m.failed)
  assert.equal(turn(m, m.first).status, 400)
  assert.ok(m.failed)
})

test('D05 rejects wrong workspace and premature disconnect', () => {
  const bad = fixture('x')
  assert.equal(turn(bad, bad.first, 'other').status, 400)
  const m = fixture('y')
  turn(m, m.first); m.release()
  turn(m, m.second).emit('close')
  assert.ok(m.failed && !m.disconnected)
})

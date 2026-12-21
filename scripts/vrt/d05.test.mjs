import { test } from 'node:test'
import assert from 'node:assert/strict'
import { EventEmitter } from 'node:events'
import { isolated } from './d05-isolation.mjs'
import { fixture } from './d05-model.mjs'
import { diffPixels, hasDisplayDelta } from './d05-diag.mjs'
import {
  evaluateQuitOutcome,
  parseChildExitLine,
  verifyHostChildLifecycle,
  verifyHostChildSnapshot,
} from './d05-host-child.mjs'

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
  end(chunk = '') { this.write(chunk); this.writableEnded = true; this.emit('finish'); this.emit('close') }
}
function turn(m, prompt, folder = m.folder) {
  const res = new Response()
  const messages = [{ role: 'user', content: [folder, prompt] }]
  if (prompt === m.second) messages.unshift({ role: 'assistant', content: m.final })
  m.respond({ tools: [{}], messages }, res)
  return res
}

test('D05 gates final SSE on GUI and requires ordered Esc Esc before unfinished response close', () => {
  const m = fixture('abc')
  m.respond({}, new Response())
  assert.equal(m.turns, 0)
  const first = turn(m, m.first)
  assert.ok(first.body.includes(m.partial) && !first.body.includes(m.final))
  assert.ok(!first.writableEnded)
  m.release()
  assert.ok(first.body.includes(m.final) && first.body.includes('message_stop') && first.writableEnded)
  assert.ok(m.trace.some(e => e.event === 'sse_turn1_partial_written'))
  assert.ok(m.trace.some(e => e.event === 'sse_turn1_release_called'))
  assert.ok(m.trace.some(e => e.event === 'sse_turn1_final_written'))
  const held = turn(m, m.second)
  assert.ok(held.body.includes(m.held) && !m.disconnected)
  m.recordEscape(1)
  m.recordEscape(2)
  held.emit('close')
  assert.ok(m.disconnected && !m.failed)
  const events = m.trace.map(e => e.event)
  const iHeld = events.indexOf('sse_turn2_held_written')
  const iEsc1 = events.indexOf('abort_key_1')
  const iEsc2 = events.indexOf('abort_key_2')
  const iReq = events.indexOf('abort_requested')
  const iClose = events.indexOf('sse_turn2_close')
  assert.ok(iHeld >= 0 && iHeld < iEsc1 && iEsc1 < iEsc2 && iEsc2 < iReq && iReq < iClose)
  assert.equal(turn(m, m.first).status, 400)
  assert.ok(m.failed)
})

test('D05 rejects wrong workspace, natural disconnect before Esc, and disconnect after only 1 Esc', () => {
  const bad = fixture('x')
  assert.equal(turn(bad, bad.first, 'other').status, 400)

  // Counterexample 1: natural disconnect during pre-Escape delay must fail even if stopping was toggled manually
  const preEsc = fixture('y')
  turn(preEsc, preEsc.first); preEsc.release()
  const held1 = turn(preEsc, preEsc.second)
  preEsc.stopping = true
  held1.emit('close')
  assert.ok(preEsc.failed && !preEsc.disconnected)

  // Counterexample 2: disconnect after only 1 Escape must fail
  const oneEsc = fixture('z')
  turn(oneEsc, oneEsc.first); oneEsc.release()
  const held2 = turn(oneEsc, oneEsc.second)
  oneEsc.recordEscape(1)
  held2.emit('close')
  assert.ok(oneEsc.failed && !oneEsc.disconnected)
})

for (const seq of [[1, 1], [2, 1]]) {
  test(`D05 rejects invalid Esc sequence ${seq.join(',')}`, () => {
    const m = fixture('seq')
    turn(m, m.first); m.release()
    const held = turn(m, m.second)
    for (const s of seq) m.recordEscape(s)
    held.emit('close')
    assert.equal(m.disconnected, false)
    assert.equal(m.failed, true)
  })
}

test('D05 rejects Esc recorded before held response and isolates retry key mixing', () => {
  // Esc recorded before turn-2 held response is written must be rejected.
  const early = fixture('early')
  turn(early, early.first); early.release()
  early.recordEscape(1)
  early.recordEscape(2)
  const heldEarly = turn(early, early.second)
  heldEarly.emit('close')
  assert.equal(early.disconnected, false)
  assert.equal(early.failed, true)

  // Diagnostic retry attempt (attempt=2) must never complete a partial attempt=1 or satisfy disconnect.
  const mixed = fixture('mixed')
  turn(mixed, mixed.first); mixed.release()
  const heldMixed = turn(mixed, mixed.second)
  mixed.recordEscape(1, { attempt: 1 })
  mixed.recordEscape(2, { attempt: 2 })
  heldMixed.emit('close')
  assert.equal(mixed.disconnected, false)
  assert.equal(mixed.failed, true)

  // Diagnostic retry (attempt=2) sending full 1,2 after attempt=1 never ran must still not pass.
  const retryOnly = fixture('retry')
  turn(retryOnly, retryOnly.first); retryOnly.release()
  const heldRetry = turn(retryOnly, retryOnly.second)
  retryOnly.recordEscape(1, { attempt: 2 })
  retryOnly.recordEscape(2, { attempt: 2 })
  heldRetry.emit('close')
  assert.equal(retryOnly.disconnected, false)
  assert.equal(retryOnly.failed, true)
})

test('D05 separates Escape start and delivery confirmation, including close during send', () => {
  // Close arriving during Esc 1 send must fail.
  const during1 = fixture('d1')
  turn(during1, during1.first); during1.release()
  const held1 = turn(during1, during1.second)
  during1.recordEscapeStart(1)
  held1.emit('close')
  during1.recordEscapeDelivered(1)
  assert.equal(during1.disconnected, false)
  assert.equal(during1.failed, true)

  // Close arriving during Esc 2 send stays failed if Esc 2 delivery fails or is never confirmed.
  const failedSend2 = fixture('d2fail')
  turn(failedSend2, failedSend2.first); failedSend2.release()
  const held2Fail = turn(failedSend2, failedSend2.second)
  failedSend2.recordEscapeStart(1)
  failedSend2.recordEscapeDelivered(1)
  failedSend2.recordEscapeStart(2)
  held2Fail.emit('close')
  assert.equal(failedSend2.disconnected, false)
  assert.equal(failedSend2.failed, true)
  failedSend2.recordEscapeDelivered(2, { ok: false })
  assert.equal(failedSend2.disconnected, false)
  assert.equal(failedSend2.failed, true)

  // Close arriving while Esc 2 is in flight succeeds only once Esc 2 delivery is confirmed.
  const during2 = fixture('d2ok')
  turn(during2, during2.first); during2.release()
  const held2Ok = turn(during2, during2.second)
  during2.recordEscapeStart(1)
  during2.recordEscapeDelivered(1)
  during2.recordEscapeStart(2)
  held2Ok.emit('close')
  assert.equal(during2.disconnected, false)
  during2.recordEscapeDelivered(2, { ok: true })
  assert.equal(during2.disconnected, true)
  assert.equal(during2.failed, false)
})

test('D05 diffPixels and hasDisplayDelta reject outside-only 1px changes when panelBox is present', () => {
  const a = Buffer.alloc(4 * 4 * 4, 0)
  const b = Buffer.from(a)
  b[(1 * 4 + 2) * 4] = 255
  const insideBox = { x: 2, y: 1, width: 2, height: 2 }
  const outsideBox = { x: 0, y: 0, width: 2, height: 1 }

  const inside = diffPixels(a, b, 4, 4, insideBox)
  assert.equal(inside.comparable, true)
  assert.equal(inside.fullDiffPixels, 1)
  assert.equal(inside.regionDiffPixels, 1)
  assert.equal(hasDisplayDelta(a, b, 4, 4, insideBox), true)

  const outside = diffPixels(a, b, 4, 4, outsideBox)
  assert.equal(outside.fullDiffPixels, 1)
  assert.equal(outside.regionDiffPixels, 0)
  assert.equal(hasDisplayDelta(a, b, 4, 4, outsideBox), false)
})

test('D05 Host child identity and lifecycle verify parent linkage and reject wrong processes', () => {
  const parentSha = 'a'.repeat(64)
  const hostSha = 'b'.repeat(64)
  const baseCandidate = {
    pid: 200,
    ppid: 100,
    exe: '/cache/resources/runtime/node-mbt',
    exeSha256: hostSha,
    parentExe: '/tmp/dsh',
    parentSha256: parentSha,
    cmdline: ['/cache/resources/runtime/node-mbt', '--node-mbt-compat=dsh', '/app/dsh-desktop-host/lib/index.js'],
  }

  const startup = verifyHostChildSnapshot({
    phase: 'startup',
    expectedParentPid: 100,
    expectedParentSha256: parentSha,
    expectedHostSha256: hostSha,
    expectedHostFlag: '--node-mbt-compat=dsh',
    candidates: [
      { ...baseCandidate, pid: 999, ppid: 888 }, // unrelated process must be ignored
      baseCandidate,
    ],
  })
  assert.equal(startup.hostPid, 200)
  assert.equal(startup.parentPid, 100)

  const conversation = verifyHostChildSnapshot({
    phase: 'conversation',
    expectedParentPid: 100,
    expectedParentSha256: parentSha,
    expectedHostSha256: hostSha,
    expectedHostFlag: '--node-mbt-compat=dsh',
    candidates: [baseCandidate],
  })
  const restart = verifyHostChildSnapshot({
    phase: 'restart',
    expectedParentPid: 300,
    expectedParentSha256: parentSha,
    expectedHostSha256: hostSha,
    expectedHostFlag: '--node-mbt-compat=dsh',
    candidates: [{ ...baseCandidate, pid: 400, ppid: 300 }],
  })
  assert.equal(verifyHostChildLifecycle({ startupProof: startup, conversationProof: conversation, restartProof: restart }), true)

  // Reject unrelated process when expected parent has no child
  assert.throws(() => verifyHostChildSnapshot({
    phase: 'startup',
    expectedParentPid: 100,
    expectedParentSha256: parentSha,
    expectedHostSha256: hostSha,
    candidates: [{ ...baseCandidate, pid: 999, ppid: 888 }],
  }), /Host child linkage failed/)

  // Reject parent SHA mismatch
  assert.throws(() => verifyHostChildSnapshot({
    phase: 'startup',
    expectedParentPid: 100,
    expectedParentSha256: 'c'.repeat(64),
    expectedHostSha256: hostSha,
    candidates: [baseCandidate],
  }), /Parent executable SHA-256 mismatch/)
})

test('D05 quit outcome enforces Host shutdown-complete, exit=0, signal=null and rejects negative cases', () => {
  const parsed = parseChildExitLine('emoon: child_exit {"pid":200,"ppid":100,"exitCode":0,"signal":null,"shutdownComplete":true}')
  assert.deepEqual(parsed, { pid: 200, ppid: 100, exitCode: 0, signal: null, shutdownComplete: true })

  // Happy path
  assert.equal(evaluateQuitOutcome({
    parentExitCode: 0,
    parentSignal: null,
    liveDescendants: 0,
    requireHostChildExit: true,
    expectedParentPid: 100,
    expectedHostPid: 200,
    hostChildExit: parsed,
  }).ok, true)

  // Negative 1: child abnormal exit (parent exit=0)
  const childAbnormal = evaluateQuitOutcome({
    parentExitCode: 0,
    parentSignal: null,
    liveDescendants: 0,
    requireHostChildExit: true,
    expectedParentPid: 100,
    expectedHostPid: 200,
    hostChildExit: { pid: 200, ppid: 100, exitCode: 1, signal: null, shutdownComplete: true },
  })
  assert.equal(childAbnormal.ok, false)

  // Negative 2: parent-only success (missing child exit notification)
  const parentOnly = evaluateQuitOutcome({
    parentExitCode: 0,
    parentSignal: null,
    liveDescendants: 0,
    requireHostChildExit: true,
    expectedParentPid: 100,
    expectedHostPid: 200,
    hostChildExit: null,
  })
  assert.equal(parentOnly.ok, false)

  // Negative 3: abnormal exit after shutdown-complete ACK (e.g. SIGABRT in JS_FreeRuntime)
  const abortAfterAck = evaluateQuitOutcome({
    parentExitCode: 0,
    parentSignal: null,
    liveDescendants: 0,
    requireHostChildExit: true,
    expectedParentPid: 100,
    expectedHostPid: 200,
    hostChildExit: { pid: 200, ppid: 100, exitCode: null, signal: 'SIGABRT', shutdownComplete: true },
  })
  assert.equal(abortAfterAck.ok, false)

  // Negative 4: forced kill (SIGKILL)
  const sigkill = evaluateQuitOutcome({
    parentExitCode: 0,
    parentSignal: null,
    liveDescendants: 0,
    requireHostChildExit: true,
    expectedParentPid: 100,
    expectedHostPid: 200,
    hostChildExit: { pid: 200, ppid: 100, exitCode: null, signal: 'SIGKILL', shutdownComplete: false },
  })
  assert.equal(sigkill.ok, false)

  // Negative 5: wrong-process misidentification (different PID)
  const wrongPid = evaluateQuitOutcome({
    parentExitCode: 0,
    parentSignal: null,
    liveDescendants: 0,
    requireHostChildExit: true,
    expectedParentPid: 100,
    expectedHostPid: 200,
    hostChildExit: { pid: 999, ppid: 100, exitCode: 0, signal: null, shutdownComplete: true },
  })
  assert.equal(wrongPid.ok, false)
})

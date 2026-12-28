import { test } from 'node:test'
import assert from 'node:assert/strict'
import { EventEmitter } from 'node:events'
import { isolated } from './d05-isolation.mjs'
import { fixture } from './d05-model.mjs'
import { createKeyDiagnostics, diffPixels, hasDisplayDelta, parseKeyDiagLine } from './d05-diag.mjs'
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
  if (prompt === m.second || prompt === m.third) messages.unshift({ role: 'assistant', content: m.final })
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
  // Turn 3 after ordered Esc Esc + disconnect succeeds and completes
  const resumed = turn(m, m.third)
  assert.equal(resumed.status, 200)
  assert.ok(resumed.body.includes(m.resumed) && resumed.body.includes('message_stop') && resumed.writableEnded)
  assert.equal(m.turn3Finished, true)
  assert.equal(m.failed, false)
  // Turn 4 is rejected with 400
  assert.equal(turn(m, m.first).status, 400)
  assert.ok(m.failed)

  // Turn 3 before Turn 2 disconnect must be rejected with 400
  const mEarly3 = fixture('early3')
  turn(mEarly3, mEarly3.first); mEarly3.release()
  turn(mEarly3, mEarly3.second)
  const bad3 = turn(mEarly3, mEarly3.third)
  assert.equal(bad3.status, 400)
  assert.equal(mEarly3.failed, true)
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

  // Attempt 3 beyond bounded maxAbortAttempts (default 2) must fail.
  const overLimit = fixture('over')
  turn(overLimit, overLimit.first); overLimit.release()
  const heldOver = turn(overLimit, overLimit.second)
  overLimit.recordEscape(1, { attempt: 1 })
  overLimit.recordEscape(2, { attempt: 1 })
  overLimit.recordEscape(1, { attempt: 2 })
  overLimit.recordEscape(2, { attempt: 2 })
  overLimit.recordEscape(1, { attempt: 3 })
  overLimit.recordEscape(2, { attempt: 3 })
  heldOver.emit('close')
  assert.equal(overLimit.disconnected, false)
  assert.equal(overLimit.failed, true)

  // Valid bounded retry (attempt=1 completed 1,2 without close -> attempt=2 completed 1,2 -> unfinished close) passes.
  const boundedRetry = fixture('bounded')
  turn(boundedRetry, boundedRetry.first); boundedRetry.release()
  const heldBounded = turn(boundedRetry, boundedRetry.second)
  boundedRetry.recordEscape(1, { attempt: 1 })
  boundedRetry.recordEscape(2, { attempt: 1 })
  boundedRetry.recordEscape(1, { attempt: 2 })
  boundedRetry.recordEscape(2, { attempt: 2 })
  heldBounded.emit('close')
  assert.equal(boundedRetry.disconnected, true)
  assert.equal(boundedRetry.failed, false)
  assert.equal(boundedRetry.abortAttempt, 2)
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

test('D05 R2 child_exit parser and quit evaluator strictly reject missing ppid/signal, wrong types, different parent, and duplicate/conflicting notifications', () => {
  // Exact R2 positive fixture: pid=102, ppid=101, exitCode=0, signal=null, shutdownComplete=true
  const validLine = 'emoon: child_exit {"pid":102,"ppid":101,"exitCode":0,"signal":null,"shutdownComplete":true}'
  const parsed = parseChildExitLine(validLine)
  assert.deepEqual(parsed, { pid: 102, ppid: 101, exitCode: 0, signal: null, shutdownComplete: true })

  const baseQuit = (overrides = {}) => evaluateQuitOutcome({
    parentExitCode: 0,
    parentSignal: null,
    liveDescendants: 0,
    requireHostChildExit: true,
    expectedParentPid: 101,
    expectedHostPid: 102,
    hostChildExit: parsed,
    ...overrides,
  })
  assert.equal(baseQuit().ok, true)

  // Missing ppid -> rejected by both parser and evaluator
  assert.equal(parseChildExitLine('emoon: child_exit {"pid":102,"exitCode":0,"signal":null,"shutdownComplete":true}'), null)
  const noPpid = baseQuit({ hostChildExit: { pid: 102, exitCode: 0, signal: null, shutdownComplete: true } })
  assert.equal(noPpid.ok, false)
  assert.ok(noPpid.failures.some(f => f.includes('ppid')))

  // Missing signal -> rejected by both parser and evaluator
  assert.equal(parseChildExitLine('emoon: child_exit {"pid":102,"ppid":101,"exitCode":0,"shutdownComplete":true}'), null)
  const noSig = baseQuit({ hostChildExit: { pid: 102, ppid: 101, exitCode: 0, shutdownComplete: true } })
  assert.equal(noSig.ok, false)
  assert.ok(noSig.failures.some(f => f.includes('signal')))

  // Wrong types (string ppid, numeric signal, string shutdownComplete, both null)
  assert.equal(parseChildExitLine('emoon: child_exit {"pid":102,"ppid":"101","exitCode":0,"signal":null,"shutdownComplete":true}'), null)
  assert.equal(parseChildExitLine('emoon: child_exit {"pid":102,"ppid":101,"exitCode":0,"signal":0,"shutdownComplete":true}'), null)
  assert.equal(parseChildExitLine('emoon: child_exit {"pid":102,"ppid":101,"exitCode":0,"signal":null,"shutdownComplete":"true"}'), null)
  assert.equal(parseChildExitLine('emoon: child_exit {"pid":102,"ppid":101,"exitCode":null,"signal":null,"shutdownComplete":true}'), null)

  // Different parent PID
  const diffParent = baseQuit({ hostChildExit: { pid: 102, ppid: 999, exitCode: 0, signal: null, shutdownComplete: true } })
  assert.equal(diffParent.ok, false)
  assert.ok(diffParent.failures.some(f => f.includes('PPID mismatch')))

  // Duplicate / conflicting notifications in hostChildExits array
  const dupNotif = baseQuit({
    hostChildExit: null,
    hostChildExits: [
      { pid: 102, ppid: 101, exitCode: 1, signal: null, shutdownComplete: true },
      { pid: 102, ppid: 101, exitCode: 0, signal: null, shutdownComplete: true },
    ],
  })
  assert.equal(dupNotif.ok, false)
  assert.ok(dupNotif.failures.some(f => f.includes('duplicate or conflicting')))

  // Non-zero live descendants
  const liveDesc = baseQuit({ liveDescendants: 1 })
  assert.equal(liveDesc.ok, false)
  assert.ok(liveDesc.failures.some(f => f.includes('liveDescendants')))
})

test('D05 R2 child_exit observer emits exactly 1 valid record per child for CJS and ESM spawn/fork across initial + restart', async () => {
  const { spawnSync } = await import('node:child_process')
  const { mkdtempSync, rmSync, writeFileSync } = await import('node:fs')
  const { tmpdir } = await import('node:os')
  const { join } = await import('node:path')
  const { readFileSync } = await import('node:fs')

  // Extract the exact EMOON_TEST_CHILD_EXIT observer snippet from cmd/emoon/main_loader_dir.mbt
  const mbt = readFileSync('cmd/emoon/main_loader_dir.mbt', 'utf8')
  const startIdx = mbt.indexOf("#|  if (process.env.EMOON_TEST_CHILD_EXIT === '1') {")
  assert.ok(startIdx >= 0, 'observer block must exist in main_loader_dir.mbt')
  const lines = mbt.slice(startIdx).split('\n')
  const snippetLines = []
  for (const l of lines) {
    if (l.includes('registerHooks({')) break
    const m = l.match(/^\s*#\|(.*)$/)
    if (m) snippetLines.push(m[1])
  }
  const observerCode = snippetLines.join('\n')

  const dir = mkdtempSync(join(tmpdir(), 'emoon-obs-'))
  try {
    const worker = join(dir, 'worker.cjs')
    writeFileSync(worker, 'if (process.send) process.send({ type: "shutdown-complete" }); process.exit(0);\n')

    const cjsDriver = join(dir, 'driver.cjs')
    writeFileSync(cjsDriver, `
      ${observerCode}
      const cp = require('child_process');
      async function runOnce(mode) {
        await new Promise((resolve, reject) => {
          const c = mode === 'fork' ? cp.fork(${JSON.stringify(worker)}) : cp.spawn(process.execPath, [${JSON.stringify(worker)}]);
          c.once('error', reject);
          c.once('exit', () => resolve());
        });
      }
      (async () => {
        await runOnce('fork');    // initial fork
        await runOnce('fork');    // restart fork
        await runOnce('spawn');   // spawn
      })();
    `)

    const resCjs = spawnSync(process.execPath, [cjsDriver], {
      env: { ...process.env, EMOON_TEST_CHILD_EXIT: '1' },
      encoding: 'utf8',
      timeout: 10000,
    })
    assert.equal(resCjs.status, 0, resCjs.stderr)
    const cjsRecords = resCjs.stdout.split('\n').map(parseChildExitLine).filter(Boolean)
    assert.equal(cjsRecords.length, 3, `expected exactly 3 records (2 fork + 1 spawn), got ${cjsRecords.length}: ${resCjs.stdout}`)
    assert.equal(cjsRecords[0].shutdownComplete, true)
    assert.equal(cjsRecords[1].shutdownComplete, true)
    assert.equal(cjsRecords[2].shutdownComplete, false)
    assert.equal(new Set(cjsRecords.map(r => r.pid)).size, 3)

    // ESM driver importing node:child_process after CJS observer installs syncBuiltinESMExports
    const esmPreload = join(dir, 'preload.cjs')
    writeFileSync(esmPreload, observerCode)
    const esmDriver = join(dir, 'driver.mjs')
    writeFileSync(esmDriver, `
      import { fork, spawn } from 'node:child_process';
      await new Promise((resolve, reject) => {
        const c = fork(${JSON.stringify(worker)});
        c.once('error', reject);
        c.once('exit', () => resolve());
      });
      await new Promise((resolve, reject) => {
        const c = spawn(process.execPath, [${JSON.stringify(worker)}]);
        c.once('error', reject);
        c.once('exit', () => resolve());
      });
    `)
    const resEsm = spawnSync(process.execPath, ['-r', esmPreload, esmDriver], {
      env: { ...process.env, EMOON_TEST_CHILD_EXIT: '1' },
      encoding: 'utf8',
      timeout: 10000,
    })
    assert.equal(resEsm.status, 0, resEsm.stderr)
    const esmRecords = resEsm.stdout.split('\n').map(parseChildExitLine).filter(Boolean)
    assert.equal(esmRecords.length, 2, `expected exactly 2 ESM records (1 fork + 1 spawn), got ${esmRecords.length}: ${resEsm.stdout}`)
    assert.equal(esmRecords[0].shutdownComplete, true)
    assert.equal(esmRecords[0].signal, null)
    assert.equal(esmRecords[0].exitCode, 0)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('D05 R3 verifies Config A (libnode) Host child identity, rejects external node, and rejects reused restart host PID/notifications', () => {
  const parentSha = 'a'.repeat(64)
  const externalNodeSha = 'f'.repeat(64)

  // Config A valid: re-entered emoon binary matches parentSha
  const startupA = verifyHostChildSnapshot({
    phase: 'startup',
    hostRuntimeMode: 'libnode',
    expectedParentPid: 200,
    expectedParentSha256: parentSha,
    candidates: [
      {
        pid: 201,
        ppid: 200,
        exe: '/tmp/dist/dsh',
        exeSha256: parentSha,
        parentExe: '/tmp/dist/dsh',
        parentSha256: parentSha,
        cmdline: ['/tmp/dist/dsh', '/cache/resources/dsh-desktop-host/lib/index.js'],
      },
    ],
  })
  assert.equal(startupA.hostRuntimeMode, 'libnode')
  assert.equal(startupA.hostPid, 201)

  const convA = { ...startupA, phase: 'conversation' }
  const restartA = verifyHostChildSnapshot({
    phase: 'restart',
    hostRuntimeMode: 'libnode',
    expectedParentPid: 300,
    expectedParentSha256: parentSha,
    candidates: [
      {
        pid: 301,
        ppid: 300,
        exe: '/tmp/dist/dsh',
        exeSha256: parentSha,
        parentExe: '/tmp/dist/dsh',
        parentSha256: parentSha,
        cmdline: ['/tmp/dist/dsh', '/cache/resources/dsh-desktop-host/lib/index.js'],
      },
    ],
  })
  assert.equal(verifyHostChildLifecycle({ startupProof: startupA, conversationProof: convA, restartProof: restartA }), true)

  // Config A negative: child fell back to external /usr/bin/node -> MUST reject
  assert.throws(() => verifyHostChildSnapshot({
    phase: 'startup',
    hostRuntimeMode: 'libnode',
    expectedParentPid: 200,
    expectedParentSha256: parentSha,
    candidates: [
      {
        pid: 202,
        ppid: 200,
        exe: '/usr/bin/node',
        exeSha256: externalNodeSha,
        parentExe: '/tmp/dist/dsh',
        parentSha256: parentSha,
        cmdline: ['/usr/bin/node', '/cache/resources/dsh-desktop-host/lib/index.js'],
      },
    ],
  }), /Config A libnode Host child SHA-256 mismatch/)

  // Config A negative: missing expectedParentSha256 -> MUST reject (cannot weaken)
  assert.throws(() => verifyHostChildSnapshot({
    phase: 'startup',
    hostRuntimeMode: 'libnode',
    expectedParentPid: 200,
    expectedParentSha256: '',
    candidates: [],
  }), /Missing expectedParentSha256/)

  // Lifecycle negative: restart reuses previous hostPid -> MUST reject
  assert.throws(() => verifyHostChildLifecycle({
    startupProof: startupA,
    conversationProof: convA,
    restartProof: { ...restartA, hostPid: startupA.hostPid },
  }), /Restart reused previous host PID/)

  // Lifecycle negative: same path but binary SHA changed on restart -> MUST reject
  assert.throws(() => verifyHostChildLifecycle({
    startupProof: startupA,
    conversationProof: convA,
    restartProof: { ...restartA, hostExeSha256: 'e'.repeat(64) },
  }), /Host binary SHA-256 changed after restart/)

  // Quit negative: reusing initial quit host PID/notification on restart -> MUST reject
  const reusedQuit = evaluateQuitOutcome({
    parentExitCode: 0,
    parentSignal: null,
    liveDescendants: 0,
    requireHostChildExit: true,
    expectedParentPid: 300,
    expectedHostPid: 201,
    hostChildExits: [{ pid: 201, ppid: 300, exitCode: 0, signal: null, shutdownComplete: true }],
    previouslyQuitHostPids: new Set([201]),
  })
  assert.equal(reusedQuit.ok, false)
  assert.ok(reusedQuit.failures.some(f => f.includes('reused previous quit host PID')))
})

test('D05 key diagnostics preserve actual Escape status without payload or arbitrary fields', () => {
  const message = { key: { key: 'Escape', targetTag: 'DIV', targetEditable: true,
    keydownAllowed: false, keyupAllowed: true, secret: 'draft-data' },
    ws: { sendCount: 7, lastReadyState: 1, payload: 'private' } }
  for (const wire of [JSON.stringify(message), JSON.stringify(JSON.stringify(message))]) {
    const record = parseKeyDiagLine('emoon: key-diag id=2 key=Escape diag=' + wire)
    assert.equal(record.windowId, '2')
    assert.equal(record.rendererKey, 'Escape')
    assert.equal(record.targetEditable, true)
    assert.equal(record.keydownAllowed, false)
    assert.equal(record.ws.sendCount, 7)
    assert.equal(record.ws.lastReadyState, 1)
    assert.equal(record.ws.messageCount, null)
    assert.equal(record.actionHandled, null)
    assert.doesNotMatch(JSON.stringify(record), /draft-data|private/)
  }
  assert.equal(parseKeyDiagLine('emoon: key-diag id=2 key=Escape diag=invalid'), null)
  assert.equal(parseKeyDiagLine('emoon: key-diag id=2 key=printable diag={}'), null)
})
test('D05 key diagnostic ring survives large layouts, records invalid lines and preserves bounded sequence', () => {
  const collector = createKeyDiagnostics(3)
  assert.equal(collector.observe('emoon: layout ' + 'x'.repeat(65536), 0), false)
  const line = 'emoon: key-diag id=1 key=Escape diag={"key":{"key":"Escape"}}'
  for (let i = 1; i <= 5; i++) {
    assert.equal(collector.observe(line, i), true)
    collector.observe('emoon: layout ' + 'x'.repeat(65536), i)
  }
  collector.observe('emoon: key-diag corrupt', 6)
  const sample = collector.snapshot()
  assert.equal(sample.count, 5)
  assert.equal(sample.invalid, 1)
  assert.deepEqual(sample.records.map(r => r.elapsedMs), [3,4,5])
  assert.ok(sample.records.every(r => r.rendererKey === 'Escape'))
})

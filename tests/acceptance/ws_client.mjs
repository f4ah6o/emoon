#!/usr/bin/env node
/**
 * Synthetic bare-V8 WebSocket client acceptance checks.
 *
 * The request function is a controlled in-memory command channel. No socket,
 * server, network, or Node.js global is exposed to the evaluated client source.
 */

import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import vm from 'node:vm'

const mbtPath = resolve(import.meta.dirname, '../../cmd/emoon/ws_client.mbt')
const mbtSrc = readFileSync(mbtPath, 'utf8')
const clientJs = mbtSrc
  .split('\n')
  .filter((line) => line.trimStart().startsWith('#|'))
  .map((line) => line.replace(/^\s*#\|/, ''))
  .join('\n')

assert.ok(clientJs.includes('function installSocketClient(g, request)'))
assert.ok(!/^import\s/m.test(clientJs))
assert.ok(!/\brequire\s*\(/.test(clientJs))
assert.ok(!/\bprocess\s*\./.test(clientJs))
assert.ok(!/\bBuffer\b/.test(clientJs))
assert.ok(!/\bsetTimeout\b/.test(clientJs))

const unhandledRejections = []
process.on('unhandledRejection', (reason) => {
  unhandledRejections.push(String(reason && reason.message ? reason.message : reason))
})

const eventSupportJs = `
var Event = class Event {
  constructor(type, init) {
    if (arguments.length === 0) throw new TypeError('Event requires a type');
    init = init || {};
    this.type = String(type);
    this.bubbles = Boolean(init.bubbles);
    this.cancelable = Boolean(init.cancelable);
    this.defaultPrevented = false;
    this.target = null;
    this.currentTarget = null;
  }
  preventDefault() { if (this.cancelable) this.defaultPrevented = true; }
  stopPropagation() {}
  stopImmediatePropagation() {}
};
var EventTarget = class EventTarget {
  constructor() {
    Object.defineProperty(this, '__listeners', { value: new Map() });
  }
  addEventListener(type, listener) {
    if (typeof listener !== 'function') return;
    const key = String(type);
    let list = this.__listeners.get(key);
    if (!list) {
      list = [];
      this.__listeners.set(key, list);
    }
    if (!list.includes(listener)) list.push(listener);
  }
  removeEventListener(type, listener) {
    const list = this.__listeners.get(String(type));
    if (!list) return;
    const index = list.indexOf(listener);
    if (index >= 0) list.splice(index, 1);
  }
  dispatchEvent(event) {
    if (!event || typeof event.type !== 'string') throw new TypeError('Invalid event');
    try { if (event.target === null || event.target === undefined) event.target = this; } catch (_) {}
    try { event.currentTarget = this; } catch (_) {}
    const listeners = (this.__listeners.get(event.type) || []).slice();
    for (const listener of listeners) listener.call(this, event);
    try { event.currentTarget = null; } catch (_) {}
    return true;
  }
};
`

async function flush() {
  for (let index = 0; index < 6; index++) {
    await new Promise((resolveTurn) => setTimeout(resolveTurn, 0))
  }
}

function createHarness() {
  const commands = []
  const entries = []
  const sandbox = vm.createContext({})

  function request(command) {
    const copy = JSON.parse(JSON.stringify(command))
    commands.push(copy)
    let resolvePromise
    let rejectPromise
    const promise = new Promise((resolvePromiseInner, rejectPromiseInner) => {
      resolvePromise = resolvePromiseInner
      rejectPromise = rejectPromiseInner
    })
    const entry = {
      command: copy,
      settled: false,
      resolve(value) {
        if (entry.settled) throw new Error('request already settled')
        entry.settled = true
        resolvePromise(value)
      },
      reject(error) {
        if (entry.settled) throw new Error('request already settled')
        entry.settled = true
        rejectPromise(error)
      },
    }
    entries.push(entry)
    return promise
  }

  sandbox.__socketRequest = request
  vm.runInContext(eventSupportJs, sandbox, { filename: 'ws-client-event-support.js' })
  vm.runInContext(clientJs, sandbox, { filename: 'emoon-ws-client.js' })
  const run = (source) => vm.runInContext(source, sandbox, { filename: 'ws-client-check.js' })
  const installed = run('installSocketClient(globalThis, __socketRequest)')
  return { sandbox, commands, entries, run, installed }
}

function installSocket(h, name, url, protocols) {
  h.run(`
var ${name}Events = [];
var ${name} = new WebSocket(${JSON.stringify(url)}, ${JSON.stringify(protocols)});
if (${name}.onopen !== null) throw Error('unexpected initial onopen');
${name}.onopen = function (event) {
  ${name}Events.push(['open', ${name}.readyState, ${name}.protocol, event.target === ${name}, event instanceof Event]);
};
${name}.onmessage = function (event) {
  ${name}Events.push(['message', event.data, event.target === ${name}, event instanceof Event]);
};
${name}.addEventListener('message', function (event) {
  ${name}Events.push(['listener-message', event.data]);
});
${name}.onerror = function (event) {
  ${name}Events.push(['error', ${name}.readyState, event.target === ${name}, event instanceof Event]);
};
${name}.onclose = function (event) {
  ${name}Events.push(['close', ${name}.readyState, event.code, event.reason, event.wasClean, event.target === ${name}, event instanceof Event]);
};
`)
}

function socketEvents(h, name) {
  return JSON.parse(h.run(`JSON.stringify(${name}Events)`))
}

function pendingPoll(h) {
  return h.entries.find((entry) => !entry.settled && entry.command.op === 'poll')
}

async function driveOpen(h, protocol) {
  h.entries[0].resolve({ events: [] })
  await flush()
  const poll = pendingPoll(h)
  assert.ok(poll, 'expected an outstanding poll after open acknowledgement')
  poll.resolve({ events: [{ type: 'open', protocol }] })
  await flush()
}

function pendingPollCount(h) {
  return h.entries.filter((entry) => !entry.settled && entry.command.op === 'poll').length
}

async function main() {
  const basic = createHarness()
  assert.equal(basic.installed, true)
  assert.equal(basic.run('installSocketClient(globalThis, __socketRequest)'), true)
  assert.equal(basic.run('typeof process'), 'undefined')
  assert.equal(basic.run('typeof require'), 'undefined')
  assert.equal(basic.run('typeof Buffer'), 'undefined')
  assert.equal(basic.run('typeof WebSocket'), 'function')
  assert.equal(basic.run('WebSocket.CONNECTING'), 0)
  assert.equal(basic.run('WebSocket.OPEN'), 1)
  assert.equal(basic.run('WebSocket.CLOSING'), 2)
  assert.equal(basic.run('WebSocket.CLOSED'), 3)

  const constructorValidation = JSON.parse(basic.run(`JSON.stringify((() => {
    const out = {};
    try { new WebSocket(); } catch (error) { out.missingUrl = error instanceof TypeError; }
    try { new WebSocket('http://example.test/'); } catch (error) { out.httpScheme = error.name; }
    try { new WebSocket('ws://'); } catch (error) { out.emptyHost = error.name; }
    try { new WebSocket('ws://example.test/', ['dup', 'dup']); } catch (error) { out.duplicate = error.name; }
    try { new WebSocket('ws://example.test/', ['bad token']); } catch (error) { out.badToken = error.name; }
    return out;
  })())`))
  assert.deepEqual(constructorValidation, {
    missingUrl: true,
    httpScheme: 'SyntaxError',
    emptyHost: 'SyntaxError',
    duplicate: 'SyntaxError',
    badToken: 'SyntaxError',
  })
  assert.deepEqual(basic.commands, [])

  installSocket(basic, 'ws', 'ws://example.test/socket', ['chat', 'super'])
  assert.equal(basic.run('ws instanceof EventTarget'), true)
  assert.equal(basic.run('ws.url'), 'ws://example.test/socket')
  assert.equal(basic.run('ws.readyState'), 0)
  assert.equal(basic.run('ws.protocol'), '')
  assert.equal(basic.run('ws.extensions'), '')
  assert.equal(basic.run('ws.binaryType'), 'blob')
  assert.equal(basic.run('typeof ws.onopen'), 'function')
  assert.deepEqual(basic.commands, [
    { op: 'open', id: 1, url: 'ws://example.test/socket', protocols: ['chat', 'super'] },
  ])

  basic.entries[0].resolve({ events: [] })
  await flush()
  assert.deepEqual(basic.commands[1], { op: 'poll', id: 1 })
  assert.equal(basic.commands.length, 2)
  assert.equal(pendingPollCount(basic), 1)

  basic.entries[1].resolve({ events: [] })
  await flush()
  assert.deepEqual(basic.commands[2], { op: 'poll', id: 1 })
  assert.equal(basic.commands.length, 3)
  assert.equal(pendingPollCount(basic), 1)

  basic.entries[2].resolve({
    events: [
      { type: 'open', protocol: 'chat' },
      { type: 'message', data: 'hello' },
    ],
  })
  await flush()
  assert.deepEqual(socketEvents(basic, 'ws'), [
    ['open', 1, 'chat', true, true],
    ['message', 'hello', true, true],
    ['listener-message', 'hello'],
  ])
  assert.equal(basic.run('ws.readyState'), 1)
  assert.equal(basic.run('ws.protocol'), 'chat')
  assert.equal(pendingPollCount(basic), 1)

  basic.run(`ws.send('first'); ws.send('second')`)
  assert.equal(basic.commands.length, 5)
  assert.deepEqual(basic.commands[4], { op: 'send', id: 1, data: 'first' })
  assert.equal(basic.run('ws.bufferedAmount'), 11)

  basic.entries[4].resolve({ events: [] })
  await flush()
  assert.equal(basic.commands.length, 6)
  assert.deepEqual(basic.commands[5], { op: 'send', id: 1, data: 'second' })
  assert.equal(basic.run('ws.bufferedAmount'), 6)

  basic.run(`ws.close(1000, 'done')`)
  assert.equal(basic.run('ws.readyState'), 2)
  assert.equal(basic.commands.length, 6)

  basic.entries[5].resolve({ events: [] })
  await flush()
  assert.equal(basic.run('ws.bufferedAmount'), 0)
  assert.equal(basic.commands.length, 7)
  assert.deepEqual(basic.commands[6], { op: 'close', id: 1, code: 1000, reason: 'done' })

  basic.entries[6].resolve({ events: [] })
  await flush()
  assert.equal(basic.commands.length, 7)
  assert.equal(pendingPollCount(basic), 1)

  basic.entries[3].resolve({
    events: [{ type: 'close', code: 1000, reason: 'done', wasClean: true }],
  })
  await flush()
  assert.equal(basic.run('ws.readyState'), 3)
  assert.deepEqual(socketEvents(basic, 'ws').slice(-1), [
    ['close', 3, 1000, 'done', true, true, true],
  ])
  assert.equal(basic.commands.length, 7)
  assert.equal(pendingPollCount(basic), 0)

  const race = createHarness()
  installSocket(race, 'raceSocket', 'ws://127.0.0.1:9000/race', ['one'])
  race.run(`raceSocket.close(3000, 'going away')`)
  assert.equal(race.run('raceSocket.readyState'), 2)
  assert.deepEqual(race.commands, [
    { op: 'open', id: 1, url: 'ws://127.0.0.1:9000/race', protocols: ['one'] },
  ])

  race.entries[0].resolve({ events: [] })
  await flush()
  assert.equal(race.commands.length, 2)
  assert.deepEqual(race.commands[1], { op: 'close', id: 1, code: 3000, reason: 'going away' })

  race.entries[1].resolve({ events: [] })
  await flush()
  assert.equal(race.commands.length, 3)
  assert.deepEqual(race.commands[2], { op: 'poll', id: 1 })

  race.entries[2].resolve({
    events: [
      { type: 'open', protocol: 'one' },
      { type: 'close', code: 3000, reason: 'going away', wasClean: true },
    ],
  })
  await flush()
  assert.deepEqual(socketEvents(race, 'raceSocket'), [
    ['close', 3, 3000, 'going away', true, true, true],
  ])
  assert.equal(race.commands.length, 3)
  assert.equal(pendingPollCount(race), 0)

  const denied = createHarness()
  installSocket(denied, 'deniedSocket', 'ws://denied.example/socket', [])
  denied.entries[0].reject(new Error('open denied'))
  await flush()
  assert.deepEqual(socketEvents(denied, 'deniedSocket'), [
    ['error', 2, true, true],
    ['close', 3, 1006, '', false, true, true],
  ])
  assert.equal(denied.run('deniedSocket.readyState'), 3)
  assert.equal(denied.commands.length, 1)

  const remoteError = createHarness()
  installSocket(remoteError, 'remoteSocket', 'ws://remote.example/socket', [])
  await driveOpen(remoteError, '')
  const remotePoll = pendingPoll(remoteError)
  remotePoll.resolve({
    events: [
      { type: 'error' },
      { type: 'close', code: 1006, reason: '', wasClean: false },
    ],
  })
  await flush()
  assert.deepEqual(socketEvents(remoteError, 'remoteSocket'), [
    ['open', 1, '', true, true],
    ['error', 1, true, true],
    ['close', 3, 1006, '', false, true, true],
  ])
  assert.equal(pendingPollCount(remoteError), 0)

  const bounded = createHarness()
  installSocket(bounded, 'boundedSocket', 'ws://bounded.example/socket', ['chat'])
  const connectingError = bounded.run(`(() => {
    try { boundedSocket.send('early'); return ''; }
    catch (error) { return error.name; }
  })()`)
  assert.equal(connectingError, 'InvalidStateError')
  await driveOpen(bounded, 'chat')

  const validation = JSON.parse(bounded.run(`JSON.stringify((() => {
    const out = {};
    try { boundedSocket.send({}); } catch (error) { out.nonString = error.name; out.nonStringType = error instanceof TypeError; }
    try { boundedSocket.close(999); } catch (error) { out.invalidCode = error.name; }
    try { boundedSocket.close(1000, 'x'.repeat(124)); } catch (error) { out.longReason = error.name; }
    return out;
  })())`))
  assert.deepEqual(validation, {
    nonString: 'TypeError',
    nonStringType: true,
    invalidCode: 'InvalidAccessError',
    longReason: 'SyntaxError',
  })
  assert.equal(bounded.run('boundedSocket.readyState'), 1)

  const sendOverhead = JSON.stringify({ op: 'send', id: 1, data: '' }).length
  const exactPayloadBytes = 24000 - sendOverhead
  const pairCount = Math.floor(exactPayloadBytes / 2)
  const asciiCount = exactPayloadBytes % 2
  const exactDataLength = pairCount + asciiCount
  assert.ok(exactPayloadBytes > 0)
  assert.equal(
    Buffer.byteLength(JSON.stringify({
      op: 'send',
      id: 1,
      data: 'é'.repeat(pairCount) + 'x'.repeat(asciiCount),
    }), 'utf8'),
    24000,
  )
  const commandCountBeforeBoundary = bounded.commands.length
  const boundary = JSON.parse(bounded.run(`JSON.stringify((() => {
    const out = {};
    try {
      boundedSocket.send('é'.repeat(${pairCount}) + 'x'.repeat(${asciiCount}));
      out.accepted = true;
    } catch (error) {
      out.accepted = false;
      out.acceptError = error.name;
    }
    try { boundedSocket.send('x'.repeat(24000)); }
    catch (error) { out.tooLarge = error.name; }
    return out;
  })())`))
  assert.deepEqual(boundary, { accepted: true, tooLarge: 'QuotaExceededError' })
  assert.equal(bounded.commands.length, commandCountBeforeBoundary + 1)
  const boundaryCommand = bounded.commands[commandCountBeforeBoundary]
  assert.equal(boundaryCommand.op, 'send')
  assert.equal(boundaryCommand.data.length, exactDataLength)
  assert.equal(Buffer.byteLength(JSON.stringify(boundaryCommand), 'utf8'), 24000)

  const fillResult = JSON.parse(bounded.run(`JSON.stringify((() => {
    for (let index = 0; index < 63; index++) boundedSocket.send('m' + index);
    try { boundedSocket.send('overflow'); return { error: '' }; }
    catch (error) { return { error: error.name }; }
  })())`))
  assert.deepEqual(fillResult, { error: 'QuotaExceededError' })
  assert.equal(bounded.commands.filter((command) => command.op === 'send').length, 1)

  const sendEntryIndex = bounded.commands.findIndex((command) => command.op === 'send')
  assert.notEqual(sendEntryIndex, -1)
  const commandsBeforeSendDenial = bounded.commands.length
  bounded.entries[sendEntryIndex].reject(new Error('send denied'))
  await flush()
  assert.deepEqual(socketEvents(bounded, 'boundedSocket').slice(-2), [
    ['error', 2, true, true],
    ['close', 3, 1006, '', false, true, true],
  ])
  assert.equal(bounded.run('boundedSocket.readyState'), 3)
  assert.equal(bounded.commands.length, commandsBeforeSendDenial)

  await flush()
  assert.deepEqual(unhandledRejections, [])

  console.log('Synthetic bare V8 WebSocket client PASS:', JSON.stringify({
    install: true,
    openPollEvents: true,
    onePollAtATime: true,
    orderedSends: true,
    openingRace: true,
    cleanClose: true,
    hostErrorClose: true,
    deniedPromises: true,
    validation: true,
    commandLimit: true,
    boundedSendQueue: true,
  }))
}

main().catch((error) => {
  console.error(error)
  process.exitCode = 1
})

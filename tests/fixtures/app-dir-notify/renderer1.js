'use strict'

if (window !== globalThis || typeof process !== 'undefined' ||
    typeof require !== 'undefined' || typeof __emoonWindowCall !== 'undefined' ||
    typeof ipcRenderer !== 'undefined' || typeof Buffer !== 'undefined' ||
    typeof __emoonDeliverIpc !== 'undefined' || typeof __emoonTakeIpcOutbox !== 'undefined') {
  throw Error('Unexpected renderer globals')
}
if (!window.fixtureNotify || window.fixtureNotify.windowName !== 'primary') {
  throw Error('Missing primary preload bridge')
}

const PASS = '#1f6feb'
const FAIL = '#cf222e'
const doneWaiters = new Map()
let doneListenerId = null

function status(id) { return document.getElementById(id) }
function pass(id) { status(id).style.background = PASS }
function fail(id) { status(id).style.background = FAIL }
function armDone() {
  if (doneListenerId !== null) return
  doneListenerId = window.fixtureNotify.on('notify:done', (event) => {
    const phase = event.args[0]
    const waiter = doneWaiters.get(phase)
    if (waiter) {
      doneWaiters.delete(phase)
      waiter(event)
    }
  })
}
function waitDone(phase) {
  armDone()
  return new Promise((resolve) => { doneWaiters.set(phase, resolve) })
}
function validEvent(event) {
  return event && event.eventFrozen === true && event.portsFrozen === true &&
    event.senderId === 1 && Array.isArray(event.args)
}

async function runBasic() {
  const basic = []
  const onceEvents = []
  armDone()
  window.fixtureNotify.on('notify:basic', (event) => { basic.push(event) })
  window.fixtureNotify.once('notify:basic', (event) => { onceEvents.push(event) })
  const basicDone = waitDone('basic')
  await window.fixtureNotify.ready('basic')
  await basicDone
  if (basic.length !== 3 || onceEvents.length !== 1) throw Error('basic counts')
  if (!basic.every(validEvent) || !validEvent(onceEvents[0])) throw Error('basic event')
  if (basic[0].args.length !== 3 || basic[0].args[0].seq !== 1 ||
      basic[0].args[0].text !== 'alpha' ||
      basic[0].args[0].nested.value !== 'before' ||
      JSON.stringify(basic[0].args[1]) !== '[1,2,3]' ||
      basic[0].args[2] !== 'tail') throw Error('basic copy 1')
  if (basic[1].args.length !== 2 || basic[1].args[0].nested.value !== 'after' ||
      basic[1].args[1].second !== true) throw Error('basic copy 2')
  if (basic[2].args.length !== 1 || basic[2].args[0] !== 'third') throw Error('basic copy 3')
  if (onceEvents[0].args[0].seq !== 1) throw Error('basic once')

  const late = []
  window.fixtureNotify.on('notify:late', (event) => { late.push(event.args[0]) })
  const lateDone = waitDone('late')
  await window.fixtureNotify.ready('late')
  await lateDone
  if (late.length !== 1 || late[0].marker !== 'new') throw Error('late replay')
  pass('s-basic')
}

async function runContracts() {
  const result = {
    dupe: [], remove: [], once: 0, raX: [], raY: [],
    offRemoved: [], offKept: [], onceOff: 0, allX: [], allY: [],
  }
  window.fixtureNotify.on('notify:contract-dupe', (event) => { result.dupe.push('d1:' + event.args[0]) })
  window.fixtureNotify.on('notify:contract-dupe', (event) => { result.dupe.push('d2:' + event.args[0]) })
  let removeB
  window.fixtureNotify.on('notify:contract-remove', (event) => {
    result.remove.push('A:' + event.args[0])
    if (event.args[0] === 'first') window.fixtureNotify.removeListener(removeB)
  })
  removeB = window.fixtureNotify.on('notify:contract-remove', (event) => {
    result.remove.push('B:' + event.args[0])
  })
  window.fixtureNotify.once('notify:contract-once', () => { result.once++ })
  window.fixtureNotify.on('notify:contract-removeall-x', (event) => {
    result.raX.push('x1:' + event.args[0])
    if (event.args[0] === 'x1') window.fixtureNotify.removeAllListeners('notify:contract-removeall-x')
  })
  window.fixtureNotify.on('notify:contract-removeall-x', (event) => {
    result.raX.push('x2:' + event.args[0])
  })
  window.fixtureNotify.on('notify:contract-removeall-y', (event) => { result.raY.push('y:' + event.args[0]) })
  const offRemoved = window.fixtureNotify.on('notify:contract-off-removed', (event) => {
    result.offRemoved.push(event.args[0])
  })
  window.fixtureNotify.off(offRemoved)
  window.fixtureNotify.on('notify:contract-off-kept', (event) => { result.offKept.push(event.args[0]) })
  const onceOff = window.fixtureNotify.once('notify:contract-once-off', () => { result.onceOff++ })
  window.fixtureNotify.off(onceOff)
  window.fixtureNotify.on('notify:contract-removeall-all-x', (event) => {
    result.allX.push(event.args[0])
    if (event.args[0] === 'all-x1') {
      window.fixtureNotify.removeAll()
      doneListenerId = null
      armDone()
    }
  })
  window.fixtureNotify.on('notify:contract-removeall-all-y', (event) => { result.allY.push(event.args[0]) })

  const done = waitDone('contracts')
  await window.fixtureNotify.ready('contracts')
  await done
  if (JSON.stringify(result.dupe) !== JSON.stringify(['d1:d1', 'd2:d1'])) throw Error('contract dupe')
  if (JSON.stringify(result.remove) !== JSON.stringify(['A:first', 'B:first', 'A:second'])) throw Error('contract remove')
  if (result.once !== 1) throw Error('contract once')
  if (JSON.stringify(result.raX) !== JSON.stringify(['x1:x1', 'x2:x1'])) throw Error('contract removeAllListeners')
  if (JSON.stringify(result.raY) !== JSON.stringify(['y:y1'])) throw Error('contract removeAllListeners other')
  if (result.offRemoved.length !== 0 || result.offKept[0] !== 'keep1') throw Error('contract off')
  if (result.onceOff !== 0) throw Error('contract once off')
  if (JSON.stringify(result.allX) !== JSON.stringify(['all-x1']) || result.allY.length !== 0) throw Error('contract removeAll')
  pass('s-contracts')
}

async function runShared() {
  const events = []
  window.fixtureNotify.on('notify:shared', (event) => {
    if (!validEvent(event)) events.push({ invalid: true })
    else events.push(event.args[0])
  })
  const done = waitDone('shared')
  await window.fixtureNotify.ready('shared')
  await done
  if (events.length !== 1 || events[0].target !== 'primary' || events[0].seq !== 'P1') {
    throw Error('shared isolation')
  }
  pass('s-shared')
}

async function runOverflow() {
  const seqs = []
  window.fixtureNotify.on('notify:overflow', (event) => { seqs.push(event.args[0].seq) })
  const done = waitDone('overflow')
  await window.fixtureNotify.ready('overflow')
  await done
  if (seqs.length !== 64) throw Error('overflow count')
  for (let i = 0; i < 64; i++) if (seqs[i] !== i) throw Error('overflow order')
  pass('s-overflow')
}

async function runErrors() {
  const bad = []
  const summaries = []
  window.fixtureNotify.on('notify:bad', (event) => { bad.push(event.args[0]) })
  window.fixtureNotify.on('notify:errors', (event) => { summaries.push(event.args[0]) })
  const done = waitDone('errors')
  await window.fixtureNotify.ready('errors')
  await done
  if (bad.length !== 0 || summaries.length !== 1 || summaries[0].thrown !== 4) {
    throw Error('unsupported send handling')
  }
  pass('s-errors')
}

async function runInterleave() {
  let interleaveResolve
  let replyResolve
  let echoPromise = null
  const interleave = new Promise((resolve) => { interleaveResolve = resolve })
  const reply = new Promise((resolve) => { replyResolve = resolve })
  window.fixtureNotify.on('notify:interleave', (event) => {
    interleaveResolve(event.args[0])
    echoPromise = window.fixtureNotify.echo(event.args[0])
  })
  window.fixtureNotify.on('notify:echo-reply', (event) => { replyResolve(event.args[0]) })
  const done = waitDone('interleave')
  await window.fixtureNotify.ready('interleave')
  await done
  const value = await interleave
  if (value !== 'ping' || !echoPromise) throw Error('interleave event')
  const [replyValue, echoResult] = await Promise.all([reply, echoPromise])
  if (replyValue.reply !== 'ping' || echoResult !== 'echo:ping') throw Error('interleave reply')
  pass('s-interleave')
}

async function runChurn() {
  const result = await window.fixtureNotify.ready('churn')
  if (!result || result.cycles !== 3 || result.baseline !== 1) throw Error('churn result')
  pass('s-churn')
}

async function runInitial() {
  await runBasic()
  await runContracts()
  await runShared()
  await runOverflow()
  await runErrors()
  await runInterleave()
  await runChurn()
}

runInitial().catch(() => {
  for (const id of ['s-basic', 's-contracts', 's-shared', 's-overflow', 's-errors', 's-interleave', 's-churn']) {
    if (status(id).style.background !== PASS) fail(id)
  }
})

document.getElementById('replace').addEventListener('click', () => {
  window.fixtureNotify.on('notify:stale-marker', () => {})
  window.fixtureNotify.slow().catch(() => {})
  window.fixtureNotify.ready('replace').catch(() => {})
})

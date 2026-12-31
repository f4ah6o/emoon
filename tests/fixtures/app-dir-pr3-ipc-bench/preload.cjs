const { contextBridge, ipcRenderer } = require('electron')

function nowMs() {
  if (typeof performance !== 'undefined' && typeof performance.now === 'function') {
    return performance.now()
  }
  return Date.now()
}

function runSendOnBench(warmup, iters) {
  return new Promise((resolve, reject) => {
    const total = warmup + iters
    const payload = 'pr3-send-on-payload-0123456789abcdef'
    let expected = 0
    let t0 = 0
    let checksum = 0

    const onPong = (_event, seq, len) => {
      if (seq !== expected || len !== payload.length) {
        ipcRenderer.removeListener('pr3:pong', onPong)
        reject(new Error(`send/on mismatch: expected=${expected} got=${seq} len=${len}`))
        return
      }
      if (seq >= warmup) {
        checksum = (checksum + seq + len) % 1000000007
      }
      expected += 1
      if (expected === warmup) {
        t0 = nowMs()
      }
      if (expected >= total) {
        const elapsed = nowMs() - t0
        ipcRenderer.removeListener('pr3:pong', onPong)
        resolve({
          kind: 'send_on',
          warmup,
          iters,
          total_ms: elapsed,
          us_per_op: iters > 0 ? (elapsed * 1000) / iters : 0,
          ops_per_sec: elapsed > 0 ? (iters * 1000) / elapsed : 0,
          checksum,
        })
        return
      }
      ipcRenderer.send('pr3:ping', expected, payload)
    }

    ipcRenderer.on('pr3:pong', onPong)
    if (warmup === 0) t0 = nowMs()
    ipcRenderer.send('pr3:ping', 0, payload)
  })
}

async function runInvokeBench(warmup, iters) {
  const payload = 'pr3-invoke-payload-0123456789abcdef'
  let checksum = 0
  for (let i = 0; i < warmup; i++) {
    const r = await ipcRenderer.invoke('pr3:invoke', i, payload)
    if (!r || r.seq !== i || r.len !== payload.length) {
      throw new Error(`invoke warmup mismatch at ${i}`)
    }
  }
  const t0 = nowMs()
  for (let i = 0; i < iters; i++) {
    const r = await ipcRenderer.invoke('pr3:invoke', i, payload)
    if (!r || r.seq !== i || r.len !== payload.length) {
      throw new Error(`invoke mismatch at ${i}`)
    }
    checksum = (checksum + r.seq + r.len) % 1000000007
  }
  const elapsed = nowMs() - t0
  return {
    kind: 'invoke_handle',
    warmup,
    iters,
    total_ms: elapsed,
    us_per_op: iters > 0 ? (elapsed * 1000) / iters : 0,
    ops_per_sec: elapsed > 0 ? (iters * 1000) / elapsed : 0,
    checksum,
  }
}

function runSendSyncBench(warmup, iters) {
  const payload = 'pr3-sendsync-payload-0123456789abcdef'
  let checksum = 0
  for (let i = 0; i < warmup; i++) {
    const r = ipcRenderer.sendSync('pr3:sync', i, payload)
    if (!r || r.seq !== i || r.len !== payload.length) {
      throw new Error(`sendSync warmup mismatch at ${i}`)
    }
  }
  const t0 = nowMs()
  for (let i = 0; i < iters; i++) {
    const r = ipcRenderer.sendSync('pr3:sync', i, payload)
    if (!r || r.seq !== i || r.len !== payload.length) {
      throw new Error(`sendSync mismatch at ${i}`)
    }
    checksum = (checksum + r.seq + r.len) % 1000000007
  }
  const elapsed = nowMs() - t0
  return {
    kind: 'send_sync',
    warmup,
    iters,
    total_ms: elapsed,
    us_per_op: iters > 0 ? (elapsed * 1000) / iters : 0,
    ops_per_sec: elapsed > 0 ? (iters * 1000) / elapsed : 0,
    checksum,
  }
}

function diffSendOn() {
  return new Promise((resolve, reject) => {
    const count = 20
    const received = []
    let onceCount = 0
    ipcRenderer.once('pr3:send-diff-reply', () => {
      onceCount += 1
    })
    const listener = (_event, seq, obj, ack) => {
      received.push({ seq, obj, ack })
      if (received.length === count) {
        ipcRenderer.removeListener('pr3:send-diff-reply', listener)
        let ok = onceCount === 1
        for (let i = 0; i < count; i++) {
          const item = received[i]
          if (
            item.seq !== i ||
            item.ack !== `main-ack:${i}` ||
            !item.obj ||
            item.obj.label !== `日本語-${i}` ||
            item.obj.nested.flag !== (i % 2 === 0) ||
            item.obj.nested.nil !== null
          ) {
            ok = false
            break
          }
        }
        resolve({ ok, count: received.length, onceCount })
      }
    }
    ipcRenderer.on('pr3:send-diff-reply', listener)
    for (let i = 0; i < count; i++) {
      ipcRenderer.send('pr3:send-diff', i, {
        label: `日本語-${i}`,
        nested: { flag: i % 2 === 0, nil: null, arr: [i, i * 2] },
      })
    }
  })
}

async function diffInvokeHandle() {
  const results = []
  for (let i = 0; i < 10; i++) {
    const res = await ipcRenderer.invoke('pr3:invoke-diff', {
      id: i,
      nums: [1, 2, i],
      meta: { ok: true, nil: null },
    })
    if (res.sum !== 3 + i || res.unicode !== `日本語-🚀-${i}` || res.echo.meta.nil !== null) {
      return { ok: false, reason: 'payload-mismatch', i }
    }
    results.push(res.sum)
  }

  let rejectedHandled = false
  try {
    await ipcRenderer.invoke('pr3:invoke-diff', { fail: true, code: 'E_TEST' })
  } catch (_err) {
    rejectedHandled = true
  }

  let unregisteredRejected = false
  try {
    await ipcRenderer.invoke('pr3:no-such-channel', 1)
  } catch (_err) {
    unregisteredRejected = true
  }

  return {
    ok: rejectedHandled && unregisteredRejected && results.length === 10,
    count: results.length,
    rejectedHandled,
    unregisteredRejected,
  }
}

function diffSendSync() {
  const rUndef = ipcRenderer.sendSync('pr3:sync-diff', 'undef', 0)
  const rNull = ipcRenderer.sendSync('pr3:sync-diff', 'null', 0)
  const rBool = ipcRenderer.sendSync('pr3:sync-diff', 'bool', true)
  let seqOk = true
  for (let i = 0; i < 50; i++) {
    const r = ipcRenderer.sendSync('pr3:sync-diff', 'obj', { i, text: `sync-日本語-${i}` })
    if (!r || r.tag !== 'sync:obj' || !r.val || r.val.i !== i || r.val.text !== `sync-日本語-${i}`) {
      seqOk = false
      break
    }
  }
  return {
    ok: rUndef === undefined && rNull === null && rBool === false && seqOk,
    undefOk: rUndef === undefined,
    nullOk: rNull === null,
    boolOk: rBool === false,
    seqOk,
  }
}

contextBridge.exposeInMainWorld('pr3Bridge', {
  getConfig: () => ipcRenderer.invoke('pr3:config'),
  done: (report) => ipcRenderer.invoke('pr3:done', report),
  runSendOnBench,
  runInvokeBench,
  runSendSyncBench,
  diffSendOn,
  diffInvokeHandle,
  diffSendSync,
  bridgeEchoSync: (seq, obj) => ({
    seq,
    tag: obj && obj.tag ? obj.tag : '',
    sum: (obj ? obj.a : 0) + (obj ? obj.b : 0),
  }),
  bridgeEchoAsync: (seq, obj) => Promise.resolve({
    seq,
    tag: obj && obj.tag ? obj.tag : '',
    sum: (obj ? obj.a : 0) + (obj ? obj.b : 0),
  }),
  bridgeThrowSync: (msg) => {
    throw new TypeError(String(msg))
  },
  bridgeRejectAsync: (msg) => Promise.reject(new RangeError(String(msg))),
  bridgeInvokeCb: (cb, payload) => {
    cb({ via: 'preload', payload })
    return 'cb-scheduled'
  },
  staticInfo: { version: 3, label: 'pr3-bridge' },
})

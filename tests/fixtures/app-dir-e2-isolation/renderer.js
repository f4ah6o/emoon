const status = document.getElementById('status')
const runBtn = document.getElementById('run-btn')
const quitBtn = document.getElementById('quit-btn')

function setBar(color, label) {
  status.style.background = color
  status.textContent = label
}

runBtn.addEventListener('click', async () => {
  try {
    // 1. Negative controls: preload secrets & privileged APIs must NOT leak.
    if (typeof globalThis.__e2SecretGlobal !== 'undefined') throw Error('secret global leaked')
    if (typeof globalThis.__e2SecretSymbol !== 'undefined') throw Error('secret symbol leaked')
    if (typeof globalThis.__e2UnexposedFn !== 'undefined') throw Error('unexposed fn leaked')
    if (typeof globalThis.ipcRenderer !== 'undefined') throw Error('ipcRenderer leaked')
    if (typeof globalThis.contextBridge !== 'undefined') throw Error('contextBridge leaked')
    if (typeof globalThis.process !== 'undefined') throw Error('process leaked')
    if (typeof globalThis.require !== 'undefined') throw Error('require leaked')
    if (typeof globalThis.__emoonHemeBridge !== 'undefined') throw Error('__emoonHemeBridge leaked')
    if (typeof globalThis.__emoonBridgeCall !== 'undefined') throw Error('__emoonBridgeCall leaked')
    if (globalThis.__emoonHemeRendererBridge) {
      let spoofBlocked = 0
      try { globalThis.__emoonHemeRendererBridge.install('emoon_bt_1_k9x7q2', 'spoof', { t: 'prim', v: 1 }) } catch (e) { if (e instanceof TypeError) spoofBlocked++ }
      try { globalThis.__emoonHemeRendererBridge.settle('emoon_bt_1_k9x7q2', 1, true, { t: 'null' }) } catch (e) { if (e instanceof TypeError) spoofBlocked++ }
      try { globalThis.__emoonHemeRendererBridge.invokeCallback('emoon_bt_1_k9x7q2', 1, []) } catch (e) { if (e instanceof TypeError) spoofBlocked++ }
      if (spoofBlocked !== 3) throw Error('bridge token spoofing was not blocked')
    }

    // 2. Exposed API must be deeply frozen.
    if (!Object.isFrozen(window.e2Bridge)) throw Error('e2Bridge not frozen')
    if (!Object.isFrozen(window.e2Bridge.meta)) throw Error('e2Bridge.meta not frozen')
    if (window.e2Bridge.meta.mode !== 'explicit-only') throw Error('bad meta')

    // 3. Sync error reconstructed in Renderer realm.
    let syncErr = null
    try { window.e2Bridge.failSync() } catch (e) { syncErr = e }
    if (!(syncErr instanceof TypeError) || !String(syncErr.message).includes('preload-sync-error')) {
      throw Error('sync error not reconstructed in renderer realm')
    }

    // 4. Async invoke resolve & reject.
    const pong = await window.e2Bridge.ping('hello-e2')
    if (pong !== 'pong:hello-e2') throw Error('unexpected pong: ' + pong)
    let asyncErr = null
    try { await window.e2Bridge.failAsync() } catch (e) { asyncErr = e }
    if (!(asyncErr instanceof Error)) throw Error('async reject not Error in renderer realm')

    // 5. ipcRenderer.send + on + removeListener (only seq=1 received; seq=2 dropped).
    const received = []
    const onTick = (payload) => {
      received.push(payload.seq)
      window.e2Bridge.offTick(onTick)
    }
    window.e2Bridge.onTick(onTick)
    window.e2Bridge.onDone(() => {
      if (received.length === 1 && received[0] === 1) {
        setBar('#238636', 'E2_PASS')
      } else {
        setBar('#cf222e', 'E2_BAD_TICKS:' + JSON.stringify(received))
      }
    })
    window.e2Bridge.triggerTicks('go')
  } catch (err) {
    setBar('#cf222e', 'E2_ERR:' + String(err && err.message || err))
  }
})

quitBtn.addEventListener('click', () => {
  window.e2Bridge.quit()
})

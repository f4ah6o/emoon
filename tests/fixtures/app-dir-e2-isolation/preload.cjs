const { contextBridge, ipcRenderer } = require('electron')

// Negative-control preload-only secrets that MUST NEVER leak to Renderer.
globalThis.__e2SecretGlobal = 'DO_NOT_LEAK_GLOBAL'
globalThis.__e2SecretSymbol = Symbol('DO_NOT_LEAK_SYMBOL')
globalThis.__e2UnexposedFn = () => 'DO_NOT_LEAK_FN'

const listeners = new Map()

contextBridge.exposeInMainWorld('e2Bridge', {
  meta: { mode: 'explicit-only' },
  ping: (msg) => ipcRenderer.invoke('e2:ping', msg),
  failSync: () => {
    throw new TypeError('preload-sync-error')
  },
  failAsync: () => ipcRenderer.invoke('e2:fail-async'),
  triggerTicks: (tag) => ipcRenderer.send('e2:trigger-ticks', tag),
  onTick: (cb) => {
    const fn = (_event, payload) => cb(payload)
    listeners.set(cb, fn)
    ipcRenderer.on('e2:tick', fn)
  },
  offTick: (cb) => {
    const fn = listeners.get(cb)
    if (fn) {
      ipcRenderer.removeListener('e2:tick', fn)
      listeners.delete(cb)
    }
  },
  onDone: (cb) => {
    ipcRenderer.once('e2:done', (_event, payload) => cb(payload))
  },
  quit: () => ipcRenderer.invoke('e2:quit'),
})

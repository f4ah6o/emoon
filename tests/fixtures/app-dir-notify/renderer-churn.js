'use strict'

if (window !== globalThis || typeof process !== 'undefined' ||
    typeof require !== 'undefined' || typeof __emoonWindowCall !== 'undefined' ||
    typeof ipcRenderer !== 'undefined' || typeof Buffer !== 'undefined' ||
    typeof __emoonDeliverIpc !== 'undefined' || typeof __emoonTakeIpcOutbox !== 'undefined') {
  throw Error('Unexpected renderer globals')
}
if (!window.fixtureNotify) throw Error('Missing preload bridge')
window.fixtureNotify.slow().catch(() => {})

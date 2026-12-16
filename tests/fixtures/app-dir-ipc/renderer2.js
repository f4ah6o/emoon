'use strict'

if (window !== globalThis || typeof process !== 'undefined' ||
    typeof require !== 'undefined' || typeof __emoonWindowCall !== 'undefined' ||
    typeof ipcRenderer !== 'undefined' || typeof Buffer !== 'undefined') {
  throw Error('Unexpected renderer globals')
}
if (!window.fixtureIpc || window.fixtureIpc.windowName !== 'secondary') {
  throw Error('Missing secondary preload bridge')
}
async function run() {
  try {
    const value = await window.fixtureIpc.whoami()
    if (value !== 'secondary') throw Error('Unexpected secondary whoami result')
  } catch {
    return
  }
  try {
    await window.fixtureIpc.destroySlow()
  } catch {
    // Expected when this window is destroyed while the request is pending.
  }
}
run()

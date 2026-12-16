'use strict'

if (window !== globalThis || typeof process !== 'undefined' ||
    typeof require !== 'undefined' || typeof __emoonWindowCall !== 'undefined' ||
    typeof ipcRenderer !== 'undefined' || typeof Buffer !== 'undefined' ||
    typeof __emoonDeliverIpc !== 'undefined' || typeof __emoonTakeIpcOutbox !== 'undefined') {
  throw Error('Unexpected renderer globals')
}
if (!window.fixtureNotify || window.fixtureNotify.windowName !== 'secondary') {
  throw Error('Missing secondary preload bridge')
}

const events = []
let acked = false
function validate() {
  return events.length === 2 &&
    events[0].target === 'secondary' && events[0].seq === 'S1' &&
    events[1].target === 'secondary' && events[1].seq === 'S2'
}
window.fixtureNotify.on('notify:shared', (event) => {
  if (!event || event.eventFrozen !== true || event.portsFrozen !== true ||
      event.senderId !== 2 || !Array.isArray(event.args)) {
    events.push({ invalid: true })
  } else {
    events.push(event.args[0])
  }
  if (!acked && events.length >= 2) {
    acked = true
    window.fixtureNotify.ack(validate()).catch(() => {})
  }
})

window.fixtureNotify.ready('secondary-ready').catch(() => {})

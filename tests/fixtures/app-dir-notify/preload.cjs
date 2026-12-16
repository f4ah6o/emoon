const { contextBridge, ipcRenderer } = require('electron')

const prefix = '--fixture-window='
const windowName = (process.argv.find((arg) => arg.startsWith(prefix)) || '').slice(prefix.length)
if (!windowName) throw Error('Missing fixture window name')

const subscriptions = new Map()
let nextId = 1

function eventSummary(event, args) {
  return {
    senderId: event.senderId,
    eventFrozen: Object.isFrozen(event),
    portsFrozen: Object.isFrozen(event.ports) && Array.isArray(event.ports),
    args,
  }
}

function add(channel, callback, once) {
  if (typeof callback !== 'function') throw TypeError('Expected callback')
  const id = nextId++
  const listener = (event, ...args) => {
    callback(eventSummary(event, args))
  }
  if (once) ipcRenderer.once(channel, listener)
  else ipcRenderer.on(channel, listener)
  subscriptions.set(id, { channel, listener })
  return id
}

function remove(id, method) {
  const entry = subscriptions.get(id)
  if (!entry) return
  ipcRenderer[method](entry.channel, entry.listener)
  subscriptions.delete(id)
}

contextBridge.exposeInMainWorld('fixtureNotify', {
  windowName,
  on: (channel, callback) => add(channel, callback, false),
  once: (channel, callback) => add(channel, callback, true),
  off: (id) => remove(id, 'off'),
  removeListener: (id) => remove(id, 'removeListener'),
  removeAllListeners: (channel) => {
    ipcRenderer.removeAllListeners(channel)
    for (const [id, entry] of [...subscriptions]) {
      if (entry.channel === channel) subscriptions.delete(id)
    }
  },
  removeAll: () => {
    ipcRenderer.removeAllListeners()
    subscriptions.clear()
  },
  ready: (phase) => ipcRenderer.invoke('notify:ready', phase),
  slow: () => ipcRenderer.invoke('notify:slow'),
  echo: (value) => ipcRenderer.invoke('notify:echo', value),
  ack: (ok) => ipcRenderer.invoke('notify:secondary-ack', ok),
})

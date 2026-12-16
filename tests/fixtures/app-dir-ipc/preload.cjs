const { contextBridge, ipcRenderer } = require('electron')

const prefix = '--fixture-window='
const windowName = (process.argv.find((arg) => arg.startsWith(prefix)) || '').slice(prefix.length)
if (!windowName) throw Error('Missing fixture window name')

contextBridge.exposeInMainWorld('fixtureIpc', {
  windowName,
  bootstrap: (value) => ipcRenderer.invoke('ipc:bootstrap', value),
  whoami: () => ipcRenderer.invoke('ipc:whoami', windowName),
  add: (left, right) => ipcRenderer.invoke('ipc:add', left, right),
  ordered: (label, ms) => ipcRenderer.invoke('ipc:ordered', label, ms),
  missing: () => ipcRenderer.invoke('ipc:missing-channel'),
  boom: () => ipcRenderer.invoke('ipc:boom'),
  big: () => ipcRenderer.invoke('ipc:big'),
  fn: () => ipcRenderer.invoke('ipc:function'),
  nothing: () => ipcRenderer.invoke('ipc:nothing'),
  slow: () => ipcRenderer.invoke('ipc:slow'),
  reload: () => ipcRenderer.invoke('ipc:reload'),
  destroySlow: () => ipcRenderer.invoke('ipc:destroy-slow'),
})

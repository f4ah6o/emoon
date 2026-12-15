const { contextBridge, ipcRenderer } = require('electron')

contextBridge.exposeInMainWorld('minimalApi', {
  ping: (msg) => ipcRenderer.invoke('ping', msg),
})

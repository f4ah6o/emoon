const { contextBridge, ipcRenderer } = require('electron')

contextBridge.exposeInMainWorld('e4', {
  ping: () => ipcRenderer.invoke('e4:ping'),
  ack: (cycle) => ipcRenderer.invoke('e4:ack', cycle),
})

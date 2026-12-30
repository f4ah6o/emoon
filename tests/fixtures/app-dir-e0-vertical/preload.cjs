const { contextBridge, ipcRenderer } = require('electron')

contextBridge.exposeInMainWorld('e0Bridge', {
  compute: (left, right) => ipcRenderer.invoke('e0:compute', left, right),
  quit: () => ipcRenderer.invoke('e0:quit'),
})

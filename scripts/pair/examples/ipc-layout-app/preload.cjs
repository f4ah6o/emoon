const { contextBridge, ipcRenderer } = require('electron')

contextBridge.exposeInMainWorld('sizes', {
  change: (count, step) => ipcRenderer.invoke('change-size', count, step),
  listen: callback => {
    ipcRenderer.on('resize-row', (_event, index, step) => callback(index, step))
  },
})

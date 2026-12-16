const { contextBridge, ipcRenderer } = require('electron')
const trace = [document.readyState]
document.addEventListener('DOMContentLoaded', () => trace.push(document.readyState))
window.addEventListener('load', () => {
  trace.push(document.readyState)
  ipcRenderer.invoke('fixture:loaded', trace.join(','), location.href)
})

contextBridge.exposeInMainWorld('protocolProbe', {
  probe: (payload) => ipcRenderer.invoke('fixture:probe', payload),
})

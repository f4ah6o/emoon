const { contextBridge, ipcRenderer } = require('electron')
const parsed = new DOMParser().parseFromString('<svg xmlns="http://www.w3.org/2000/svg"/>', 'image/svg+xml')
if (parsed.documentElement.localName !== 'svg') throw Error('preload SVG parse failed')
const trace = [document.readyState]
document.addEventListener('DOMContentLoaded', () => trace.push(document.readyState))
window.addEventListener('load', () => {
  trace.push(document.readyState)
  ipcRenderer.invoke('fixture:loaded', trace.join(','), location.href)
})

contextBridge.exposeInMainWorld('protocolProbe', {
  probe: (payload) => ipcRenderer.invoke('fixture:probe', payload),
})

const { contextBridge } = require('electron')

contextBridge.exposeInMainWorld('fixtureApi', {
  label: 'preload-ok',
})

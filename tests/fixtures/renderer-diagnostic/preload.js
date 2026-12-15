const { contextBridge } = require('electron')

contextBridge.exposeInMainWorld('diagnostic', {
  increment: value => value + 1,
})

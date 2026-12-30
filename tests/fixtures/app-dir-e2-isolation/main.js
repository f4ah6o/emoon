const path = require('node:path')
const { app, BrowserWindow, ipcMain } = require('electron')

let win = null

ipcMain.handle('e2:ping', async (_event, msg) => `pong:${String(msg)}`)
ipcMain.handle('e2:fail-async', async () => {
  throw new Error('main-rejected')
})
ipcMain.on('e2:trigger-ticks', (event, payload) => {
  if (!win) return
  win.webContents.send('e2:tick', { seq: 1, tag: String(payload) })
  setTimeout(() => {
    if (win) win.webContents.send('e2:tick', { seq: 2, tag: 'after-off' })
  }, 80)
  setTimeout(() => {
    if (win) win.webContents.send('e2:done', { ok: true })
  }, 160)
})
ipcMain.handle('e2:quit', async () => {
  setTimeout(() => app.quit(), 25)
  return 'bye'
})

app.whenReady().then(() => {
  win = new BrowserWindow({
    width: 420,
    height: 240,
    title: 'emoon E2 Isolation',
    webPreferences: {
      preload: path.join(__dirname, 'preload.cjs'),
      contextIsolation: true,
      sandbox: true,
    },
  })
  win.loadFile(path.join(__dirname, 'index.html'))
})

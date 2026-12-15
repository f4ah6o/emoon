import { app, BrowserWindow, ipcMain } from 'electron'
import { join } from 'node:path'

ipcMain.handle('ping', (_event, msg) => `pong:${msg}`)

app.whenReady().then(() => {
  const win = new BrowserWindow({
    title: 'emoon Minimal App',
    width: 640,
    height: 400,
    webPreferences: {
      preload: join(app.getAppPath(), 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
    },
  })
  win.loadFile('index.html')
})

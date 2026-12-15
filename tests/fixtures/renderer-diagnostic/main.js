import { app, BrowserWindow, ipcMain } from 'electron'
import { join } from 'node:path'

app.whenReady().then(() => {
  const win = new BrowserWindow({
    width: 480,
    height: 320,
    webPreferences: {
      preload: join(app.getAppPath(), 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
    },
  })
  ipcMain.handle('diagnostic:increment', async (event, value) => {
    if (event.sender !== win.webContents || event.senderFrame !== win.webContents.mainFrame)
      throw Error('Unexpected sender')
    if (!Number.isSafeInteger(value)) throw Error('Invalid diagnostic value')
    return value + 1
  })
  // Reuse the same native window after the host discards the failed document.
  win.loadFile('pages/index.html').catch(error => {
    console.error('First load rejected:', error.message)
    return win.loadFile('pages/index.html')
  })
})

import { app, BrowserWindow, ipcMain } from 'electron'
import { join } from 'node:path'

let window
app
  .whenReady()
  .then(() => {
    window = new BrowserWindow({
      title: 'Layout between messages',
      width: 460,
      height: 310,
      useContentSize: true,
      autoHideMenuBar: true,
      show: true,
      webPreferences: {
        preload: join(app.getAppPath(), 'preload.cjs'),
        contextIsolation: true,
        nodeIntegration: false,
        sandbox: true,
      },
    })
    ipcMain.handle('change-size', (event, count, step) => {
      if (event.sender !== window.webContents) throw Error('Unknown sender')
      if (!Number.isInteger(count) || count < 1 || count > 16 || !Number.isFinite(step))
        throw Error('Invalid size change')
      for (let i = 1; i <= count; ++i) window.webContents.send('resize-row', i, step)
      return count
    })
    return window.loadFile('index.html')
  })
  .catch(() => app.exit(1))

import { app, BrowserWindow, ipcMain } from 'electron'
import { join } from 'node:path'

let win

app.whenReady().then(() => {
  win = new BrowserWindow({
    title: 'emoon E0 Vertical',
    width: 420,
    height: 240,
    show: true,
    webPreferences: {
      preload: join(app.getAppPath(), 'preload.cjs'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
    },
  })

  ipcMain.handle('e0:compute', async (event, left, right) => {
    if (event.sender !== win.webContents || event.senderFrame !== win.webContents.mainFrame) {
      throw Error('Unexpected IPC sender')
    }
    await new Promise((resolve) => setTimeout(resolve, 25))
    return `${left}+${right}=${left + right}`
  })

  ipcMain.handle('e0:quit', (event) => {
    if (event.sender !== win.webContents || event.senderFrame !== win.webContents.mainFrame) {
      throw Error('Unexpected IPC sender')
    }
    setTimeout(() => {
      app.quit()
    }, 20)
    return 'quitting'
  })

  win.loadFile('index.html').catch((error) => {
    console.error(error)
    app.exit(1)
  })
})

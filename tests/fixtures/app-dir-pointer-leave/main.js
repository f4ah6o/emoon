import { app, BrowserWindow } from 'electron'
const windows = []
app.whenReady().then(async () => {
  for (const [width, height] of [[240, 200], [200, 180]]) {
    const win = new BrowserWindow({
      width, height, useContentSize: true, autoHideMenuBar: true, show: true,
      webPreferences: { contextIsolation: true, nodeIntegration: false, sandbox: true },
    })
    windows.push(win)
    await win.loadFile('index.html')
  }
}).catch(() => app.exit(1))

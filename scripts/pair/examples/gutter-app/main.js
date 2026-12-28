import { app, BrowserWindow } from 'electron'

let window
app
  .whenReady()
  .then(() => {
    window = new BrowserWindow({
      title: 'Scroll gutters',
      width: 420,
      height: 296,
      useContentSize: true,
      autoHideMenuBar: true,
      show: true,
      webPreferences: { contextIsolation: true, nodeIntegration: false, sandbox: true },
    })
    return window.loadFile('index.html')
  })
  .catch(() => app.exit(1))

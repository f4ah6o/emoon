import { app, BrowserWindow } from 'electron'

let window
app
  .whenReady()
  .then(() => {
    window = new BrowserWindow({
      title: 'Typography',
      width: 704,
      height: 418,
      useContentSize: true,
      autoHideMenuBar: true,
      show: true,
      webPreferences: { contextIsolation: true, nodeIntegration: false, sandbox: true },
    })
    return window.loadFile('index.html')
  })
  .catch(() => app.exit(1))

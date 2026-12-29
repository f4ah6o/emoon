import { app, BrowserWindow } from 'electron'

let window
app
  .whenReady()
  .then(() => {
    window = new BrowserWindow({
      title: 'Functional borders and decimal markers',
      width: 560,
      height: 280,
      useContentSize: true,
      autoHideMenuBar: true,
      show: true,
      webPreferences: { contextIsolation: true, nodeIntegration: false, sandbox: true },
    })
    return window.loadFile('index.html')
  })
  .catch(() => app.exit(1))

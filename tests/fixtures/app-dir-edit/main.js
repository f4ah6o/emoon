import { app, BrowserWindow } from 'electron'
import { join } from 'node:path'

app.whenReady().then(() => {
  const win = new BrowserWindow({
    title: 'emoon AppDir Fixture',
    width: 320,
    height: 200,
    show: true,
    webPreferences: {
      preload: join(app.getAppPath(), 'preload.cjs'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
    },
  })
  win.loadFile('index.html').catch((error) => {
    console.error(error)
    app.exit(1)
  })
})

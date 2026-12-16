import { app, BrowserWindow, Menu } from 'electron'
import { join } from 'node:path'

app.whenReady().then(() => {
  Menu.setApplicationMenu(Menu.buildFromTemplate([{ label: 'File', submenu: [{ role: 'quit' }] }]))
  app.on('before-quit', () => console.error('fixture: before-quit'))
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

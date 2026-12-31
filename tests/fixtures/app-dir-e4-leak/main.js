const { app, BrowserWindow, ipcMain } = require('electron')
const path = require('node:path')

const TARGET = Number((typeof process !== 'undefined' && process.env && process.env.E4_CYCLES) || '100')
const TRACE_ALL = typeof process !== 'undefined' && process.env && process.env.E4_TRACE_ALL === '1'
const MILESTONES = new Set([1, 10, 25, 50, 75, 100, 250, 500, 750, 1000, 1500, 2000, 2500, 3000])
let win = null
let cycle = 0

app.whenReady().then(() => {
  win = new BrowserWindow({
    title: 'emoon E4 Leak',
    width: 320,
    height: 180,
    show: true,
    webPreferences: {
      preload: path.join(__dirname, 'preload.cjs'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
    },
  })

  ipcMain.handle('e4:ping', () => {
    cycle += 1
    return { cycle, target: TARGET }
  })

  ipcMain.handle('e4:ack', (_event, ackCycle) => {
    if (ackCycle !== cycle) {
      console.error('E4_MISMATCH expected=' + cycle + ' got=' + ackCycle)
      app.exit(2)
      return false
    }
    if (TRACE_ALL || MILESTONES.has(cycle) || cycle === TARGET) {
      let countsSuffix = ''
      if (typeof globalThis.__emoonMainResourceCounts === 'function') {
        const c = globalThis.__emoonMainResourceCounts()
        countsSuffix = ' activeDocs=' + c.activeDocs + ' latestDocs=' + c.latestDocByWindow + ' timers=' + c.timers
      }
      console.log('E4_CYCLE ' + cycle + '/' + TARGET + countsSuffix)
    }
    if (cycle >= TARGET) {
      setTimeout(() => app.quit(), 0)
    } else {
      setTimeout(() => {
        win.loadFile('index.html').catch((err) => {
          console.error(err)
          app.exit(1)
        })
      }, 0)
    }
    return true
  })

  win.loadFile('index.html').catch((err) => {
    console.error(err)
    app.exit(1)
  })
})

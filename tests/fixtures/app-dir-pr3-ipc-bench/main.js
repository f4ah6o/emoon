const { app, BrowserWindow, ipcMain } = require('electron')
const path = require('node:path')

const env = (typeof process !== 'undefined' && process.env) ? process.env : {}
const MODE = env.PR3_MODE || 'startup'
const KIND = env.PR3_IPC_KIND || 'invoke_handle'
const WARMUP = Number(env.PR3_WARMUP || '500')
const ITERS = Number(env.PR3_ITERS || '10000')

let win = null

app.whenReady().then(() => {
  win = new BrowserWindow({
    title: 'emoon PR3 Startup & IPC Bench',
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

  ipcMain.handle('pr3:config', () => ({
    mode: MODE,
    kind: KIND,
    warmup: WARMUP,
    iters: ITERS,
  }))

  ipcMain.handle('pr3:done', (_event, report) => {
    const tag = report && report.tag ? String(report.tag) : 'PR3_RESULT'
    console.log(tag + ' ' + JSON.stringify(report && report.payload ? report.payload : {}))
    const exitCode = report && report.ok ? 0 : 2
    setTimeout(() => app.exit(exitCode), 0)
    return true
  })

  // invoke/handle benchmark handler
  ipcMain.handle('pr3:invoke', (_event, seq, text) => ({
    seq,
    len: typeof text === 'string' ? text.length : 0,
  }))

  // invoke/handle differential test handler
  ipcMain.handle('pr3:invoke-diff', (_event, payload) => {
    if (payload && payload.fail) {
      throw new Error('expected-invoke-error:' + String(payload.code || ''))
    }
    const nums = Array.isArray(payload && payload.nums) ? payload.nums : []
    let sum = 0
    for (let i = 0; i < nums.length; i++) sum += nums[i]
    return {
      echo: payload,
      sum,
      unicode: '日本語-🚀-' + String(payload && payload.id),
    }
  })

  // send/on benchmark handler
  ipcMain.on('pr3:ping', (_event, seq, text) => {
    if (win && win.webContents) {
      win.webContents.send('pr3:pong', seq, typeof text === 'string' ? text.length : 0)
    }
  })

  // send/on differential test handler
  ipcMain.on('pr3:send-diff', (_event, seq, obj) => {
    if (win && win.webContents) {
      win.webContents.send('pr3:send-diff-reply', seq, obj, 'main-ack:' + seq)
    }
  })

  // sendSync benchmark handler
  ipcMain.on('pr3:sync', (event, seq, text) => {
    event.returnValue = {
      seq,
      len: typeof text === 'string' ? text.length : 0,
    }
  })

  // sendSync differential test handler
  ipcMain.on('pr3:sync-diff', (event, kind, val) => {
    if (kind === 'undef') {
      event.returnValue = undefined
    } else if (kind === 'null') {
      event.returnValue = null
    } else if (kind === 'bool') {
      event.returnValue = !val
    } else {
      event.returnValue = { kind, val, tag: 'sync:' + kind }
    }
  })

  win.loadFile('index.html').catch((err) => {
    console.error(err)
    app.exit(1)
  })
})

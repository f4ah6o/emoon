import { app, BrowserWindow, ipcMain } from 'electron'
import { join } from 'node:path'

const delay = (ms) => new Promise((resolve) => setTimeout(resolve, ms))
let primary
let secondary
let secondaryReadyResolve
let sharedAckResolve
let sharedAckReject
const secondaryReady = new Promise((resolve) => { secondaryReadyResolve = resolve })
const sharedAck = new Promise((resolve, reject) => {
  sharedAckResolve = resolve
  sharedAckReject = reject
})

function expectSender(event, window) {
  if (event.sender !== window.webContents ||
      event.senderFrame !== window.webContents.mainFrame) {
    throw Error('Unexpected IPC sender')
  }
}

app.whenReady().then(() => {
  const preload = join(app.getAppPath(), 'preload.cjs')
  const webPreferences = (fixtureWindow) => ({
    preload,
    additionalArguments: [`--fixture-window=${fixtureWindow}`],
    contextIsolation: true,
    nodeIntegration: false,
    sandbox: true,
  })
  primary = new BrowserWindow({
    title: 'emoon Notify Fixture',
    width: 520,
    height: 260,
    show: true,
    webPreferences: webPreferences('primary'),
  })
  secondary = new BrowserWindow({
    title: 'emoon Notify Secondary',
    width: 260,
    height: 160,
    show: false,
    webPreferences: webPreferences('secondary'),
  })

  ipcMain.handle('notify:secondary-ready', (event) => {
    expectSender(event, secondary)
    secondaryReadyResolve()
    return true
  })
  ipcMain.handle('notify:secondary-ack', (event, ok) => {
    expectSender(event, secondary)
    if (ok === true) sharedAckResolve()
    else sharedAckReject(Error('secondary notification validation failed'))
    return true
  })
  ipcMain.handle('notify:slow', async () => {
    await delay(500)
    return 'slow'
  })
  ipcMain.handle('notify:echo', async (event, value) => {
    expectSender(event, primary)
    primary.webContents.send('notify:echo-reply', { reply: value })
    return `echo:${value}`
  })
  ipcMain.handle('notify:ready', async (event, phase) => {
    switch (phase) {
      case 'secondary-ready': {
        if (event.sender !== secondary.webContents ||
            event.senderFrame !== secondary.webContents.mainFrame) {
          throw Error('Unexpected IPC sender')
        }
        secondaryReadyResolve()
        return true
      }
      case 'basic': {
        expectSender(event, primary)
        primary.webContents.send('notify:late', { marker: 'old' })
        const payload = { seq: 1, text: 'alpha', nested: { value: 'before' } }
        primary.webContents.send('notify:basic', payload, [1, 2, 3], 'tail')
        payload.nested.value = 'after'
        primary.webContents.send('notify:basic', payload, { second: true })
        primary.webContents.send('notify:basic', 'third')
        primary.webContents.send('notify:done', 'basic')
        return 'basic'
      }
      case 'late': {
        expectSender(event, primary)
        primary.webContents.send('notify:late', { marker: 'new' })
        primary.webContents.send('notify:done', 'late')
        return 'late'
      }
      case 'contracts': {
        expectSender(event, primary)
        primary.webContents.send('notify:contract-dupe', 'd1')
        primary.webContents.send('notify:contract-remove', 'first')
        primary.webContents.send('notify:contract-remove', 'second')
        primary.webContents.send('notify:contract-once', 'o1')
        primary.webContents.send('notify:contract-once', 'o2')
        primary.webContents.send('notify:contract-removeall-x', 'x1')
        primary.webContents.send('notify:contract-removeall-x', 'x2')
        primary.webContents.send('notify:contract-removeall-y', 'y1')
        primary.webContents.send('notify:contract-off-removed', 'off1')
        primary.webContents.send('notify:contract-off-kept', 'keep1')
        primary.webContents.send('notify:contract-once-off', 'onceoff1')
        primary.webContents.send('notify:contract-removeall-all-x', 'all-x1')
        primary.webContents.send('notify:contract-removeall-all-x', 'all-x2')
        primary.webContents.send('notify:contract-removeall-all-y', 'all-y1')
        primary.webContents.send('notify:done', 'contracts')
        return 'contracts'
      }
      case 'shared': {
        expectSender(event, primary)
        await secondaryReady
        secondary.webContents.send('notify:shared', { target: 'secondary', seq: 'S1' })
        primary.webContents.send('notify:shared', { target: 'primary', seq: 'P1' })
        secondary.webContents.send('notify:shared', { target: 'secondary', seq: 'S2' })
        await sharedAck
        secondary.destroy()
        primary.webContents.send('notify:done', 'shared')
        return 'shared'
      }
      case 'overflow': {
        expectSender(event, primary)
        for (let i = 0; i < 70; i++) {
          primary.webContents.send('notify:overflow', { seq: i })
        }
        await Promise.resolve()
        primary.webContents.send('notify:done', 'overflow')
        return 'overflow'
      }
      case 'errors': {
        expectSender(event, primary)
        let thrown = 0
        for (const value of [1n, (() => { const cycle = {}; cycle.self = cycle; return cycle })(), 'x'.repeat(65537)]) {
          try {
            primary.webContents.send('notify:bad', value)
          } catch {
            thrown++
          }
        }
        try {
          primary.webContents.send('', 'bad-channel')
        } catch {
          thrown++
        }
        primary.webContents.send('notify:errors', { thrown })
        primary.webContents.send('notify:done', 'errors')
        return 'errors'
      }
      case 'interleave': {
        expectSender(event, primary)
        primary.webContents.send('notify:interleave', 'ping')
        primary.webContents.send('notify:done', 'interleave')
        return 'interleave'
      }
      case 'churn': {
        expectSender(event, primary)
        const baseline = BrowserWindow.getAllWindows().length
        for (let i = 0; i < 3; i++) {
          const window = new BrowserWindow({
            title: `emoon Notify Churn ${i + 1}`,
            width: 240,
            height: 160,
            show: false,
            webPreferences: webPreferences(`churn-${i + 1}`),
          })
          await window.loadFile('churn.html')
          window.destroy()
        }
        return { cycles: 3, baseline }
      }
      case 'replace': {
        expectSender(event, primary)
        for (let i = 0; i < 20; i++) {
          primary.webContents.send('notify:stale-marker', { marker: 'old-document', n: i })
        }
        await Promise.resolve()
        await primary.loadFile('index-replaced.html')
        return 'replace-started'
      }
      case 'post-replace': {
        expectSender(event, primary)
        primary.webContents.send('notify:post-replace', { marker: 'new-document' })
        primary.webContents.send('notify:done', 'post-replace')
        return 'post-replace'
      }
      default:
        throw Error(`Unknown notification phase: ${phase}`)
    }
  })

  primary.loadFile('index.html').catch((error) => {
    console.error(error);
    app.exit(1);
  })
  secondary.loadFile('second.html').catch((error) => {
    console.error(error);
    app.exit(1);
  })
})

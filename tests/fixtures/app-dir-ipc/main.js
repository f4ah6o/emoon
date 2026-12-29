import { app, BrowserWindow, ipcMain } from 'electron'
import { join } from 'node:path'

const delay = (ms) => new Promise((resolve) => setTimeout(resolve, ms))
let primary
let secondary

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
    title: 'emoon IPC Fixture',
    width: 420,
    height: 360,
    show: true,
    webPreferences: webPreferences('primary'),
  })
  secondary = new BrowserWindow({
    title: 'emoon IPC Secondary',
    width: 240,
    height: 160,
    show: false,
    webPreferences: webPreferences('secondary'),
  })
  ipcMain.handle('ipc:whoami', async (event, expected) => {
    if (expected === 'primary' && event.sender === primary.webContents &&
        event.senderFrame === primary.webContents.mainFrame) return 'primary'
    if (expected === 'secondary' && event.sender === secondary.webContents &&
        event.senderFrame === secondary.webContents.mainFrame) return 'secondary'
    throw Error('Unexpected IPC sender or window')
  })
  ipcMain.handle('ipc:bootstrap', async (event, value) => {
    expectSender(event, primary)
    if (value !== 'boot') throw Error('Invalid bootstrap value')
    await delay(10)
    return `initial:${value}`
  })
  ipcMain.handle('ipc:add', async (event, left, right) => {
    expectSender(event, primary)
    await delay(40)
    return `${left}+${right}=${left + right}`
  })
  ipcMain.handle('ipc:ordered', async (event, label, ms) => {
    expectSender(event, primary)
    await delay(ms)
    return label
  })
  ipcMain.handle('ipc:boom', async (event) => {
    expectSender(event, primary)
    throw Error('fixture boom')
  })
  ipcMain.handle('ipc:big', async (event) => {
    expectSender(event, primary)
    return 42n
  })
  ipcMain.handle('ipc:function', async (event) => {
    expectSender(event, primary)
    return () => {}
  })
  ipcMain.handle('ipc:nothing', async (event) => {
    expectSender(event, primary)
    return undefined
  })
  ipcMain.handle('ipc:slow', async (event) => {
    expectSender(event, primary)
    await delay(250)
    return 'late'
  })
  ipcMain.handle('ipc:reload', async (event) => {
    expectSender(event, primary)
    setTimeout(() => {
      primary.loadFile('index.html').catch((error) => console.error(error))
    }, 80)
    return 'reloading'
  })
  ipcMain.handle('ipc:destroy-slow', async (event) => {
    expectSender(event, secondary)
    setTimeout(() => secondary.destroy(), 80)
    await delay(250)
    return 'late'
  })
  // Keep the chain sequential and validate every actual Main handler.
  // Renderer input/timer observations are accepted only while its chain
  // still has subsequent replies to process.
  let chainCount = 0
  ipcMain.handle('ipc:chain', (event, seq) => {
    expectSender(event, primary)
    if (!Number.isSafeInteger(seq) || seq !== ++chainCount || seq > 8192)
      throw Error('Duplicate, missing or invalid chain request')
    return String(seq)
  })
  ipcMain.handle('ipc:chain-report', (event, count, inputAt, timerAt) => {
    expectSender(event, primary)
    if (![count, inputAt, timerAt].every(Number.isSafeInteger) ||
        count !== chainCount || count < 32 || count > 8192 ||
        inputAt < 8 || inputAt >= count || timerAt < 8 || timerAt >= count)
      throw Error('Input and timer did not both progress during the invoke chain')
    console.log('CP42_CHAIN_RESULT ' + JSON.stringify({ count, inputAt, timerAt }))
    return 'chain-pass'
  })
  ipcMain.handle('ipc:stale-followup', () => {
    throw Error('A retired document attempted a follow-up invoke')
  })
  primary.loadFile('index.html').catch((error) => {
    console.error(error)
    app.exit(1)
  })
  secondary.loadFile('second.html').catch((error) => {
    console.error(error)
    app.exit(1)
  })
})

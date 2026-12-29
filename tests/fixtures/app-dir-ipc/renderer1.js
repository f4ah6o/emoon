'use strict'

if (window !== globalThis || typeof process !== 'undefined' ||
    typeof require !== 'undefined' || typeof __emoonWindowCall !== 'undefined' ||
    typeof ipcRenderer !== 'undefined' || typeof Buffer !== 'undefined') {
  throw Error('Unexpected renderer globals')
}
if (!window.fixtureIpc || window.fixtureIpc.windowName !== 'primary') {
  throw Error('Missing primary preload bridge')
}
const result = document.getElementById('result')
const who = document.getElementById('who')
function setResult(text, color) {
  result.textContent = text
  result.style.background = color
}
async function boot() {
  try {
    const value = await window.fixtureIpc.bootstrap('boot')
    if (value !== 'initial:boot') throw Error('Unexpected bootstrap result')
    setResult('initial:boot', '#1f6feb')
  } catch {
    setResult('bootstrap-failed', '#6e7781')
  }
  try {
    const value = await window.fixtureIpc.whoami()
    if (value !== 'primary') throw Error('Unexpected whoami result')
    who.textContent = value
    who.style.background = '#6e40c9'
  } catch {
    who.textContent = 'who-failed'
    who.style.background = '#6e7781'
  }
}
boot()
document.getElementById('basic').addEventListener('click', async () => {
  try {
    const value = await window.fixtureIpc.add(20, 22)
    setResult(String(value), value === '20+22=42' ? '#8250df' : '#6e7781')
  } catch {
    setResult('add-failed', '#6e7781')
  }
})
document.getElementById('order').addEventListener('click', async () => {
  try {
    const values = await Promise.all([
      window.fixtureIpc.ordered('A', 150),
      window.fixtureIpc.ordered('B', 10),
      window.fixtureIpc.ordered('C', 80),
    ])
    const joined = values.join(',')
    setResult(joined, joined === 'A,B,C' ? '#bf8700' : '#6e7781')
  } catch {
    setResult('order-failed', '#6e7781')
  }
})
document.getElementById('errors').addEventListener('click', async () => {
  let rejected = 0
  for (const call of [
    () => window.fixtureIpc.missing(),
    () => window.fixtureIpc.boom(),
    () => window.fixtureIpc.big(),
    () => window.fixtureIpc.fn(),
  ]) {
    try {
      await call()
    } catch {
      rejected++
    }
  }
  let undefinedOk = false
  try {
    undefinedOk = (await window.fixtureIpc.nothing()) === undefined
  } catch {
    undefinedOk = false
  }
  setResult(`errors:${rejected}/${undefinedOk}`, rejected === 4 && undefinedOk ? '#cf222e' : '#6e7781')
})
document.getElementById('reload').addEventListener('click', () => {
  window.fixtureIpc.slow().then(() => window.fixtureIpc.staleFollowup()).catch(() => {})
  window.fixtureIpc.reload().catch(() => {})
  setResult('reloading', '#6e7781')
})

// Start a sequential stream of real invokes. Only the real X11 click
// and renderer timer can complete their respective conditions. Leave
// the progress bar stable while work is active so the harness can aim.
let chainRunning = false
let chainCount = 0
let inputAt = 0
let timerAt = 0
document.getElementById('signal').addEventListener('click', () => {
  if (chainRunning && chainCount >= 8 && !inputAt) inputAt = chainCount
})
document.getElementById('chain').addEventListener('click', async () => {
  if (chainRunning || chainCount) return
  chainRunning = true
  const deadline = Date.now() + 20000
  try {
    for (let seq = 1; seq <= 8192; ++seq) {
      if (Date.now() > deadline) throw Error('invoke chain deadline')
      const reply = await window.fixtureIpc.chain(seq)
      if (reply !== String(seq)) throw Error('invalid chained reply')
      chainCount = seq
      if (seq === 8) {
        setResult('chain-running', '#d29922')
        setTimeout(() => { if (chainRunning) timerAt = chainCount }, 0)
      }
      if (seq >= 32 && inputAt >= 8 && timerAt >= 8 && seq > inputAt && seq > timerAt) {
        const report = await window.fixtureIpc.chainReport(seq, inputAt, timerAt)
        if (report !== 'chain-pass') throw Error('invalid chain report')
        setResult('chain-pass', '#238636')
        return
      }
    }
    throw Error('invoke chain exhausted without concurrent input and timer')
  } catch {
    setResult('chain-failed', '#cf222e')
  } finally {
    chainRunning = false
  }
})

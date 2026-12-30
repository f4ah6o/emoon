'use strict'

if (window !== globalThis || typeof process !== 'undefined' ||
    typeof require !== 'undefined' || typeof __emoonWindowCall !== 'undefined' ||
    typeof ipcRenderer !== 'undefined' || typeof Buffer !== 'undefined') {
  throw Error('Unexpected renderer globals')
}
if (!window.e0Bridge || typeof window.e0Bridge.compute !== 'function' ||
    typeof window.e0Bridge.quit !== 'function') {
  throw Error('Missing e0Bridge preload API')
}

const status = document.getElementById('status')

document.getElementById('trigger').addEventListener('click', async () => {
  try {
    const reply = await window.e0Bridge.compute(20, 22)
    status.textContent = String(reply)
    status.style.background = reply === '20+22=42' ? '#8250df' : '#cf222e'
  } catch {
    status.textContent = 'ipc-error'
    status.style.background = '#cf222e'
  }
})

document.getElementById('quit').addEventListener('click', async () => {
  try {
    await window.e0Bridge.quit()
  } catch {
    status.textContent = 'quit-error'
    status.style.background = '#cf222e'
  }
})

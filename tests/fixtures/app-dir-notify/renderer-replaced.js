'use strict'

if (window !== globalThis || typeof process !== 'undefined' ||
    typeof require !== 'undefined' || typeof __emoonWindowCall !== 'undefined' ||
    typeof ipcRenderer !== 'undefined' || typeof Buffer !== 'undefined' ||
    typeof __emoonDeliverIpc !== 'undefined' || typeof __emoonTakeIpcOutbox !== 'undefined') {
  throw Error('Unexpected renderer globals')
}
if (!window.fixtureNotify || window.fixtureNotify.windowName !== 'primary') {
  throw Error('Missing primary preload bridge')
}

const post = []
const stale = []
let doneResolve
const done = new Promise((resolve) => { doneResolve = resolve })
window.fixtureNotify.on('notify:stale-marker', (event) => { stale.push(event.args[0]) })
window.fixtureNotify.on('notify:post-replace', (event) => { post.push(event.args[0]) })
window.fixtureNotify.on('notify:done', (event) => {
  if (event.args[0] === 'post-replace') doneResolve()
})

;(async () => {
  try {
    const ready = window.fixtureNotify.ready('post-replace')
    await Promise.all([ready, done])
    if (post.length !== 1 || post[0].marker !== 'new-document' || stale.length !== 0) {
      throw Error('post replace validation')
    }
    document.getElementById('s-post').style.background = '#1f6feb'
  } catch {
    document.getElementById('s-post').style.background = '#cf222e'
  }
})()

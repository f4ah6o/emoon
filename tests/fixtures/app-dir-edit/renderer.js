'use strict'

if (window !== globalThis || typeof process !== 'undefined' ||
    typeof require !== 'undefined' || typeof __emoonWindowCall !== 'undefined') {
  throw Error('Unexpected renderer globals')
}
if (!window.fixtureApi || window.fixtureApi.label !== 'preload-ok') {
  throw Error('Missing preload bridge')
}
const status = document.getElementById('status')
const toggle = document.querySelector('textarea')
let clicks = 0
toggle.addEventListener('click', e => { if (e.target === toggle) clicks++ })
const edits = []
toggle.addEventListener('input', () => {
  edits.push(toggle.value)
  status.textContent = edits.join("/")
  if (clicks !== 1 || (toggle.hasAttribute('data-anonymous') && toggle.hasAttribute('id'))) return
  if (document.activeElement === toggle && edits.join('/') === 'a/ab/abc/ab/abd') status.style.background = '#1f6feb'
})

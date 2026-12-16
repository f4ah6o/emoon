'use strict'

if (window !== globalThis || typeof process !== 'undefined' ||
    typeof require !== 'undefined' || typeof __emoonWindowCall !== 'undefined') {
  throw Error('Unexpected renderer globals')
}
if (!window.fixtureApi || window.fixtureApi.label !== 'preload-ok') {
  throw Error('Missing preload bridge')
}
const status = document.getElementById('status')
const toggle = document.getElementById('toggle')
toggle.addEventListener('click', () => {
  status.textContent = 'Changed'
  status.style.background = '#1f6feb'
  toggle.textContent = 'Clicked'
})

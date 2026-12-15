'use strict'

if (window !== globalThis || typeof process !== 'undefined' ||
    typeof require !== 'undefined' || typeof __emoonWindowCall !== 'undefined') {
  throw Error('Unexpected renderer globals')
}
if (window.previousDocument) throw Error('Reused renderer global')
window.previousDocument = true
const stages = [document.readyState]
document.addEventListener('readystatechange', () => stages.push(document.readyState))
Promise.resolve().then(() => stages.push('script microtask'))
document.addEventListener('DOMContentLoaded', () => {
  stages.push('DOMContentLoaded')
  Promise.resolve().then(() => stages.push('ready microtask'))
})
window.addEventListener('load', () => {
  if (stages.join('/') !== 'loading/script microtask/interactive/DOMContentLoaded/ready microtask/complete')
    throw Error('Unexpected renderer lifecycle')
  if (!Object.isFrozen(window.diagnostic) || window.diagnostic.increment(41) !== 42)
    throw Error('Preload bridge check failed')
})

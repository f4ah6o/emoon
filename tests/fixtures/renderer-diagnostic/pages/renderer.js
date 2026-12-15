'use strict'

if (window !== globalThis || typeof process !== 'undefined' ||
    typeof require !== 'undefined' || typeof __emoonWindowCall !== 'undefined') {
  throw Error('Unexpected renderer globals')
}
if (!Object.isFrozen(window.diagnostic) || window.diagnostic.increment(41) !== 42) {
  throw Error('Preload bridge check failed')
}

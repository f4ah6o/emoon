import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import vm from 'node:vm'
const source = readFileSync(new URL('../../cmd/emoon/main_loader_dir.mbt', import.meta.url), 'utf8')
const js = source.slice(source.indexOf('globalThis.__emoonMenuQuit'), source.indexOf('globalThis.__emoonCloseWindow')).replace(/^ *#\|/gm, '')
let menu, calls = 0, dead = false
const ctx = {
  Menu: { getApplicationMenu: () => menu },
  BrowserWindow: { getAllWindows: () => [{id: 42, isDestroyed: () => dead}] },
  app: { quit() { calls++ } },
}
vm.runInNewContext(js, ctx)
const quit = ctx.__emoonMenuQuit
quit(42)
const item = {role: 'quit'}
for (const override of [{enabled:false}, {visible:false}, {registerAccelerator:false}, {accelerator:'Ctrl+W'}, {role:'close'}]) {
  menu = {items: [{submenu: [{...item, ...override}]}]}
  quit(42)
}
menu = {items: []}
menu.items.push({submenu:menu}, {submenu:[item]})
quit(41)
dead = true
quit(42)
assert.equal(calls, 0)
dead = false
quit(42)
assert.equal(calls, 1)
console.log('menu quit routing PASS')

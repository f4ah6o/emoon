import test from 'node:test'
import assert from 'node:assert/strict'
import { createContext, runInContext } from 'node:vm'
import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { tmpdir } from 'node:os'
import { pathToFileURL } from 'node:url'

function source(name) {
  const path = new URL('../../../electron_v2/' + name + '.mbt', import.meta.url)
  return readFileSync(path, 'utf8').split('\n').filter(s => s.trimStart().startsWith('#|'))
    .map(s => s.replace(/^\s*#\|/, '')).join('\n')
}
function dom(run, host = {}) {
  const ctx = createContext(host)
  for (const name of ['react_dom_shim', 'web_primitives', 'svg_parser'])
    runInContext(source(name), ctx, { filename: name })
  return JSON.parse(runInContext('JSON.stringify((' + run.toString() + ')())', ctx))
}

test('compound selectors retain scope, ordered siblings, lists and attribute boundaries', () => {
  const actual = dom(() => {
    __emoonSetBodyHtml('<main><ul id="a"><li class="entry"><span>one</span></li>' +
      '<li class="entry extra" title="a, b"><span>two</span></li><li>three</li></ul><span>four</span></main>')
    const q = document.querySelector('main > ul#a')
    const item = q.querySelector(':scope > li.entry.extra[title="a, b"]')
    let invalid = false
    try { document.querySelector('li >') } catch (e) { invalid = e.name === 'SyntaxError' }
    return [item.textContent, item.matches('li.entry:nth-child(2n)'),
      item.querySelector('span').closest('ul#a').id, q.querySelectorAll('li + li').length,
      q.querySelectorAll('li:first-child ~ li:not(.extra)').length,
      q.querySelectorAll(':is(.entry, .extra) span, li:last-child').map(n => n.textContent),
      q.querySelectorAll('main span').length, document.querySelector('html') === document.documentElement,
      item.matches('[title^="A" i][title$="b"]'), invalid]
  })
  assert.deepEqual(actual, ['two', true, 'a', 2, 1, ['one', 'two', 'three'], 2, true, true, true])
})

test('walker and iterator distinguish rejected subtrees and skipped elements', () => {
  const actual = dom(() => {
    __emoonSetBodyHtml('<main>a<i>hidden</i><b>word</b>z</main>')
    const main = document.querySelector('main')
    const filter = n => n.localName === 'i' ? NodeFilter.FILTER_REJECT :
      n.nodeType === Node.TEXT_NODE ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_SKIP
    function read(it) {
      const nodes = []
      while (true) {
        const node = it.nextNode()
        if (!node) return nodes
        nodes.push(node.data)
      }
    }
    const walker = document.createTreeWalker(main, NodeFilter.SHOW_ALL, filter)
    const forward = read(walker)
    const prev = walker.previousNode().data
    const iterator = document.createNodeIterator(main, NodeFilter.SHOW_ALL, { acceptNode: filter })
    const texts = document.createTreeWalker(main, NodeFilter.SHOW_TEXT)
    return [forward, prev, read(iterator), read(texts), iterator.previousNode().data]
  })
  assert.deepEqual(actual, [['a', 'word', 'z'], 'word', ['a', 'hidden', 'word', 'z'],
    ['a', 'hidden', 'word', 'z'], 'z'])
})

test('namespace attributes, rendered line breaks and textarea defaults retain live state', () => {
  const actual = dom(() => {
    const svg = document.createElementNS('http://www.w3.org/2000/svg', 'use')
    const ns = 'http://www.w3.org/1999/xlink'
    svg.setAttributeNS(ns, 'xlink:href', '#one')
    const ref = svg.getAttributeNS(ns, 'href')
    svg.setAttributeNS(ns, 'second:href', '#two')
    const changed = svg.getAttributeNS(ns, 'href')
    svg.removeAttributeNS(ns, 'href')
    const field = document.createElement('textarea')
    field.defaultValue = 'seed'
    const initial = field.value
    field.value = 'live'
    field.defaultValue = 'reset'
    __emoonSetBodyHtml('<main><div>a    b</div><span hidden>ignore</span><div>c<br>d</div></main>')
    const content = document.querySelector('main')
    const rendered = content.innerText
    content.innerText = 'a\r\nb'
    return [ref, changed, svg.hasAttributeNS(ns, 'href'), Object.prototype.toString.call(svg),
      initial, field.value, field.textContent, rendered, content.innerText]
  })
  assert.deepEqual(actual, ['#one', '#two', false, '[object SVGElement]', 'seed', 'live', 'reset', 'a b\nc\nd', 'a\nb'])
})

test('submit is cancelable, reports the real submitter and honors a canceled click', () => {
  const actual = dom(() => {
    __emoonSetBodyHtml('<form><button id="send"><span>Send</span></button><button type="button">Other</button></form>')
    const form = document.querySelector('form')
    const send = document.getElementById('send')
    const events = []
    form.addEventListener('submit', e => {
      e.preventDefault()
      events.push([e instanceof SubmitEvent, e.submitter?.id, e.defaultPrevented])
    })
    send.querySelector('span').click()
    form.querySelector('[type=button]').click()
    send.addEventListener('click', e => e.preventDefault())
    send.click()
    form.requestSubmit(send)
    return events
  })
  assert.deepEqual(actual, [[true, 'send', true], [true, 'send', true]])
})

test('modified keyboard events select text, cancel input and preserve composition state', () => {
  const actual = dom(() => {
    __emoonSetBodyHtml('<input value="alpha">')
    const e = document.querySelector('input')
    e.focus()
    const events = []
    e.addEventListener('keydown', event => {
      events.push([event.key, event.ctrlKey, event.shiftKey, event.code, event.repeat])
      if (event.key === 't') event.preventDefault()
    })
    const composition = []
    e.addEventListener('beforeinput', ev => composition.push(ev.isComposing))
    __emoonDispatchKey('a', 2)
    const all = [e.selectionStart, e.selectionEnd, e.value]
    __emoonImeCommit('new')
    __emoonDispatchKey('ArrowLeft', 1)
    const left = [e.selectionStart, e.selectionEnd, e.selectionDirection]
    __emoonDispatchKey('t', 16)
    __emoonImeUpdate('T')
    __emoonImeCommit('Z')
    return [all, left, e.value, composition, events]
  })
  assert.deepEqual(actual, [[0, 5, 'alpha'], [2, 3, 'backward'], 'neZ', [false, true],
    [['a', true, false, 'KeyA', false], ['ArrowLeft', false, true, 'ArrowLeft', false],
      ['t', false, false, 'KeyT', true]]])
})

test('anonymous measurements are reused until mutation, independently of public IDs', () => {
  let full = 0
  let cached = 0
  const result = dom(() => {
    __emoonSetBodyHtml('<main><span>a</span><span>b</span></main>')
    const [a,b] = document.querySelectorAll('span')
    const x = a.getBoundingClientRect().width
    const y = b.getBoundingClientRect().width
    b.setAttribute('class', 'changed')
    return [x, y, b.getBoundingClientRect().width, a.id, b.id]
  }, { __emoonMeasureSnapshot: data => {
    const request = JSON.parse(data)
    if (request.cachedUid != null) {
      assert.ok(Number.isInteger(request.scratchRevision))
      cached++
    } else {
      assert.ok(request.html.includes(request.key))
      assert.ok(Number.isInteger(request.queryUid))
      assert.ok(Number.isInteger(request.scratchRevision))
      full++
    }
    return '[1,2,3,4]'
  } })
  assert.deepEqual(result, [3, 3, 3, '', ''])
  assert.deepEqual({ full, cached }, { full: 2, cached: 1 })
})

test('main keeps file arguments, session preloads, IPC, paths and native stacking explicit', async () => {
  const factory = await import('data:text/javascript;base64,' + Buffer.from(source('electron_module_js')).toString('base64'))
  const root = join(tmpdir(), 'test root')
  const calls = []
  const { app, session, BrowserWindow, Menu, ipcMain } = factory.createElectronModule({
    appPath: root,
    onCreateWindow: () => 87,
    onWindowRaise: id => calls.push(id),
    onLoadFile(id, file, preload, enqueue, current, args, location, frames) {
      assert.equal(current(), true)
      calls.push([id, file, args, location, frames])
    },
  })
  const ready = []
  await Promise.resolve()
  app.on('ready', () => ready.push(true))
  await app.whenReady()
  assert.deepEqual(ready, [true])
  assert.throws(() => app.setPath('userData', 'relative'))
  assert.throws(() => app.setPath('unknown', root))
  app.setPath('userData', root)
  assert.equal(app.getPath('userData'), root)
  const ses = session.defaultSession
  const filePath = join(root, 'frame.cjs')
  const id = ses.registerPreloadScript({ type: 'frame', filePath })
  assert.throws(() => ses.registerPreloadScript({ type: 'frame', id, filePath }))
  assert.throws(() => ses.registerPreloadScript({ type: 'frame', filePath: 'relative' }))
  ses.getPreloadScripts()[0].filePath = 'changed'
  const win = new BrowserWindow({ webPreferences: { additionalArguments: ['--flag'] } })
  try {
    assert.equal(BrowserWindow.fromId(87), win)
    const file = 'page #.html'
    const url = pathToFileURL(join(root, file))
    url.search = '?q=two'
    url.hash = '#route'
    await win.loadFile(file, { query: { q: 'two' }, hash: 'route' })
    assert.equal(win.webContents.getURL(), url.href)
    assert.deepEqual(calls[0], [87, file, ['--flag'], [url.href, url.pathname, url.search, url.hash], [filePath]])
    win.moveTop()
    assert.equal(calls[1], 87)
    ses.unregisterPreloadScript(id)
    assert.deepEqual(ses.getPreloadScripts(), [])
    assert.throws(() => ses.unregisterPreloadScript(id))
    const menu = Menu.buildFromTemplate([{ label: 'File', submenu: [{ id: 'nested', label: 'Open' }] }])
    assert.equal(menu.getMenuItemById('nested'), menu.items[0].submenu.items[0])
    let read
    ipcMain.once('changed', (_, value) => { read = value })
    ipcMain.emit('changed', {}, 42)
    assert.equal(read, 42)
  } finally { win.destroy() }
  assert.throws(() => win.moveTop())
})

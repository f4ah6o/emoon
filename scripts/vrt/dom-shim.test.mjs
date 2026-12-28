import test from 'node:test'
import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import {runInNewContext} from 'node:vm'

function renderer() {
  const source = readFileSync(new URL('../../electron_v2/react_dom_shim.mbt',import.meta.url),'utf8')
  const context = {}
  runInNewContext(source.split('\n').filter(line=>line.startsWith('    #|')).map(line=>line.slice(6)).join('\n'), context)
  return context
}

test('layout snapshots preserve root attributes and live sheet order without duplicating styles',()=>{
  const win = renderer(), doc = win.document
  doc.documentElement.setAttribute('lang','ja')
  doc.body.setAttribute('data-theme','dark')
  doc.body.style.setProperty('--example','16px')
  const add = text => { const el=doc.createElement('style'); el.textContent=text; doc.head.appendChild(el); return el }
  const a=add('a{}'), b=add('b{}')
  const snap=win.__emoonLayoutSnapshot()
  assert.deepEqual([...snap.styles],['a{}','b{}'])
  assert.match(snap.html,/<html lang="ja">/)
  assert.match(snap.html,/<body data-theme="dark" style="--example:16px">/)
  assert.equal(win.__emoonSerializeDocument(),'')
  a.textContent='c{}'; b.disabled=true
  assert.deepEqual([...win.__emoonLayoutSnapshot().styles],['c{}'])
  doc.head.removeChild(a)
  assert.deepEqual([...win.__emoonLayoutSnapshot().styles],[])
})

test('live styles track media, type and text replacements across viewport changes',()=>{
  const win=renderer(), doc=win.document
  win.__emoonSetBodyHtml('<html lang="ja"><head><style>initial{}</style></head><body class="base"><div id="main"></div></body></html>')
  const style=doc.createElement('style')
  style.innerHTML='a{color:red}'
  style.media='print, screen and (min-width:600px) and (prefers-color-scheme:dark)'
  doc.head.appendChild(style)
  const query=win.matchMedia(style.media)
  const snap=win.__emoonLayoutSnapshot(600,400)
  assert.match(snap.html,/<html lang="ja">/)
  assert.match(snap.html,/<body class="base">/)
  assert.deepEqual([...snap.styles],['a{color:red}'])
  assert.equal(query.matches,true)
  assert.deepEqual([...win.__emoonLayoutSnapshot(599,400).styles],[])
  assert.equal(query.matches,false)
  style.setAttribute('media','(max-height:400px)'); style.type='text/plain'
  assert.deepEqual([...win.__emoonLayoutSnapshot().styles],[])
  style.type='text/css'; style.innerHTML='b{}'
  assert.deepEqual([...win.__emoonLayoutSnapshot().styles],['b{}'])
  style.innerHTML=''
  assert.deepEqual([...win.__emoonLayoutSnapshot().styles],[])
})

test('border-box observations do not mutate author ids or loop on unchanged sizes',()=>{
  const win=renderer(), doc=win.document, el=doc.createElement('div')
  doc.body.appendChild(el)
  const widths=[]
  const observer=new win.ResizeObserver(entries=>widths.push(entries[0].borderBoxSize[0].inlineSize))
  observer.observe(el,{box:'border-box'})
  const [key]=win.__emoonLayoutSnapshot().measures
  assert.ok(key); assert.equal(el.id,'')
  for(const width of [310,310,352.6]) win.__emoonDeliverSizes([[key,5,10,width,42]])
  assert.equal(el.offsetWidth,353)
  assert.equal(el.getBoundingClientRect().bottom,52)
  assert.deepEqual(widths,[310,352.6])
  observer.disconnect()
  assert.equal(win.__emoonLayoutSnapshot().measures.length,0)
})

test('attribute value selectors distinguish portal menu items and cloned header parts',()=>{
  const {document:doc}=renderer()
  const menu=doc.createElement('div'), item=doc.createElement('button')
  menu.setAttribute('role','menu')
  item.setAttribute('role','menuitem')
  item.setAttribute('data-part','intro text')
  menu.appendChild(item)
  assert.equal(item.isConnected,false)
  doc.body.appendChild(menu)
  assert.equal(item.isConnected,true)
  assert.equal(menu.querySelector('button:not(:disabled)'),item)
  item.disabled=true
  assert.equal(menu.querySelector('button:not(:disabled)'),null)
  item.disabled=false
  assert.equal(doc.querySelector('button[role="menuitem"]'),item)
  assert.equal(item.closest("[role='menu']"),menu)
  assert.equal(doc.querySelectorAll('[role=menuitem]').length,1)
  assert.equal(item.matches('div[role=menuitem]'),false)
  assert.equal(item.matches('[missing=""]'),false)
  assert.equal(menu.cloneNode(true).querySelector('[data-part="intro text"]').getAttribute('role'),'menuitem')
  menu.remove()
  assert.equal(item.isConnected,false)
})

test('__emoonLastKeyDiag is disabled by default and records control key status when opt-in enabled',()=>{
  const win=renderer(), doc=win.document
  const editor=doc.createElement('div')
  editor.setAttribute('contenteditable','true')
  doc.body.appendChild(editor)
  editor.focus()
  win.__emoonDispatchKey('secret')
  assert.equal(win.__emoonLastKeyDiag,undefined)
  win.__emoonInputDiagEnabled=true
  win.__emoonDispatchKey('secret')
  assert.equal(win.__emoonLastKeyDiag.key,'printable')
  assert.equal(win.__emoonLastKeyDiag.targetEditable,true)
  assert.equal(win.__emoonLastKeyDiag.keydownAllowed,true)
  win.__emoonDispatchKey('Enter')
  assert.equal(win.__emoonLastKeyDiag.key,'Enter')
  assert.equal(win.__emoonLastKeyDiag.targetTag,'DIV')
  assert.equal(win.__emoonLastKeyDiag.actionHandled,true)
})


test('wheel uses stable live targets, passive listeners and cancelable bubbling', () => {
  const win = renderer(), doc = win.document
  const list = doc.createElement('div'), row = doc.createElement('article')
  list.appendChild(row)
  doc.body.appendChild(list)
  const snap = win.__emoonLayoutSnapshot(400, 300)
  assert.ok(snap.html.includes('data-crater-domid="' + row._uid + '"'))
  assert.equal(row.hasAttribute('data-crater-domid'), false)
  assert.ok(!win.__emoonSerializeDocument().includes('data-crater-domid'))
  const events = []
  const record = (ev) => {
    events.push([ev.target === row, ev.deltaX, ev.deltaY, ev.clientX, ev.clientY, ev.deltaMode])
    ev.preventDefault()
  }
  list.addEventListener('wheel', record, {passive: true})
  assert.equal(win.__emoonWheel(row._uid, 8, 10, 0, 120), true)
  list.removeEventListener('wheel', record)
  list.addEventListener('wheel', record, {passive: false})
  assert.equal(win.__emoonWheel(row._uid, 12, 3, -120, 0), false)
  assert.deepEqual(events, [[true, 0, 120, 8, 10, 0], [true, -120, 0, 12, 3, 0]])
})

test('scroll events use the clamped, committed offset and metrics of every port exactly once', () => {
  const win = renderer(), doc = win.document
  const list = doc.createElement('div')
  doc.body.appendChild(list)
  const events = []
  list.addEventListener('scroll', () => events.push([list.scrollTop, list.scrollHeight, list.clientHeight, win.scrollX]))
  win.addEventListener('scroll', () => events.push(['window', win.pageXOffset, list.scrollLeft]))
  win.__emoonLayoutSnapshot(400, 300)
  const rows = (x, y) => [[list._uid, x, y, 190, 80, 260, 100], [-1, x, 0, 400, 300, 600, 300]]
  assert.equal(win.__emoonScrollMetrics(rows(0, 0)), false)
  list.scrollTo({top: 600})
  list.scrollBy(8, 0)
  win.scrollBy({left: 8})
  const snap = win.__emoonLayoutSnapshot()
  assert.equal(snap.scrolls.length, 2)
  assert.equal(win.__emoonScrollMetrics(rows(8, 20)), true)
  assert.equal(win.__emoonScrollMetrics(rows(8, 20)), false)
  assert.deepEqual(events, [[20, 100, 80, 8], ['window', 8, 8]])
  list.scrollTop = 0
  win.__emoonLayoutSnapshot()
  assert.equal(win.__emoonScrollMetrics(rows(8, 0)), true)
  assert.deepEqual(events.at(-1), [0, 100, 80, 8])
  list.scrollLeft = 50
  doc.body.removeChild(list)
  assert.equal(win.__emoonLayoutSnapshot().scrolls.length, 0)
})

test('resize handler sees new viewport once per change', () => {
  const win = renderer()
  const frames = []
  win.addEventListener('resize', () => frames.push([win.innerWidth, win.innerHeight]))
  for (const w of [800, 800, 720, 720, 820]) win.__emoonLayoutSnapshot(w, 520)
  assert.deepEqual(frames, [[720, 520], [820, 520]])
})

test('live paragraphs keep their wrappers, measurements and event targets across layout', () => {
  const win = renderer(), doc = win.document
  const p = doc.createElement('p'), slot = doc.createElement('div')
  slot.style.display = 'contents'
  slot.textContent = 'Read more'
  p.appendChild(slot)
  doc.body.appendChild(p)
  const observed = []
  const observer = new win.ResizeObserver(([entry]) => observed.push(entry.target))
  observer.observe(p)
  const snap = win.__emoonLayoutSnapshot()
  const [, uid] = snap.html.match(/<emoon-p [^>]*data-crater-domid="p:(\d+)"[^>]*><div [^>]*>Read more<\/div><\/emoon-p>/)
  const [key] = snap.measures
  assert.ok(key)
  win.__emoonDeliverSizes([[key, 0, 30, 320, 22]])
  assert.deepEqual(observed, [p])
  assert.equal(p.getBoundingClientRect().height, 22)
  let target
  p.addEventListener('wheel', (event) => { target = event.target })
  win.__emoonWheel(Number(uid), 4, 40, 0, 120)
  assert.equal(target, p)
  assert.equal(p.localName, 'p')
  assert.equal(p.id, '')
  assert.equal(doc.querySelector('p').firstElementChild, slot)
  assert.equal(win.__emoonSerializeDocument(), p.outerHTML)
  assert.match(p.outerHTML, /^<p><div [^>]*>Read more<\/div><\/p>$/)
  assert.doesNotMatch(p.outerHTML, /emoon-p|crater-domid|emoonMeasure/)
  p.textContent = 'Plain'
  assert.match(win.__emoonLayoutSnapshot().html, /<p [^>]*>Plain<\/p>/)
})

test('author custom elements cannot forge a private paragraph id', () => {
  const win = renderer(), doc = win.document
  const custom = doc.createElement('emoon-p')
  custom.setAttribute('data-crater-domid', 'p:4')
  custom.appendChild(doc.createElement('div'))
  doc.body.appendChild(custom)
  const html = win.__emoonLayoutSnapshot().html
  assert.match(html, /<emoon-p data-crater-domid="\d+"><div /)
  assert.doesNotMatch(html, /data-crater-domid="p:/)
  assert.equal(custom.getAttribute('data-crater-domid'), 'p:4')
})

test('a live input serializes one escaped current value and no sibling text', () => {
  const win = renderer(), doc = win.document
  const input = doc.createElement('input')
  input.id = 'length'
  input.setAttribute('value', 'old')
  input.value = '3 < 4 & "5"'
  const next = doc.createElement('p')
  next.textContent = 'Next'
  doc.body.appendChild(input)
  doc.body.appendChild(next)
  const snapshot = () => win.__emoonLayoutSnapshot().html
  const html = snapshot()
  assert.match(html, /<input [^>]* value="3 &lt; 4 &amp; &quot;5&quot;"><p /)
  assert.equal(html.match(/\bvalue=/g).length, 1)
  assert.doesNotMatch(html, /<\/input>|old/)
  assert.equal(input.getAttribute('value'), 'old')
  assert.equal(input.nextSibling, next)
  input.value = ''
  assert.match(snapshot(), /value=""><p /)
  const textarea = doc.createElement('textarea')
  textarea.value = 'two\nlines'
  doc.body.appendChild(textarea)
  assert.match(snapshot(), /<textarea [^>]*>two\nlines<\/textarea>/)
})

test('hover follows the hit element and its ancestors without exposing wire attributes', () => {
  const win = renderer(), doc = win.document
  const tile = doc.createElement('button'), icon = doc.createElement('i')
  tile.id = 'tile'
  tile.appendChild(icon)
  doc.body.appendChild(tile)
  tile.setAttribute('data-emoon-hover', 'authored')
  const before = win.__emoonLayoutSnapshot(480, 320)
  assert.doesNotMatch(before.html, /data-emoon-hover/)
  assert.equal(tile.matches(':hover'), false)
  assert.equal(win.__emoonPointerAt(icon._uid, 12, 18, true), true)
  assert.equal(tile.matches('button:hover'), true)
  assert.equal(icon.matches('#tile:hover'), false)
  assert.equal(icon.closest('#tile:hover'), tile)
  assert.equal(doc.querySelector('i:hover'), icon)
  const hover = win.__emoonLayoutSnapshot()
  assert.deepEqual([...hover.pointer], [12, 18])
  assert.match(hover.html, /<button [^>]*data-emoon-hover=""/)
  assert.match(hover.html, /<i [^>]*data-emoon-hover=""/)
  assert.equal(tile.getAttribute('data-emoon-hover'), 'authored')
  assert.equal(icon.hasAttribute('data-emoon-hover'), false)
  assert.doesNotMatch(win.__emoonSerializeDocument(), /data-emoon-hover=""/)
  assert.equal(win.__emoonPointerAt(null, 510, 18, false), true)
  assert.equal(tile.matches(':hover'), false)
  assert.doesNotMatch(win.__emoonLayoutSnapshot().html, /data-emoon-hover/)
})

test('sibling transitions bubble over and out but leave the common ancestor hovered', () => {
  const win = renderer(), doc = win.document
  const parent = doc.createElement('section'), a = doc.createElement('button'), b = doc.createElement('button')
  a.id = 'first'
  b.id = 'second'
  parent.appendChild(a)
  parent.appendChild(b)
  doc.body.appendChild(parent)
  win.__emoonLayoutSnapshot(400, 300)
  const log = []
  for (const node of [parent, a, b]) {
    for (const t of ['pointerout', 'pointerleave', 'pointerover', 'pointerenter', 'mouseout', 'mouseleave', 'mouseover', 'mouseenter']) {
      node.addEventListener(t, e => {
        assert.equal(e.clientX, 32)
        assert.equal(e.clientY, 15)
        assert.equal(e.currentTarget, node)
        assert.equal(e instanceof win.PointerEvent, t.startsWith('pointer'))
        assert.equal(e instanceof win.MouseEvent, true)
        log.push([t, node.id || 'parent', e.relatedTarget?.id || '-'].join(' '))
      })
    }
  }
  assert.equal(win.__emoonPointerAt(a._uid, 32, 15, true), true)
  log.length = 0
  assert.equal(win.__emoonPointerAt(a._uid, 32, 15, false), false)
  assert.equal(win.__emoonPointerAt(b._uid, 32, 15, false), true)
  assert.deepEqual(log, ['pointer', 'mouse'].flatMap(type => [
    type + 'out first second', type + 'out parent second', type + 'leave first second',
    type + 'over second first', type + 'over parent first', type + 'enter second first',
  ]))
  b.onmouseleave = () => log.push('detached')
  parent.removeChild(b)
  win.__emoonLayoutSnapshot()
  assert.equal(win.__emoonPointerAt(a._uid, 32, 15, false), true)
  assert.equal(b.matches(':hover'), false)
  assert.equal(log.includes('detached'), false)
})

test('stationary hit tests do not synthesize motion or request redundant paints', async () => {
  const win = renderer(), doc = win.document, panel = doc.createElement('section')
  doc.body.appendChild(panel)
  win.__emoonLayoutSnapshot(400, 300)
  const moves = []
  panel.onpointermove = e => moves.push([e.pointerType, e.clientX, e.buttons, e.button])
  assert.equal(win.__emoonPointerAt(panel._uid, 3, 4, true), true)
  win.__emoonLayoutSnapshot()
  assert.equal(win.__emoonPointerAt(panel._uid, 7, 4, true), false)
  assert.equal(win.__emoonPointerAt(panel._uid, 7, 4, false), false)
  assert.deepEqual(moves, [['mouse', 3, 0, -1], ['mouse', 7, 0, -1]])
  assert.equal(win.__emoonRunTimers(), false)
  panel.onmousemove = e => { panel.style.left = e.clientX + 'px' }
  assert.equal(win.__emoonPointerAt(panel._uid, 8, 4, true), true)
  win.__emoonLayoutSnapshot()
  assert.equal(win.__emoonRunTimers(), false)
  panel.onmousemove = () => win.queueMicrotask(() => panel.setAttribute('title', 'changed'))
  assert.equal(win.__emoonPointerAt(panel._uid, 9, 4, true), false)
  await Promise.resolve()
  assert.equal(win.__emoonRunTimers(), true)
  assert.equal(win.__emoonRunTimers(), false)
})

test('a native click carries coordinates and respects cancelled pointerdown', () => {
  const win = renderer(), doc = win.document, button = doc.createElement('button')
  button.id = 'submit'
  doc.body.appendChild(button)
  win.__emoonLayoutSnapshot(480, 280)
  const log = []
  for (const name of ['pointerdown', 'mousedown', 'pointerup', 'mouseup', 'click']) {
    button.addEventListener(name, e => { log.push([e.type, e.clientX, e.clientY, e.buttons]) })
  }
  assert.equal(win.__emoonPointerClick('submit', 35, 28), true)
  assert.deepEqual(log, [
    ['pointerdown', 35, 28, 1], ['mousedown', 35, 28, 1], ['pointerup', 35, 28, 0],
    ['mouseup', 35, 28, 0], ['click', 35, 28, 0],
  ])
  log.length = 0
  button.onpointerdown = e => e.preventDefault()
  assert.equal(win.__emoonPointerClick('submit', 8, 14), true)
  assert.deepEqual(log.map(row => row[0]), ['pointerdown', 'pointerup', 'click'])
  assert.equal(win.__emoonPointerClick('missing', 8, 14), false)
})

test('reflects input type and keeps password edits out of the layout wire and outerHTML', () => {
  const win = renderer(), doc = win.document, control = doc.createElement('input')
  doc.body.appendChild(control)
  assert.equal(control.type, 'text')
  assert.equal(control.hasAttribute('type'), false)
  control.type = 'password'
  control.value = 'Example🌐'
  assert.equal(control.getAttribute('type'), 'password')
  for (const html of [win.__emoonLayoutSnapshot().html, win.__emoonSerializeLayout()]) {
    assert.match(html, /value="\*{8}"/)
    assert.doesNotMatch(html, /Example/)
  }
  assert.doesNotMatch(control.outerHTML, /Example/)
  assert.equal(control.value, 'Example🌐')
  control.setAttribute('TYPE', 'PASSWORD')
  control.setAttribute('value', 'Initial')
  assert.equal(control.type, 'password')
  assert.doesNotMatch(win.__emoonLayoutSnapshot().html, /Initial|Example/)
  control.removeAttribute('type')
  assert.equal(control.type, 'text')
  assert.match(win.__emoonLayoutSnapshot().html, /value="Example🌐"/)
})

test('desktop pointer and hover media agree with styles, including negative cases', () => {
  const win = renderer()
  win.__emoonLayoutSnapshot(660, 400)
  for (const query of ['(hover:hover)', '(any-hover)', '(any-pointer: fine)', '(pointer: fine) and (min-width: 600px)']) {
    assert.equal(win.matchMedia(query).matches, true, query)
  }
  for (const query of ['(any-hover: none)', '(pointer: coarse)', '(hover:none), (any-pointer: none)']) {
    assert.equal(win.matchMedia(query).matches, false, query)
  }
  const style = win.document.createElement('style')
  style.textContent = 'section:hover { color: red }'
  style.media = '(hover: none)'
  win.document.head.appendChild(style)
  assert.deepEqual([...win.__emoonLayoutSnapshot().styles], [])
  style.media = '(pointer: fine) and (hover: hover)'
  assert.deepEqual([...win.__emoonLayoutSnapshot().styles], [style.textContent])
})

test('clicking an anonymous layout target bubbles to its delegated handler', () => {
  const win = renderer(), doc = win.document, tile = doc.createElement('div')
  doc.body.appendChild(tile)
  win.__emoonLayoutSnapshot(480, 320)
  const targets = []
  doc.body.addEventListener('click', e => targets.push(e.target))
  assert.equal(win.__emoonPointerClick('', 32, 48, tile._uid), true)
  assert.equal(win.__emoonPointerClick('', 6, 8, -1), true)
  assert.deepEqual(targets, [tile, doc.body])
})

test('desktop pointer media is case-insensitive and simple negation fails closed for unknown syntax', () => {
  const win = renderer()
  win.__emoonLayoutSnapshot(660, 400)
  for (const query of ['(HOVER: HOVER)', 'NOT SCREEN AND (ANY-HOVER:NONE)', 'not (pointer: coarse)'])
    assert.equal(win.matchMedia(query).matches, true, query)
  for (const query of ['(POINTER: COARSE)', 'NOT (POINTER: FINE)', 'not (unknown-feature: none)', 'not ((hover:none) or (pointer:coarse))'])
    assert.equal(win.matchMedia(query).matches, false, query)
})

test('native window leave clears hover and stationary re-hit state, even inside old bounds', () => {
  const win = renderer(), doc = win.document, parent = doc.createElement('div'), child = doc.createElement('span')
  parent.appendChild(child)
  doc.body.appendChild(parent)
  win.__emoonLayoutSnapshot(400, 300)
  const events = []
  for (const type of ['pointerout', 'pointerleave', 'mouseout', 'mouseleave', 'pointermove', 'mousemove'])
    child.addEventListener(type, ev => events.push([ev.type, ev.clientX, ev.clientY, ev.relatedTarget]))
  assert.equal(win.__emoonPointerAt(child._uid, 20, 30, true), true)
  events.length = 0
  // Another window may cover the pointer while its local coordinates are
  // still inside the original window. This is a real leave, not a stale hit.
  assert.equal(win.__emoonPointerLeave(20, 30), true)
  assert.deepEqual(events, ['pointerout', 'pointerleave', 'mouseout', 'mouseleave'].map(type => [type, 20, 30, null]))
  assert.equal(child.matches(':hover'), false)
  assert.equal(parent.matches(':hover'), false)
  assert.equal(win.__emoonLayoutSnapshot(420, 320).pointer, null)
  assert.equal(win.__emoonPointerLeave(20, 30), false)
  assert.equal(events.length, 4)
  assert.equal(win.__emoonPointerAt(child._uid, 20, 30, true), true)
  assert.equal(child.matches(':hover'), true)
})

test('leave handler microtasks update DOM without reviving the stationary pointer', async () => {
  const win = renderer(), doc = win.document, child = doc.createElement('div')
  doc.body.appendChild(child)
  win.__emoonLayoutSnapshot(200, 100)
  win.__emoonPointerAt(child._uid, 8, 12, true)
  child.onpointerleave = () => win.queueMicrotask(() => { child.textContent = 'left' })
  assert.equal(win.__emoonPointerLeave(-1, 12), true)
  await Promise.resolve()
  const snap = win.__emoonLayoutSnapshot()
  assert.match(snap.html, />left</)
  assert.equal(snap.pointer, null)
  assert.equal(child.matches(':hover'), false)
})

test('native pointer fixture does not advertise readiness before its actual renderer listeners', () => {
  const win = renderer()
  const fixture = name => readFileSync(new URL('../../tests/fixtures/app-dir-pointer-leave/' + name, import.meta.url), 'utf8')
  win.__emoonSetBodyHtml(fixture('index.html'))
  const status = win.document.getElementById('status')
  assert.equal(status.textContent, 'loading')
  runInNewContext(fixture('renderer.js'), win)
  assert.equal(status.textContent, 'outside:0:0:0:0:0')
  win.__emoonLayoutSnapshot(240,200)
  const uid = win.document.getElementById('target')._uid
  assert.equal(win.__emoonPointerAt(uid,30,30,true),true)
  assert.equal(status.textContent, 'inside:1:0:1:30:30')
  win.__emoonLayoutSnapshot(240,200)
  assert.equal(win.__emoonPointerAt(uid,31,31,true),true)
  assert.equal(status.textContent, 'inside:1:0:2:31:31')
  assert.equal(win.__emoonPointerLeave(700,500),true)
  assert.equal(status.textContent, 'outside:1:1:2:700:500')
})

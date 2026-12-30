import test from 'node:test'
import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import {runInNewContext} from 'node:vm'

function renderer(bindings = {}) {
  const source = readFileSync(new URL('../../electron_v2/react_dom_shim.mbt',import.meta.url),'utf8')
  const context = {...bindings}
  runInNewContext(source.split('\n').filter(line=>line.startsWith('    #|')).map(line=>line.slice(6)).join('\n'), context)
  return context
}

test('unobserved anchors read committed rectangles without creating a temporary layout', () => {
  const requests = []
  let top = -12
  const win = renderer({__emoonMeasureSnapshot(value) {
    const query = JSON.parse(value)
    requests.push(query)
    return JSON.stringify([21, top, 67.5, 38])
  }})
  const el = win.document.createElement('button')
  win.document.body.appendChild(el)
  // Before its first committed frame the new element has a UID scratch box.
  assert.equal(el.getBoundingClientRect().width, 67.5)
  assert.equal(requests[0].queryUid, el._uid)
  assert.ok(requests[0].html)
  win.__emoonLayoutSnapshot(300, 200)
  assert.deepEqual({...el.getBoundingClientRect()},
    {x: 21, y: -12, left: 21, top: -12, right: 88.5, bottom: 26, width: 67.5, height: 38})
  top = -42
  assert.equal(el.getBoundingClientRect().bottom, -4)
  assert.equal(el.offsetWidth, 68)
  el.remove()
  assert.equal(el.getBoundingClientRect().height, 0)
  assert.deepEqual(requests.slice(1), Array(3).fill({uid: el._uid}))
  assert.equal(win.__emoonMeasureSnapshot, undefined)
})

test('clones and sources return to committed bounds after joining a live frame', () => {
  const requests = []
  const win = renderer({__emoonMeasureSnapshot(value) {
    const query = JSON.parse(value)
    requests.push(query)
    return JSON.stringify([7, 12, query.html ? 130 : 90, 24])
  }})
  const doc = win.document
  const bar = doc.createElement('header')
  const button = doc.createElement('button')
  bar.appendChild(button)
  doc.body.appendChild(bar)
  win.__emoonLayoutSnapshot(600, 200)
  const copy = bar.cloneNode(true)
  const copyButton = copy.querySelector('button')
  doc.body.appendChild(copy)
  // Temporary reads must not consume the rest of a measurement pass.
  assert.equal(copyButton.getBoundingClientRect().width, 130)
  assert.equal(button.getBoundingClientRect().width, 130)
  assert.ok(requests.every(q => q.html && q.key))
  const detached = copy.cloneNode(true)
  win.__emoonLayoutSnapshot(500, 200)
  assert.equal(button.getBoundingClientRect().width, 90)
  assert.equal(copyButton.getBoundingClientRect().width, 90)
  assert.deepEqual(requests.slice(-2), [{uid: button._uid}, {uid: copyButton._uid}])
  // A detached copy hasn't appeared in a live layout yet.
  doc.body.appendChild(detached)
  assert.equal(detached.getBoundingClientRect().width, 130)
  assert.ok(requests.at(-1).html)
})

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

test('hidden resize targets retain layout identity across order and id changes', () => {
  const win = renderer(), doc = win.document
  const first = doc.createElement('span'), second = doc.createElement('span')
  first.style.visibility = 'hidden'
  second.id = 'second'
  doc.body.appendChild(first)
  doc.body.appendChild(second)
  const observer = new win.ResizeObserver(() => {})
  observer.observe(second)
  observer.observe(first)
  let snap = win.__emoonLayoutSnapshot()
  assert.deepEqual([...snap.measureUids], [first._uid, second._uid])
  assert.equal(snap.measures[1], 'second')
  assert.match(snap.html, /visibility:\s*hidden/)
  first.id = 'first'
  second.removeAttribute('id')
  doc.body.appendChild(first)
  snap = win.__emoonLayoutSnapshot()
  assert.deepEqual([...snap.measureUids], [second._uid, first._uid])
  assert.equal(snap.measures[1], 'first')
  assert.equal(snap.measures.length, snap.measureUids.length)
})

test('a popover remounted by a pointer event waits for its own measurement', () => {
  const win = renderer(), doc = win.document
  const anchor = doc.createElement('button'), tip = doc.createElement('span')
  doc.body.appendChild(anchor)
  doc.body.appendChild(tip)
  const widths = []
  const observer = new win.ResizeObserver(([entry]) => widths.push(entry.borderBoxSize[0].inlineSize))
  observer.observe(tip)
  const [first] = win.__emoonLayoutSnapshot().measures
  win.__emoonDeliverSizes([[first, 5, 10, 62, 20]])
  observer.disconnect()
  tip.remove()
  observer.observe(anchor)
  anchor.addEventListener('pointerenter', () => {
    doc.body.appendChild(tip)
    observer.observe(tip)
  })
  const [key] = win.__emoonLayoutSnapshot().measures
  win.__emoonPointerAt(anchor._uid, 4, 4, false)
  win.__emoonDeliverSizes([[key, 0, 0, 84, 32]])
  assert.deepEqual(widths, [62, 84])
  const [, second] = win.__emoonLayoutSnapshot().measures
  win.__emoonDeliverSizes([[key, 0, 0, 84, 32], [second, 0, 36, 97, 20]])
  assert.deepEqual(widths, [62, 84, 97])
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

test('leaving a target cancels a pending preview even after a busy frame', () => {
  let now = 0
  const win = renderer({ Date: { now: () => now } })
  const button = win.document.createElement('button')
  win.document.body.appendChild(button)
  win.__emoonLayoutSnapshot(256, 100)
  const actions = []
  let preview
  button.addEventListener('pointerenter', () => {
    preview = win.setTimeout(() => actions.push('open'), 500)
  })
  button.addEventListener('pointerleave', () => {
    actions.push('leave')
    win.clearTimeout(preview)
  })
  win.__emoonPointerAt(button._uid, 12, 12, true)
  win.setTimeout(() => win.__emoonPointerAt(null, 300, 15, true), 50)
  // Both deadlines passed during layout. The earlier leave still wins.
  now = 600
  assert.equal(win.__emoonRunTimers(), true)
  assert.deepEqual(actions, ['leave'])
  assert.equal(win.__emoonRunTimers(), false)
  win.__emoonPointerAt(button._uid, 12, 12, true)
  now = 1099
  assert.equal(win.__emoonRunTimers(), false)
  now = 1100
  assert.equal(win.__emoonRunTimers(), true)
  assert.deepEqual(actions, ['leave', 'open'])
})

test('due timers respect cancellation, tie order and tasks queued by callbacks', () => {
  let now = 0
  const win = renderer({ Date: { now: () => now } })
  const seen = []
  win.setTimeout(() => {
    seen.push(1)
    win.clearInterval(interval)
    win.setTimeout(() => seen.push(4), 0)
  }, 20)
  const interval = win.setInterval(() => seen.push(2), 20)
  win.setTimeout(() => seen.push(3), 20)
  now = 40
  assert.equal(win.__emoonRunTimers(), true)
  assert.deepEqual(seen, [1, 3])
  assert.equal(win.__emoonRunTimers(), true)
  assert.deepEqual(seen, [1, 3, 4])
  now = 90
  assert.equal(win.__emoonRunTimers(), false)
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

test('resize delivery distinguishes a measuring copy from the author ID it shares', () => {
  const win = renderer(), doc = win.document
  const source = doc.createElement('section')
  source.id = 'group'
  const copy = source.cloneNode(true)
  doc.body.appendChild(source)
  doc.body.appendChild(copy)
  const seen = []
  const observer = new win.ResizeObserver(entries => {
    for (const entry of entries) {
      seen.push([entry.target === source ? 'source' : 'copy', entry.contentRect.width])
    }
  })
  observer.observe(source)
  observer.observe(copy)
  win.__emoonLayoutSnapshot(500, 400)
  const rows = [
    ['group', 10, 8, 124, 54, 120, {uid: copy._uid, content: [4, 4, 112, 42], clientHeight: 50}],
    ['group', 30, 7, 200, 98, 194, {uid: source._uid, content: [10, 8, 174, 76], clientHeight: 92}],
  ]
  assert.equal(win.__emoonDeliverSizes(rows), true)
  assert.deepEqual(seen, [['source', 174], ['copy', 112]])
  assert.equal(copy.clientHeight, 50)
  assert.equal(copy.clientWidth, 120)
  assert.equal(source.getBoundingClientRect().x, 30)
  assert.equal(copy.getBoundingClientRect().x, 10)
  assert.equal(win.__emoonDeliverSizes(rows), false)
  copy.remove()
  win.__emoonLayoutSnapshot(500, 400)
  assert.equal(win.__emoonDeliverSizes([rows[0]]), false)
  assert.equal(source.offsetWidth, 200)
})

test('resize notifications track the requested box and update the other fields silently', () => {
  const win = renderer(), doc = win.document
  const card = doc.createElement('div')
  doc.body.appendChild(card)
  const inner = [], outer = []
  const content = new win.ResizeObserver(([entry]) => inner.push(entry))
  const border = new win.ResizeObserver(([entry]) => outer.push(entry))
  content.observe(card)
  border.observe(card, { box: 'border-box' })
  const [key] = win.__emoonLayoutSnapshot().measures
  const place = (x, width, size) => win.__emoonDeliverSizes([
    [key, x, 11, width, 60, width - 4, {uid: card._uid, clientHeight: 56, content: [10, 6, size, 44]}],
  ])
  assert.equal(place(21, 180, 156), true)
  assert.equal(place(-16, 180, 156), false)
  assert.equal(card.getBoundingClientRect().left, -16)
  assert.equal(place(-16, 180, 145), true)
  assert.equal(place(-16, 186, 145), true)
  assert.deepEqual(inner.map(e => e.contentBoxSize[0].inlineSize), [156, 145])
  assert.deepEqual(outer.map(e => e.borderBoxSize[0].inlineSize), [180, 186])
  assert.deepEqual({...inner[0].contentRect}, {
    x: 10, y: 6, width: 156, height: 44, left: 10, top: 6, right: 166, bottom: 50,
  })
  assert.equal(card.clientWidth, 182)
  assert.equal(card.clientHeight, 56)
  content.observe(card, { box: 'border-box' })
  assert.equal(place(-16, 186, 145), true)
  assert.equal(inner.length, 3)
  assert.equal(outer.length, 2)
})

test('a box removed from layout reports zero and resumes on reappearance', () => {
  const win = renderer(), doc = win.document
  const target = doc.createElement('span')
  doc.body.appendChild(target)
  const sizes = []
  new win.ResizeObserver(([e]) => sizes.push(e.contentRect.width)).observe(target)
  const [key] = win.__emoonLayoutSnapshot().measures
  const full = [[key, 4, 9, 35, 17, 35, {uid: target._uid}]]
  const empty = [[key, 0, 0, 0, 0, 0, {uid: target._uid}]]
  assert.equal(win.__emoonDeliverSizes(full), true)
  assert.equal(win.__emoonDeliverSizes(empty), true)
  assert.equal(target.offsetHeight, 0)
  assert.equal(target.clientHeight, 0)
  assert.equal(win.__emoonDeliverSizes(empty), false)
  assert.equal(win.__emoonDeliverSizes(full), true)
  assert.deepEqual(sizes, [35, 0, 35])
})

test('logical observer sizes in vertical writing keep physical content rectangles', () => {
  const win = renderer(), doc = win.document
  const el = doc.createElement('aside')
  doc.body.appendChild(el)
  const results = []
  new win.ResizeObserver(([entry]) => results.push(entry)).observe(el)
  const [key] = win.__emoonLayoutSnapshot().measures
  win.__emoonDeliverSizes([
    [key, 19, 12, 110, 56, 106, {uid: el._uid, clientHeight: 52, content: [8, 6, 90, 40], vertical: true}],
  ])
  const [entry] = results
  assert.deepEqual({...entry.contentBoxSize[0]}, {inlineSize: 40, blockSize: 90})
  assert.deepEqual({...entry.borderBoxSize[0]}, {inlineSize: 56, blockSize: 110})
  assert.equal(entry.contentRect.width, 90)
  assert.equal(entry.contentRect.height, 40)
})

test('passive overflow updates scroll dimensions without firing scroll events', () => {
  const win = renderer(), doc = win.document
  const box = doc.createElement('section')
  doc.body.appendChild(box)
  new win.ResizeObserver(() => {}).observe(box)
  const [key] = win.__emoonLayoutSnapshot().measures
  win.__emoonDeliverSizes([[key, 2, 4, 228, 84, 224, {uid: box._uid, clientHeight: 80}]])
  let calls = 0
  box.addEventListener('scroll', () => ++calls)
  const sizes = () => [box.scrollWidth, box.scrollHeight, box.scrollLeft, box.scrollTop]
  assert.deepEqual(sizes(), [224, 80, 0, 0])
  const rows = [[box._uid, 0, 0, 224, 80, 348, 90]]
  assert.equal(win.__emoonScrollMetrics(rows), false)
  assert.deepEqual(sizes(), [348, 90, 0, 0])
  box.scrollTo(30, 6)
  win.__emoonLayoutSnapshot()
  assert.equal(win.__emoonScrollMetrics(rows), false)
  assert.deepEqual(sizes(), [348, 90, 0, 0])
  win.__emoonScrollMetrics([])
  assert.deepEqual(sizes(), [224, 80, 0, 0])
  assert.equal(calls, 0)
})

test('unobserved client sizes exclude the border and include a leading scrollbar in clientLeft', () => {
  const queries = []
  let width = 196
  const win = renderer({__emoonMeasureSnapshot(value) {
    queries.push(JSON.parse(value))
    return JSON.stringify([12, 40, width + 9, 72, 7, 2, width, 68])
  }})
  const el = win.document.createElement('section')
  win.document.body.appendChild(el)
  win.__emoonLayoutSnapshot(400, 300)
  assert.deepEqual([el.clientLeft, el.clientTop, el.clientWidth, el.clientHeight], [7, 2, 196, 68])
  width = 234
  assert.equal(el.scrollWidth, 234)
  assert.equal(el.scrollHeight, 68)
  assert.equal(el.offsetWidth, 243)
  assert.deepEqual(queries, Array(7).fill({uid: el._uid}))
  el.remove()
  assert.deepEqual([el.clientLeft, el.clientTop, el.clientWidth, el.clientHeight], [0, 0, 0, 0])
  assert.equal(queries.length, 7)
})

test('committed UID geometry wins over duplicate author IDs and stale observer caches', () => {
  const metrics = new Map()
  const win = renderer({
    __emoonSyncRect() { return {x:1,y:2,width:9,height:10} },
    __emoonMeasureSnapshot(value) {
      const {uid} = JSON.parse(value)
      return JSON.stringify(metrics.get(uid) ?? [0,0,0,0,0,0,0,0])
    },
  })
  const doc = win.document
  const a = doc.createElement('div'), b = doc.createElement('div')
  a.id = b.id = 'duplicate'
  doc.body.appendChild(a); doc.body.appendChild(b)
  const observer = new win.ResizeObserver(() => {})
  observer.observe(b)
  const snapshot = win.__emoonLayoutSnapshot(400,300)
  metrics.set(a._uid,[2,3,30,40,1,1,28,38])
  metrics.set(b._uid,[60,70,80,90,2,3,76,84])
  win.__emoonDeliverSizes([[snapshot.measures[0],60,70,80,90,76,{uid:b._uid,clientHeight:84}]])
  assert.equal(a.getBoundingClientRect().x,2)
  assert.equal(b.getBoundingClientRect().x,60)
  observer.unobserve(b)
  b.style.display='none'
  win.__emoonLayoutSnapshot()
  metrics.delete(b._uid)
  assert.deepEqual([b.offsetWidth,b.offsetHeight,b.clientWidth,b.clientHeight],[0,0,0,0])
  assert.equal(b.getBoundingClientRect().width,0)
  b.remove()
  assert.equal(b.getBoundingClientRect().width,0)
})

test('resize observer may mutate its box and disconnect another observer without stale callbacks', () => {
  const win = renderer(), el = win.document.createElement('section')
  win.document.body.appendChild(el)
  const seen = []
  let other
  const first = new win.ResizeObserver(([entry]) => {
    seen.push(entry.contentRect.width)
    el.style.width = '100px'
    other.disconnect()
  })
  other = new win.ResizeObserver(() => assert.fail('disconnected callback fired'))
  first.observe(el); other.observe(el)
  const [key] = win.__emoonLayoutSnapshot().measures
  const row = width => [[key,0,0,width,30,width,{uid:el._uid,clientHeight:30}]]
  assert.equal(win.__emoonDeliverSizes(row(80)),true)
  assert.equal(win.__emoonDeliverSizes(row(100)),true)
  assert.equal(win.__emoonDeliverSizes(row(100)),false)
  assert.deepEqual(seen,[80,100])
  first.disconnect()
  assert.equal(win.__emoonDeliverSizes(row(120)),false)
})

test('offset sizes use layout dimensions while the client rectangle follows transforms', () => {
  const requests = []
  const win = renderer({__emoonMeasureSnapshot(value) {
    requests.push(JSON.parse(value))
    return JSON.stringify([64, 34, 48, 116, 2, 2, 112, 44, 116, 48])
  }})
  const el = win.document.createElement('div')
  win.document.body.appendChild(el)
  win.__emoonLayoutSnapshot(500, 300)
  const box = el.getBoundingClientRect()
  assert.deepEqual([box.x, box.y, box.width, box.height], [64, 34, 48, 116])
  assert.deepEqual([el.clientWidth, el.clientHeight], [112, 44])
  assert.deepEqual([el.offsetWidth, el.offsetHeight], [116, 48])
  assert.deepEqual(requests, Array(5).fill({uid: el._uid}))
  const copy = el.cloneNode(true)
  win.document.body.appendChild(copy)
  assert.equal(copy.offsetWidth, 116)
  assert.ok(requests.at(-1).html)
  assert.equal(requests.at(-1).queryUid, copy._uid)
})

test('rotation alone does not notify a border-box ResizeObserver', () => {
  const win = renderer(), el = win.document.createElement('div'), sizes = []
  win.document.body.appendChild(el)
  const obs = new win.ResizeObserver(([entry]) => sizes.push(entry.borderBoxSize[0]))
  obs.observe(el, {box: 'border-box'})
  const [key] = win.__emoonLayoutSnapshot(500, 300).measures
  const place = (width, height, layoutWidth) => win.__emoonDeliverSizes([
    [key, 12, 15, width, height, layoutWidth - 4, {
      uid: el._uid, clientHeight: 44, layout: [layoutWidth, 48], content: [6, 6, layoutWidth - 16, 32],
    }],
  ])
  assert.equal(place(116, 48, 116), true)
  assert.equal(place(48, 116, 116), false)
  assert.equal(el.getBoundingClientRect().width, 48)
  assert.equal(el.offsetWidth, 116)
  assert.equal(el.offsetHeight, 48)
  assert.equal(place(48, 96, 96), true)
  assert.deepEqual(sizes.map(s => [s.inlineSize, s.blockSize]), [[116, 48], [96, 48]])
})

test('a pending clone reads its own client box without consuming the live layout', () => {
  const requests = []
  const win = renderer({__emoonMeasureSnapshot(value) {
    const query = JSON.parse(value)
    requests.push(query)
    return JSON.stringify(query.html
      ? [64, 34, 48, 116, 2, 2, 112, 44, 116, 48]
      : [44, 28, 48, 96, 2, 2, 92, 44, 96, 48])
  }})
  const card = win.document.createElement('div')
  card.id = 'card'
  win.document.body.appendChild(card)
  win.__emoonLayoutSnapshot(500, 300)
  const copy = card.cloneNode(true)
  assert.equal(copy.clientWidth, 0)
  assert.equal(requests.length, 0)
  win.document.body.appendChild(copy)
  assert.deepEqual([copy.clientLeft, copy.clientTop, copy.clientWidth, copy.clientHeight], [2, 2, 112, 44])
  assert.equal(requests.length, 4)
  assert.ok(requests.every(q => q.html && q.queryUid === copy._uid))
  win.__emoonLayoutSnapshot(400, 300)
  assert.equal(copy.clientWidth, 92)
  assert.deepEqual(requests.at(-1), {uid: copy._uid})
})

test('empty editable hosts stay empty for selector matching in live snapshots', () => {
  const win = renderer()
  const host = win.document.createElement('div')
  host.setAttribute('contenteditable', 'true')
  win.document.body.appendChild(host)
  const live = win.__emoonLayoutSnapshot(240, 160)
  assert.doesNotMatch(live.html, /\u200b|min-height:/)
  assert.equal(host.textContent, '')
  assert.equal(host.childNodes.length, 0)
  host.textContent = 'input'
  assert.match(win.__emoonLayoutSnapshot().html, />input<\/div>/)
  host.textContent = ''
  assert.doesNotMatch(win.__emoonLayoutSnapshot().html, /\u200b|min-height:/)
})

test('a hidden transformed clone never falls back to its duplicate author ID', () => {
  const requests = []
  const win = renderer({
    __emoonSyncRect() { return {x:99,y:99,width:99,height:99} },
    __emoonMeasureSnapshot(value) {
      const q = JSON.parse(value)
      requests.push(q)
      return JSON.stringify(q.queryUid != null
        ? [0,0,0,0,0,0,0,0,0,0]
        : [4,5,48,116,2,2,112,44,116,48])
    },
  })
  const card = win.document.createElement('div')
  card.id = 'card'
  win.document.body.appendChild(card)
  win.__emoonLayoutSnapshot(500,300)
  const copy = card.cloneNode(true)
  copy.style.display = 'none'
  win.document.body.appendChild(copy)
  assert.deepEqual([copy.getBoundingClientRect().width,copy.offsetWidth,copy.offsetHeight,copy.clientWidth,copy.clientHeight],[0,0,0,0,0])
  assert.ok(requests.every(q=>q.queryUid===copy._uid))
  copy.remove()
  win.__emoonLayoutSnapshot()
  assert.equal(card.offsetWidth,116)
})

test('private measurements preserve nested offsets and do not consume scroll delivery', () => {
  const requests = []
  const win = renderer({__emoonMeasureSnapshot(input) {
    const req = JSON.parse(input)
    requests.push(req)
    return JSON.stringify(req.html
      ? [40, 38, 76, 32, 0, 0, 76, 32, 76, 32, 164, 70, 7, 9]
      : [116, 150, 76, 32, 0, 0, 76, 32, 76, 32])
  }})
  const doc = win.document
  const panel = doc.createElement('section')
  const tile = doc.createElement('div')
  const mark = doc.createElement('span')
  tile.id = 'tile'
  tile.appendChild(mark)
  panel.appendChild(tile)
  doc.body.appendChild(panel)
  win.__emoonLayoutSnapshot(578, 348)
  win.__emoonScrollMetrics([[panel._uid, 76, 112, 236, 112, 312, 224],
    [tile._uid, 56, 22, 92, 44, 148, 66]])
  let events = 0
  tile.addEventListener('scroll', () => events++)
  const copy = tile.cloneNode(true)
  panel.appendChild(copy)
  copy.scrollTo(7, 9)
  assert.deepEqual([copy.scrollWidth, copy.scrollHeight], [164, 70])
  assert.deepEqual([copy.scrollLeft, copy.scrollTop], [7, 9])
  assert.equal(copy.getBoundingClientRect().top, 38)
  assert.ok(requests.every(req => req.queryUid === copy._uid && req.html))
  assert.deepEqual(requests.at(-1).scrolls, [[copy._uid, 7, 9]])
  assert.equal(mark.getBoundingClientRect().left, 40)
  assert.deepEqual(requests.at(-1).scrolls, [[copy._uid, 7, 9]])
  tile.scrollTo(0, 0)
  mark.getBoundingClientRect()
  assert.deepEqual(requests.at(-1).scrolls, [[copy._uid, 7, 9], [tile._uid, 0, 0]])
  copy.remove()
  assert.equal(events, 0)
  const pending = win.__emoonLayoutSnapshot()
  assert.equal(JSON.stringify(pending.scrolls), JSON.stringify([[tile._uid, 0, 0]]))
  assert.equal(win.__emoonLayoutSnapshot().scrolls.length, 0)
  const rows = [[tile._uid, 0, 0, 92, 44, 148, 66], [panel._uid, 76, 112, 236, 112, 312, 224]]
  assert.equal(win.__emoonScrollMetrics(rows), true)
  assert.equal(win.__emoonScrollMetrics(rows), false)
  assert.equal(events, 1)
  assert.equal(mark.getBoundingClientRect().top, 150)
  assert.deepEqual(requests.at(-1), {uid: mark._uid})
})

test('a pending scroll clamps synchronous reads only along its own path', () => {
  const requests = []
  const win = renderer({__emoonMeasureSnapshot(input) {
    const req = JSON.parse(input)
    requests.push(req)
    return JSON.stringify(req.html || req.cachedUid != null
      ? [-2, -14, 92, 44, 0, 0, 92, 44, 92, 44, 312, 224, 76, 112]
      : [74, 98, 236, 112, 0, 0, 236, 112, 236, 112])
  }})
  const doc = win.document
  const panel = doc.createElement('section')
  const tile = doc.createElement('div')
  const footer = doc.createElement('footer')
  panel.appendChild(tile)
  doc.body.appendChild(panel)
  doc.body.appendChild(footer)
  win.__emoonLayoutSnapshot(578, 348)
  win.__emoonScrollMetrics([[panel._uid, 0, 0, 236, 112, 312, 224]])
  panel.scrollTo(999, 999)
  assert.equal(tile.getBoundingClientRect().left, -2)
  assert.deepEqual(requests[0].scrolls, [[panel._uid, 999, 999]])
  assert.equal(requests[0].queryUid, panel._uid)
  assert.equal(requests.at(-1).cachedUid, tile._uid)
  assert.deepEqual([panel.scrollLeft, panel.scrollTop, panel.scrollWidth], [76, 112, 312])
  assert.equal(requests.at(-1).cachedUid, panel._uid)
  assert.equal(requests.filter(r => r.html).length, 1)
  assert.doesNotMatch(requests[0].html, /visibility:visible!important/)
  assert.equal(footer.getBoundingClientRect().top, 98)
  assert.deepEqual(requests.at(-1), {uid: footer._uid})
  assert.equal(panel.clientWidth, 236)
  assert.deepEqual(requests.at(-1), {uid: panel._uid})
  const pending = win.__emoonLayoutSnapshot()
  assert.equal(JSON.stringify(pending.scrolls), JSON.stringify([[panel._uid, 76, 112]]))
  win.__emoonScrollMetrics([[panel._uid, 76, 112, 236, 112, 312, 224]])
  const n = requests.length
  assert.deepEqual([panel.scrollLeft, panel.scrollTop, panel.scrollWidth, panel.scrollHeight], [76, 112, 312, 224])
  assert.equal(requests.length, n)
  tile.getBoundingClientRect()
  assert.deepEqual(requests.at(-1), {uid: tile._uid})
})

test('non-breaking spaces survive HTML decoding and layout serialization', () => {
  const win = renderer()
  const el = win.document.createElement('div')
  el.innerHTML = '<span>A</span>&nbsp;<span>B</span>'
  win.document.body.appendChild(el)
  assert.equal(el.textContent, 'A\u00a0B')
  assert.match(win.__emoonLayoutSnapshot(320, 160).html, /<\/span>\u00a0<span/)
  el.innerHTML = '&amp;nbsp;'
  assert.equal(el.textContent, '&nbsp;')
})

test('viewport offsets share clamped synchronous reads and deliver a single live scroll', () => {
  const requests = []
  let snapshot
  const win = renderer({__emoonMeasureSnapshot(input) {
    const req = JSON.parse(input)
    requests.push(req)
    if (req.html) snapshot = req
    const uid = req.cachedUid ?? req.queryUid
    assert.equal(uid, -1)
    const [_, x, y] = snapshot.scrolls.find(row => row[0] === -1) ?? [-1, 0, 0]
    return JSON.stringify([804, 628, Math.min(x, 216), Math.min(y, 276)])
  }})
  const doc = win.document
  const root = doc.scrollingElement
  const events = []
  doc.addEventListener('scroll', () => events.push(['document', win.scrollX, win.scrollY]))
  win.addEventListener('scroll', () => events.push(['window', win.pageXOffset, win.pageYOffset]))
  win.__emoonLayoutSnapshot(588, 352)
  const rows = (x, y) => [[-1, x, y, 588, 352, 804, 628]]
  win.__emoonScrollMetrics(rows(0, 0))
  assert.deepEqual([win.scrollX, root.scrollHeight, root.scrollWidth], [0, 628, 804])
  assert.equal(requests.length, 0)
  win.scrollTo(999, 999)
  assert.deepEqual([win.pageXOffset, win.scrollY, root.scrollLeft, root.scrollTop], [216, 276, 216, 276])
  assert.equal(requests.filter(r => r.html).length, 1)
  assert.doesNotMatch(snapshot.html, /<html[^>]*id="emoonMeasure/)
  assert.equal(root.scrollHeight, 628)
  assert.equal(requests.at(-1).cachedUid, -1)
  assert.equal(doc.body.scrollTop, 0)
  win.scrollBy({left: -60, top: -70})
  assert.deepEqual([win.scrollX, win.pageYOffset, root.scrollLeft, root.scrollTop], [156, 206, 156, 206])
  assert.deepEqual(events, [])
  assert.equal(JSON.stringify(win.__emoonLayoutSnapshot().scrolls), '[[-1,156,206]]')
  assert.equal(win.__emoonScrollMetrics(rows(156, 206)), true)
  assert.equal(win.__emoonScrollMetrics(rows(156, 206)), false)
  assert.deepEqual(events, [['document', 156, 206], ['window', 156, 206]])
  const n = requests.length
  assert.deepEqual([root.scrollWidth, root.scrollHeight, win.scrollY], [804, 628, 206])
  assert.equal(requests.length, n)
})

test('window aliases still follow the document scroll when a host has no synchronous bridge', () => {
  const win = renderer()
  const root = win.document.documentElement
  win.__emoonLayoutSnapshot(160, 120)
  root.scrollTop = 200
  root.scrollLeft = 33
  assert.deepEqual([win.scrollX, win.pageYOffset], [33, 200])
  win.__emoonLayoutSnapshot()
  win.__emoonScrollMetrics([[-1, 12, 80, 160, 120, 172, 200]])
  assert.deepEqual([win.pageXOffset, win.scrollY], [12, 80])
  win.__emoonScrollMetrics([])
  assert.deepEqual([win.scrollX, win.pageYOffset], [0, 0])
})

test('scroll writes clamp before growth even without an intervening getter', () => {
  const requests = []
  let extent = 196
  let snapshot
  const win = renderer({__emoonMeasureSnapshot(input) {
    const q = JSON.parse(input)
    requests.push(q)
    if (q.html) snapshot = q
    const uid = q.cachedUid ?? q.queryUid
    const y = snapshot.scrolls.find(row => row[0] === uid)?.[2] ?? 0
    const top = Math.min(y, extent - 82)
    return JSON.stringify(uid === -1 ? [632, extent + 302, 0, top]
      : [0, 0, 170, 82, 0, 0, 170, 82, 170, 82, 170, extent, 0, top])
  }})
  const doc = win.document
  const panel = doc.createElement('section')
  const plate = doc.createElement('main')
  panel.appendChild(plate)
  doc.body.appendChild(panel)
  win.__emoonLayoutSnapshot(632, 384)
  win.__emoonScrollMetrics([[panel._uid, 0, 0, 170, 82, 170, 196], [-1, 0, 0, 632, 384, 632, 498]])
  panel.scrollTop = 999
  win.scrollTo(0, 999)
  extent = 266
  plate.className = 'tall'
  assert.deepEqual([panel.scrollTop, win.scrollY], [114, 114])
  assert.deepEqual([panel.scrollHeight, doc.scrollingElement.scrollHeight], [266, 568])
  assert.equal(JSON.stringify(win.__emoonLayoutSnapshot().scrolls),
    JSON.stringify([[panel._uid, 0, 114], [-1, 0, 114]]))
  assert.equal(requests.filter(q => q.html).length, 3)
})

test('reading a reduced scroll range fixes the position before the content grows again', () => {
  let extent = 196
  let snapshot
  const win = renderer({__emoonMeasureSnapshot(input) {
    const q = JSON.parse(input)
    if (q.html) snapshot = q
    const y = snapshot.scrolls[0]?.[2] ?? 114
    return JSON.stringify([0, 0, 170, 82, 0, 0, 170, 82, 170, 82, 170, extent, 0, Math.min(y, extent - 82)])
  }})
  const panel = win.document.createElement('section')
  win.document.body.appendChild(panel)
  win.__emoonLayoutSnapshot(632, 384)
  const rows = (y, h) => [[panel._uid, 0, y, 170, 82, 170, h]]
  win.__emoonScrollMetrics(rows(114, 196))
  const delivered = []
  panel.addEventListener('scroll', () => delivered.push(panel.scrollTop))
  extent = 116
  panel.className = 'short'
  assert.equal(panel.scrollHeight, 116)
  assert.equal(panel.scrollTop, 34)
  extent = 266
  panel.className = 'tall'
  assert.equal(panel.scrollTop, 34)
  assert.deepEqual(delivered, [])
  assert.equal(JSON.stringify(win.__emoonLayoutSnapshot().scrolls), JSON.stringify([[panel._uid, 0, 34]]))
  win.__emoonScrollMetrics(rows(34, 266))
  win.__emoonScrollMetrics(rows(34, 266))
  assert.deepEqual(delivered, [34])
})

test('detached elements ignore scroll writes and do not reapply them when connected', () => {
  const win = renderer()
  const panel = win.document.createElement('section')
  panel.scrollTo(20, 30)
  assert.deepEqual([panel.scrollLeft, panel.scrollTop], [0, 0])
  win.document.body.appendChild(panel)
  assert.equal(win.__emoonLayoutSnapshot(632, 384).scrolls.length, 0)
})

test('a pending clone reuses one complete measurement until its inputs change', () => {
  const requests = []
  let top = 28
  const win = renderer({__emoonMeasureSnapshot(input) {
    const req = JSON.parse(input)
    requests.push(req)
    const visible = req.html?.includes('visibility:visible!important')
    if (!visible) return JSON.stringify([4,6,40,24,1,1,38,22,40,24])
    const w = req.html.includes('width:80px') ? 80 : 64
    return JSON.stringify([7,top,w,36,2,2,w-4,32,w,36,96,52,0,0])
  }})
  const {body} = win.document
  const card = win.document.createElement('section')
  card.id = 'same'
  body.appendChild(card)
  win.__emoonLayoutSnapshot(400, 200)
  const copy = card.cloneNode(true)
  copy.style.visibility = 'hidden'
  body.appendChild(copy)
  const read = el => [
    el.getBoundingClientRect().top, el.offsetWidth, el.offsetHeight, el.clientLeft,
    el.clientTop, el.clientWidth, el.clientHeight, el.scrollWidth, el.scrollHeight,
  ]
  assert.deepEqual(read(copy), [28,64,36,2,2,60,32,96,52])
  assert.equal(requests.length, 1)
  assert.equal(requests[0].queryUid, copy._uid)
  assert.ok(!('scratchRevision' in requests[0]))
  copy.style.width = '80px'
  assert.deepEqual(read(copy), [28,80,36,2,2,76,32,96,52])
  assert.equal(requests.length, 2)
  // A native scroll can change the visible rectangle without a JS mutation.
  top = 8
  win.__emoonScrollMetrics([[-1, 0, 20, 400, 200, 400, 340]])
  assert.deepEqual(read(copy), [8,80,36,2,2,76,32,96,52])
  assert.equal(requests.length, 3)
  assert.equal(card.offsetHeight, 36)
  assert.equal(requests.at(-1).queryUid, card._uid)
  top = 6
  win.__emoonLayoutSnapshot()
  assert.equal(copy.getBoundingClientRect().top, 6)
  assert.deepEqual(requests.at(-1), {uid: copy._uid})
  copy.remove()
  assert.deepEqual(read(copy), [0,0,0,0,0,0,0,0,0])
})

test('changing a child measures the new content extent before its first scroll range is published', () => {
  const requests = []
  const win = renderer({__emoonMeasureSnapshot(input) {
    const q = JSON.parse(input)
    requests.push(q)
    const uid = q.cachedUid ?? q.queryUid
    if (uid === panel._uid) return JSON.stringify([0, 0, 124, 72, 2, 2, 120, 68, 124, 72, 198, 130, 0, 0])
    const w = uid === child._uid ? 198 : 92
    return JSON.stringify([2, 2, w, 32, 0, 0, w, 32, w, 32, w, 32, 0, 0])
  }})
  const doc = win.document
  const panel = doc.createElement('section')
  const child = doc.createElement('article')
  const other = doc.createElement('footer')
  panel.appendChild(child)
  doc.body.append(panel, other)
  win.__emoonLayoutSnapshot(604, 382)
  win.__emoonScrollMetrics([])
  child.style.width = '198px'
  assert.deepEqual([panel.scrollWidth, panel.scrollHeight], [198, 130])
  assert.equal(child.getBoundingClientRect().width, 198)
  assert.equal(child.offsetWidth, 198)
  assert.equal(child.clientWidth, 198)
  assert.equal(requests.filter(q => q.html).length, 1)
  assert.doesNotMatch(requests[0].html, /visibility:visible!important/)
  assert.equal(requests.at(-1).cachedUid, child._uid)
  assert.equal(other.getBoundingClientRect().width, 92)
  assert.deepEqual(requests.at(-1), {uid: other._uid})
  assert.equal(win.__emoonNeedsLayout(), true)
  assert.equal(win.__emoonLayoutSnapshot().scrolls.length, 0)
  assert.equal(win.__emoonNeedsLayout(), false)
  child.getBoundingClientRect()
  assert.deepEqual(requests.at(-1), {uid: child._uid})
})

test('changes to a connected container invalidate its descendants and reuse each new measurement', () => {
  const requests = []
  const win = renderer({__emoonMeasureSnapshot(input) {
    const q = JSON.parse(input)
    requests.push(q)
    const w = q.html || q.cachedUid != null ? 96 : 120
    return JSON.stringify([0, 0, w, 48, 0, 0, w, 48, w, 48, w, 48, 0, 0])
  }})
  const doc = win.document
  const panel = doc.createElement('section')
  const child = doc.createElement('article')
  const aside = doc.createElement('aside')
  panel.appendChild(child)
  doc.body.appendChild(panel)
  for (const mutate of [
    () => panel.style.setProperty('width', '96px'),
    () => panel.style.removeProperty('width'),
    () => { panel.style.cssText = 'height:48px' },
    () => { panel.className = 'small' },
    () => panel.removeAttribute('class'),
    () => panel.toggleAttribute('data-expanded'),
    () => panel.removeAttribute('data-expanded'),
    () => panel.appendChild(aside),
    () => aside.remove(),
    () => panel.insertBefore(aside, child),
    () => { child.textContent = 'wide' },
    () => { child.firstChild.nodeValue = 'narrow' },
    () => { child.innerHTML = '' },
  ]) {
    win.__emoonLayoutSnapshot(604, 382)
    win.__emoonScrollMetrics([])
    requests.length = 0
    mutate()
    assert.equal(child.getBoundingClientRect().width, 96, String(mutate))
    assert.equal(panel.offsetWidth, 96)
    assert.equal(panel.clientWidth, 96)
    assert.equal(panel.scrollWidth, 96)
    assert.equal(requests.filter(q => q.html).length, 1)
    assert.equal(requests.at(-1).cachedUid, panel._uid)
  }
})

test('anonymous layout IDs avoid author collisions with a single document scan', () => {
  const win = renderer()
  const doc = win.document
  const meta = doc.createElement('meta')
  meta.id = 'emoonHit1'
  doc.head.appendChild(meta)
  let reads = 0
  Object.defineProperty(meta, 'id', {get() { reads++; return this.getAttribute('id') }})
  const observed = doc.createElement('article')
  doc.body.appendChild(observed)
  const prefix = 'emoonMeasure' + observed._uid
  new win.ResizeObserver(() => {}).observe(observed)
  const buttons = Array.from({length: 64}, () => doc.createElement('button'))
  doc.body.append(...buttons)
  const reserve = id => {
    const el = doc.createElement('div')
    el.id = id
    doc.body.appendChild(el)
    return el
  }
  reserve(prefix)
  reserve(prefix + '_')
  const later = reserve('emoonHit3')
  const first = win.__emoonLayoutSnapshot(320, 180)
  assert.equal(reads, 1)
  assert.deepEqual([...first.measures], [prefix + '__'])
  assert.equal(win.__emoonHitTarget(prefix + '__'), observed)
  assert.equal(win.__emoonHitTarget('emoonHit2'), buttons[0])
  assert.equal(win.__emoonHitTarget('emoonHit4'), buttons[1])
  assert.equal(win.__emoonHitTarget('emoonHit3'), later)
  assert.ok(buttons.every(b => b.id === ''))
  assert.equal(observed.id, '')
  later.remove()
  reads = 0
  const next = win.__emoonLayoutSnapshot()
  assert.equal(reads, 1)
  assert.match(next.html, /<button id="emoonHit3"/)
  assert.equal(win.__emoonHitTarget('emoonHit3'), buttons[1])
  meta.remove()
  assert.match(win.__emoonSerializeLayout(), /<button id="emoonHit1"/)
  assert.equal(win.__emoonHitTarget('emoonHit1'), buttons[0])
})

test('relative selector fixture starts and publishes one live sheet across all actual DOM transitions', () => {
  const win=renderer(), doc=win.document
  const html=readFileSync(new URL('../pair/examples/cp52-has-cache-app/index.html',import.meta.url),'utf8')
  const initial='#part:has(.expanded,[data-notice]){height:170px;background:#76ba96}#part:has(~[data-alert],~[data-row]>*){width:180px}'
  const rewritten=initial.replace('.expanded,[data-notice]','.other,[data-missing]')
  win.__emoonSetBodyHtml(html)
  assert.equal(doc.getElementById('status').textContent,'Starting')
  const script=/<script>([\s\S]*?)<\/script>/.exec(html)[1]
  runInNewContext(script,win)
  // The stylesheet must be live rather than an initial host sheet; a
  // duplicate static relative rule would mask removal of its predicate.
  assert.ok(!/<style\b[^>]*>[\s\S]*?:has\(/i.test(html.split('<script>')[0]))
  const rules=doc.getElementById('rules')
  assert.ok(rules)
  assert.equal(rules.parentNode,doc.head)
  const part=doc.getElementById('part'),row=doc.getElementById('row'),next=doc.getElementById('next')
  const states=[
    ['Expanded',initial,'.expanded',false,1],
    ['Folded',initial,'.folded',false,0],
    ['Notice',initial,'[data-notice]',true,0],
    ['Rules changed',rewritten,'[data-notice]',true,0],
    ['Other',rewritten,'.other',true,0],
    ['Restored',initial,'.expanded',false,1],
  ]
  for (const [i,[label,css,selector,alert,children]] of states.entries()) {
    if (i) next.dispatchEvent(new win.MouseEvent('click',{bubbles:true}))
    assert.equal(doc.getElementById('status').textContent,label)
    assert.ok(part.querySelector(selector),label+' current descendant')
    assert.equal(row.hasAttribute('data-alert'),alert,label+' current sibling attr')
    assert.equal(row.children.length,children,label+' current sibling wildcard child')
    assert.equal(doc.getElementById('rules'),rules,'same connected stylesheet')
    assert.deepEqual([...win.__emoonLayoutSnapshot(320,230).styles],[css],label+' only current live sheet')
  }
})

test('CP55 relative fixture publishes direct/adjacent and negative DOM transitions', () => {
  const win=renderer(), doc=win.document
  const html=readFileSync(new URL('../pair/examples/cp55-relative-selectors-app/index.html',import.meta.url),'utf8')
  win.__emoonSetBodyHtml(html)
  assert.equal(doc.getElementById('status').textContent,'Starting')
  runInNewContext(/<script>([\s\S]*?)<\/script>/.exec(html)[1],win)
  const part=doc.getElementById('part'),mix=doc.getElementById('mix')
  const first=doc.getElementById('first'),later=doc.getElementById('later')
  const mf=doc.getElementById('mixFirst'),ml=doc.getElementById('mixLater')
  const next=doc.getElementById('next')
  const labels=['Direct and adjacent','Nested and nonadjacent miss','Direct and adjacent arm','Adjacent and descendant arm','Following element arm','Text-only miss','Stale markers miss','Restored']
  for(const [i,label] of labels.entries()){
    if(i)next.dispatchEvent(new win.MouseEvent('click',{bubbles:true}))
    assert.equal(doc.getElementById('status').textContent,label)
    assert.equal(part.children[0]?.className==='expanded',[0,2,7].includes(i),label+' direct child')
    assert.equal(Boolean(part.querySelector('.expanded')),[0,1,2,7].includes(i),label+' descendant')
    assert.equal(first.hasAttribute('data-alert'),[0,3,7].includes(i),label+' adjacent')
    assert.equal(later.hasAttribute('data-alert'),i===1,label+' nonadjacent')
    assert.equal(mix.children[0]?.className==='a',[0,7].includes(i),label+' mixed direct')
    assert.equal(Boolean(mix.querySelector('.a')),[0,1,7].includes(i),label+' mixed descendant negative')
    assert.equal(mf.className==='b',i===2,label+' mixed adjacent')
    assert.equal(ml.className==='b',i===1,label+' mixed nonadjacent')
    assert.equal(Boolean(mix.querySelector('.c')),i===3,label+' mixed descendant')
    assert.equal(ml.hasAttribute('data-slot'),[4,5].includes(i),label+' mixed following')
    assert.equal(ml.children.length,i===4?1:0,label+' wildcard element vs text')
    const snap=win.__emoonLayoutSnapshot(320,230)
    for(let n=0;n<3;n++){
      const marker='data-emoon-has-'+n
      assert.equal(part.hasAttribute(marker),i===6,label+' collision input')
      assert.equal(mix.hasAttribute(marker),i===6,label+' collision input')
      assert.equal(snap.html.includes(marker),i===6,label+' collision reaches native parser')
    }
  }
})

test('CP56 fractional SVG fixture keeps author SVG nodes through class mutation', () => {
  const win=renderer(),doc=win.document
  const html=readFileSync(new URL('../pair/examples/cp56-fractional-svg-app/index.html',import.meta.url),'utf8')
  win.__emoonSetBodyHtml(html)
  assert.equal(doc.getElementById('status').textContent,'Starting')
  runInNewContext(/<script>([\s\S]*?)<\/script>/.exec(html)[1],win)
  const glyph=doc.getElementById('glyph'),ghost=doc.getElementById('ghost')
  for(const [i,width] of [320,320,440,440,320].entries()){
    if(i===1||i===3)doc.getElementById('toggle').dispatchEvent(new win.MouseEvent('click',{bubbles:true}))
    const shifted=i===1||i===2
    assert.equal(doc.body.className,shifted?'shift':'')
    assert.equal(doc.getElementById('status').textContent,shifted?'Shifted':'Original')
    assert.equal(doc.getElementById('glyph'),glyph)
    assert.equal(doc.getElementById('ghost'),ghost)
    const snap=win.__emoonLayoutSnapshot(width,230)
    assert.match(snap.html,/<svg[^>]*id="glyph"[^>]*>/i)
    assert.match(snap.html,/<svg[^>]*id="ghost"[^>]*>/i)
  }
})

test('CP58 image fixture keeps local asset identity and switches inline viewport mode', () => {
  const win=renderer(),doc=win.document
  const html=readFileSync(new URL('../pair/examples/cp58-image-sizing-app/index.html',import.meta.url),'utf8')
  win.__emoonSetBodyHtml(html)
  assert.equal(doc.getElementById('status').textContent,'Starting')
  runInNewContext(/<script>([\s\S]*?)<\/script>/.exec(html)[1],win)
  const ids=['both','auto','fixed','percent','intrinsic','wide','tall']
  const imgs=ids.map(id=>doc.getElementById(id)),meet=doc.getElementById('meet')
  for(const [i,width] of [360,360,440,440,360].entries()){
    if(i===1||i===3)doc.getElementById('toggle').dispatchEvent(new win.MouseEvent('click',{bubbles:true}))
    const changed=i===1||i===2
    assert.equal(doc.getElementById('status').textContent,changed?'Stretch':'Meet')
    assert.equal(doc.getElementById('meet'),meet)
    assert.equal(meet.getAttribute('preserveAspectRatio'),changed?'none':'xMidYMid meet')
    const snap=win.__emoonLayoutSnapshot(width,250)
    for(const [j,id] of ids.entries()){
      assert.equal(doc.getElementById(id),imgs[j])
      assert.equal(imgs[j].getAttribute('src'),'tile.svg')
      assert.match(snap.html,new RegExp('<img[^>]*id="'+id+'"[^>]*>','i'))
    }
    assert.match(snap.html,new RegExp('<svg[^>]*id="meet"[^>]*preserveaspectratio="'+(changed?'none':'xMidYMid meet')+'"','i'))
  }
})

test('CP61 logical SVG fixture preserves inline/replaced identity and mask attributes', () => {
  const win=renderer(),doc=win.document
  const html=readFileSync(new URL('../pair/examples/cp61-svg-viewport-app/index.html',import.meta.url),'utf8')
  win.__emoonSetBodyHtml(html)
  assert.equal(doc.getElementById('status').textContent,'Starting')
  runInNewContext(/<script>([\s\S]*?)<\/script>/.exec(html)[1],win)
  const inline=doc.getElementById('inline'),replaced=doc.getElementById('replaced'),masked=doc.getElementById('masked')
  for(let i=0;i<3;i++){
    if(i)doc.getElementById('toggle').dispatchEvent(new win.MouseEvent('click',{bubbles:true}))
    assert.equal(doc.body.className,i===1?'changed':'')
    assert.equal(doc.getElementById('status').textContent,i===1?'Three quarters':'Half')
    assert.equal(doc.getElementById('inline'),inline)
    assert.equal(doc.getElementById('replaced'),replaced)
    assert.equal(doc.getElementById('masked'),masked)
    assert.equal(replaced.getAttribute('src'),'tile.svg')
    const snap=win.__emoonLayoutSnapshot(320,230)
    assert.match(snap.html,/<mask[^>]*maskunits="userSpaceOnUse"[^>]*maskcontentunits="userSpaceOnUse"/i)
    assert.match(snap.html,/<svg[^>]*id="masked"[^>]*preserveaspectratio="xMaxYMid meet"/i)
  }
})

test('CP65 backdrop fixture retains all 640 marks and toggles mixed/closed backing', () => {
  const win=renderer(),doc=win.document
  const html=readFileSync(new URL('../pair/examples/cp65-backdrop-ink-app/index.html',import.meta.url),'utf8')
  win.__emoonSetBodyHtml(html)
  assert.equal(doc.getElementById('status').textContent,'Starting')
  runInNewContext(/<script>([\s\S]*?)<\/script>/.exec(html)[1],win)
  const direct=doc.getElementById('direct'),nested=doc.getElementById('nested'),backing=doc.getElementById('backing')
  for(let i=0;i<4;i++){
    if(i)doc.getElementById('toggle').dispatchEvent(new win.MouseEvent('click',{bubbles:true}))
    assert.equal(doc.body.className,['','mixed','closed',''][i])
    assert.equal(doc.getElementById('status').textContent,['Clear','Mixed','Closed','Restored'][i])
    assert.equal(doc.getElementById('direct'),direct)
    assert.equal(doc.getElementById('nested'),nested)
    assert.equal(doc.getElementById('backing'),backing)
    assert.equal(doc.querySelectorAll('i').length,640)
    const snap=win.__emoonLayoutSnapshot(540,280)
    assert.equal((snap.html.match(/<i(?:\s|>)/g)||[]).length,640)
    assert.match(snap.html,/<div[^>]*id="closedChild"[^>]*>/i)
  }
})

test('a size subscription on a settled target requests its initial frame without changing the DOM', () => {
  const win = renderer(), doc = win.document, panel = doc.createElement('section')
  doc.body.appendChild(panel)
  win.__emoonLayoutSnapshot(400, 300)
  const seen = []
  const observer = new win.ResizeObserver(([entry]) => seen.push(entry.contentRect.width))
  const deliver = () => {
    const snap = win.__emoonLayoutSnapshot()
    assert.deepEqual([...snap.measureUids], [panel._uid])
    win.__emoonDeliverSizes([[snap.measures[0], 0, 0, 120, 30, 110]])
    assert.equal(win.__emoonNeedsLayout(), false)
    assert.equal(win.__emoonRunTimers(), false)
  }
  assert.equal(win.__emoonNeedsLayout(), false)
  observer.observe(panel)
  assert.equal(win.__emoonNeedsLayout(), true)
  assert.equal(win.__emoonRunTimers(), true)
  deliver()
  observer.observe(panel, {box: 'content-box'})
  assert.equal(win.__emoonRunTimers(), false)
  observer.observe(panel, {box: 'border-box'})
  assert.equal(win.__emoonNeedsLayout(), true)
  deliver()
  assert.deepEqual(seen, [110, 110])
})

test('motion inside the same target can start observing synchronously or in a microtask', async () => {
  const win = renderer(), doc = win.document
  const pad = doc.createElement('div'), a = doc.createElement('article'), b = doc.createElement('aside')
  doc.body.append(pad, a, b)
  win.__emoonLayoutSnapshot(400, 300)
  win.__emoonPointerAt(pad._uid, 12, 10, true)
  win.__emoonLayoutSnapshot()
  const seen = []
  const observer = new win.ResizeObserver(entries => seen.push(...entries.map(entry => entry.target)))
  pad.onmousemove = () => observer.observe(a)
  assert.equal(win.__emoonPointerAt(pad._uid, 30, 10, true), true)
  let snap = win.__emoonLayoutSnapshot()
  win.__emoonDeliverSizes([[snap.measures[0], 0, 0, 90, 22]])
  assert.equal(win.__emoonPointerAt(pad._uid, 40, 10, true), false)
  assert.equal(win.__emoonRunTimers(), false)
  pad.onmousemove = () => win.queueMicrotask(() => observer.observe(b))
  assert.equal(win.__emoonPointerAt(pad._uid, 55, 10, true), false)
  await Promise.resolve()
  assert.equal(win.__emoonRunTimers(), true)
  snap = win.__emoonLayoutSnapshot()
  win.__emoonDeliverSizes([[snap.measures[0], 0, 0, 90, 22], [snap.measures[1], 0, 30, 50, 35]])
  assert.deepEqual(seen, [a, b])
  assert.equal(win.__emoonRunTimers(), false)
})

test("private reads and cancelled size subscriptions do not consume another observer's initial frame", () => {
  let reads = 0
  const win = renderer({__emoonMeasureSnapshot() {
    reads++
    return JSON.stringify([0, 0, 64, 30])
  }})
  const doc = win.document, panel = doc.createElement('div'), spare = doc.createElement('div')
  doc.body.appendChild(panel)
  win.__emoonLayoutSnapshot(400, 300)
  const a = new win.ResizeObserver(() => {}), b = new win.ResizeObserver(() => {})
  a.observe(spare)
  assert.equal(win.__emoonNeedsLayout(), false)
  a.observe(panel)
  a.unobserve(panel)
  assert.equal(win.__emoonRunTimers(), false)
  a.observe(panel)
  b.observe(panel)
  b.disconnect()
  assert.equal(win.__emoonNeedsLayout(), true)
  const clone = panel.cloneNode()
  doc.body.appendChild(clone)
  win.__emoonLayoutSnapshot()
  a.disconnect()
  a.observe(clone)
  assert.equal(clone.getBoundingClientRect().width, 64)
  assert.equal(reads, 1)
  assert.equal(win.__emoonNeedsLayout(), true)
  assert.equal(win.__emoonRunTimers(), true)
  a.disconnect()
  assert.equal(win.__emoonRunTimers(), false)
  assert.equal(win.__emoonNeedsLayout(), false)
})

test('CP66 authored fixture uses same-target motion, a chained subscription and a microtask without changing the DOM', async () => {
  const win=renderer(),doc=win.document
  const html=readFileSync(new URL('../pair/examples/cp66-resize-observer-app/index.html',import.meta.url),'utf8')
  win.__emoonSetBodyHtml(html)
  runInNewContext(/<script>([\s\S]*?)<\/script>/.exec(html)[1],win)
  const pad=doc.getElementById('pad'),status=doc.getElementById('status')
  const a=doc.getElementById('a'),b=doc.getElementById('b'),c=doc.getElementById('c')
  const byUid=new Map([[a._uid,[20,90,120,40]],[b._uid,[160,90,90,40]],[c._uid,[270,90,80,40]]])
  const deliver=()=>{
    const snap=win.__emoonLayoutSnapshot(420,220)
    const rows=snap.measureUids.flatMap((uid,i)=>{
      const rect=byUid.get(uid)
      if(!rect)return []
      const [x,y,w,h]=rect
      return [[snap.measures[i],x,y,w,h,w-4,{uid,layout:[w,h],content:[5,5,w-10,h-10],clientHeight:h-4}]]
    })
    return win.__emoonDeliverSizes(rows)
  }
  assert.equal(status.textContent,'Ready')
  deliver()
  assert.equal(win.__emoonPointerAt(pad._uid,40,40,true),true)
  assert.equal(status.textContent,'Armed')
  deliver()
  assert.equal(win.__emoonNeedsLayout(),false)
  assert.equal(win.__emoonPointerAt(pad._uid,80,40,true),true)
  assert.equal(status.textContent,'Armed')
  assert.equal(deliver(),true)
  assert.equal(status.textContent,'Armed')
  assert.equal(win.__emoonNeedsLayout(),true,'chained observation survives first delivery')
  assert.equal(deliver(),true)
  assert.equal(status.textContent,'Sync chain 2')
  deliver()
  assert.equal(win.__emoonRunTimers(),false)
  assert.equal(win.__emoonPointerAt(pad._uid,120,40,true),false)
  await Promise.resolve()
  assert.equal(win.__emoonRunTimers(),true)
  assert.equal(deliver(),true)
  assert.equal(status.textContent,'Async 3')
  deliver()
  assert.equal(win.__emoonPointerAt(pad._uid,160,40,true),false)
  await new Promise(resolve=>setTimeout(resolve,75))
  assert.equal(win.__emoonRunTimers(),true)
  assert.equal(status.textContent,'Still 3')
  deliver()
  assert.equal(win.__emoonPointerAt(pad._uid,200,40,true),true)
  assert.equal(deliver(),true)
  assert.equal(status.textContent,'Border 4')
  deliver()
  assert.equal(win.__emoonRunTimers(),false)
})

test('resize listeners read the new viewport layout before the live frame is published', () => {
  const requests = [], frames = []
  let committed = 280
  const win = renderer({__emoonMeasureSnapshot(input) {
    const q = JSON.parse(input)
    requests.push(q)
    const fresh = q.html || q.cachedUid != null
    const w = fresh ? (win.innerWidth < 550 ? 188 : 280) : committed
    const child = (q.queryUid ?? q.cachedUid ?? q.uid) === tile._uid
    const size = child ? (w === 188 ? 320 : 260) : w
    return JSON.stringify([20,14,size,80,0,0,size,80,size,80,
      child ? size : Math.max(size, w === 188 ? 320 : 260),80,0,0])
  }})
  const doc = win.document
  const panel = doc.createElement('section'), tile = doc.createElement('div')
  panel.appendChild(tile)
  doc.body.appendChild(panel)
  win.addEventListener('resize', () => {
    frames.push([panel.clientWidth, tile.getBoundingClientRect().width,
      tile.offsetWidth, panel.scrollWidth])
  })
  win.__emoonLayoutSnapshot(660, 400)
  win.__emoonScrollMetrics([])
  for (const [width, expected] of [[518,188],[660,280]]) {
    requests.length = 0
    const frame = win.__emoonLayoutSnapshot(width, 400)
    assert.equal(requests.filter(q => q.html).length, 1)
    assert.equal(requests[0].queryUid, panel._uid)
    assert.doesNotMatch(requests[0].html, /visibility:visible!important/)
    assert.equal(requests[1].cachedUid, tile._uid)
    assert.equal(frame.scrolls.length, 0)
    committed = expected
    assert.equal(panel.clientWidth, expected)
    assert.deepEqual(requests.at(-1), {uid:panel._uid})
    assert.equal(win.__emoonNeedsLayout(), false)
    win.__emoonLayoutSnapshot(width, 400)
  }
  assert.deepEqual(frames, [[188,320,320,320],[280,260,260,280]])
})

test('a text node edits its own data through textContent without growing child nodes', () => {
  const win = renderer(), doc = win.document
  const box = doc.createElement('div')
  const text = doc.createTextNode('original')
  box.appendChild(text)
  doc.body.appendChild(box)
  win.__emoonLayoutSnapshot(400, 220)
  text.textContent = 'x & y'
  assert.equal(text.data, 'x & y')
  assert.equal(text.nodeValue, text.data)
  assert.equal(text.textContent, text.data)
  assert.equal(box.textContent, text.data)
  assert.equal(text.childNodes.length, 0)
  assert.equal(win.__emoonNeedsLayout(), true)
  assert.match(win.__emoonLayoutSnapshot().html, />x &amp; y<\/div>/)
  const copy = text.cloneNode()
  for (const key of ['data','nodeValue','textContent']) {
    text[key] = 'large'
    assert.equal(box.textContent, 'large')
    text[key] = null
    assert.equal(text.data, '')
    assert.equal(box.firstChild, text)
    assert.equal(text.childNodes.length, 0)
    assert.equal(copy.data, 'x & y')
  }
  assert.equal(new win.Text().length, 0)
  text.data = 'A\u{1F642}'
  assert.equal(text.length, 3)
  win.__emoonLayoutSnapshot()
  text.nodeValue = text.data
  assert.equal(win.__emoonNeedsLayout(), false)
})

test('editing data reclamps a scrolling copy before the live layout and notifies once', () => {
  const requests = [], events = []
  const win = renderer({__emoonMeasureSnapshot(input) {
    const q = JSON.parse(input)
    requests.push(q)
    const height = q.html?.includes('short') ? 88 : 180
    const y = Math.min(120, height - 60)
    return JSON.stringify([0,0,100,60,0,0,100,60,100,60,100,height,0,y])
  }})
  const doc = win.document, panel = doc.createElement('section')
  panel.textContent = 'long'
  const copy = panel.cloneNode(true)
  doc.body.append(panel, copy)
  win.__emoonLayoutSnapshot(400, 220)
  const row = (el,y,h) => [el._uid,0,y,100,60,100,h]
  win.__emoonScrollMetrics([row(panel,120,180), row(copy,120,180)])
  copy.addEventListener('scroll', () => events.push(copy.scrollTop))
  copy.firstChild.data = 'short'
  assert.equal(win.__emoonNeedsLayout(), true)
  assert.equal(copy.scrollTop, 28)
  assert.deepEqual(events, [])
  assert.equal(requests.length, 1)
  assert.equal(requests[0].queryUid, copy._uid)
  assert.match(requests[0].html, />long<\/section>.*>short<\/section>/)
  const frame = win.__emoonLayoutSnapshot()
  assert.deepEqual(Array.from(frame.scrolls, a => [...a]), [[copy._uid,0,28]])
  const rows = [row(panel,120,180), row(copy,28,88)]
  assert.equal(win.__emoonScrollMetrics(rows), true)
  assert.equal(win.__emoonScrollMetrics(rows), false)
  assert.deepEqual(events, [28])
  assert.equal(panel.scrollTop, 120)
})

test('a data change discards private clone geometry even before its first frame', () => {
  const requests = []
  const win = renderer({__emoonMeasureSnapshot(input) {
    const q = JSON.parse(input)
    requests.push(q)
    const h = q.html.includes('second') ? 112 : 74
    return JSON.stringify([0,0,100,60,0,0,100,60,100,60,100,h,0,0])
  }})
  const doc = win.document, source = doc.createElement('article')
  source.textContent = 'first'
  doc.body.appendChild(source)
  win.__emoonLayoutSnapshot(400, 220)
  const copy = source.cloneNode(true)
  doc.body.appendChild(copy)
  assert.equal(copy.scrollHeight, 74)
  copy.firstChild.data = 'second'
  assert.equal(copy.scrollHeight, 112)
  assert.equal(copy.clientHeight, 60)
  assert.equal(requests.length, 2)
  assert.ok(requests.every(q => q.queryUid === copy._uid && !('scratchRevision' in q)))
  assert.equal(source.textContent, 'first')
  assert.equal(copy.textContent, 'second')
})

test('viewport client dimensions are available at startup without an element measurement', () => {
  const win = renderer({innerWidth:660, innerHeight:400, __emoonMeasureSnapshot() {
    assert.fail('the document root has no ordinary placement UID')
  }})
  const doc = win.document, root = doc.documentElement
  const read = () => [root.clientWidth, doc.scrollingElement.clientHeight]
  assert.deepEqual(read(), [660,400])
  win.__emoonLayoutSnapshot(660, 400)
  assert.deepEqual(read(), [660,400])
  win.__emoonScrollMetrics([[-1,0,0,645,385,730,570]])
  assert.deepEqual(read(), [645,385])
  doc.body.className = 'updated'
  assert.deepEqual(read(), [645,385])
  assert.equal(doc.createElement('div').clientWidth, 0)
})

test('the resize event sees current page clients before scroll metrics arrive', () => {
  const win = renderer(), doc = win.document
  const root = doc.scrollingElement
  const read = () => [root.clientWidth, root.clientHeight]
  const sizes = [], moved = []
  win.__emoonLayoutSnapshot(660, 400)
  win.__emoonScrollMetrics([[-1,70,170,660,400,730,570]])
  win.addEventListener('resize', () => sizes.push(read()))
  win.addEventListener('scroll', () => moved.push([win.scrollX,win.scrollY]))
  const frame = win.__emoonLayoutSnapshot(520, 340)
  assert.deepEqual(sizes, [[520,340]])
  assert.deepEqual(read(), [520,340])
  assert.equal(frame.scrolls.length, 0)
  assert.deepEqual(moved, [])
  win.__emoonScrollMetrics([[-1,70,170,505,340,730,570]])
  assert.deepEqual(read(), [505,340])
  win.__emoonLayoutSnapshot(520, 340)
  assert.deepEqual(read(), [505,340])
  win.__emoonLayoutSnapshot(700, 440)
  assert.deepEqual(sizes, [[520,340],[700,440]])
  assert.deepEqual(moved, [])
  win.__emoonScrollMetrics([[-1,30,130,700,440,730,570]])
  assert.deepEqual(moved, [[30,130]])
  assert.deepEqual([root.scrollWidth,root.scrollHeight], [730,570])
})

test('live style rules invalidate sizes throughout the document until publication', () => {
  const requests = []
  const win = renderer({__emoonMeasureSnapshot(input) {
    const q = JSON.parse(input)
    requests.push(q)
    const w = q.styles?.some(s => s.includes('126px')) ? 126 : 210
    return JSON.stringify([0,0,w,96,0,0,w,96,w,96,w,168,0,0])
  }})
  const doc = win.document
  const panel = doc.createElement('section')
  const sheet = doc.createElement('style')
  const css = 'section { width:126px }'
  doc.head.appendChild(sheet)
  doc.body.appendChild(panel)
  win.__emoonLayoutSnapshot(660, 400)
  assert.equal(panel.clientWidth, 210)
  assert.deepEqual(requests.pop(), {uid:panel._uid})
  for (const [edit, width] of [
    [() => sheet.sheet.insertRule(css,0), 126],
    [() => sheet.sheet.deleteRule(0), 210],
    [() => { sheet.textContent = css }, 126],
    [() => { sheet.firstChild.data = 'section { width:210px }' }, 210],
    [() => { sheet.firstChild.textContent = css }, 126],
    [() => { sheet.media = 'print' }, 210],
    [() => { sheet.media = 'screen' }, 126],
    [() => sheet.remove(), 210],
    [() => doc.head.appendChild(sheet), 126],
  ]) {
    edit()
    assert.equal(panel.clientWidth, width)
    const q = requests.pop()
    assert.equal(q.queryUid, panel._uid)
    assert.equal(q.styles.some(s => s.includes('126px')), width === 126)
    const snapshot = win.__emoonLayoutSnapshot()
    assert.deepEqual(q.styles, [...snapshot.styles])
    assert.equal(win.__emoonNeedsLayout(), false)
  }
})

test('disabled state is shared by a live style and its sheet, including private reads', () => {
  const requests = []
  const win = renderer({__emoonMeasureSnapshot(input) {
    const q = JSON.parse(input)
    requests.push(q)
    const w = q.styles?.length ? 168 : 104
    return JSON.stringify([0,0,w,40,0,0,w,40,w,40,w,40,0,0])
  }})
  const doc = win.document, tile = doc.createElement('div')
  const sheet = doc.createElement('style')
  sheet.textContent = 'div { width:168px }'
  doc.head.appendChild(sheet)
  doc.body.appendChild(tile)
  win.__emoonLayoutSnapshot(450, 300)
  for (const [owner, value] of [[sheet.sheet,true],[sheet,false],[sheet,true],[sheet.sheet,false]]) {
    owner.disabled = value
    assert.equal(sheet.disabled, value)
    assert.equal(sheet.sheet.disabled, value)
    assert.equal(win.__emoonNeedsLayout(), true)
    assert.equal(tile.offsetWidth, value ? 104 : 168)
    assert.equal(requests.pop().queryUid, tile._uid)
    assert.equal(win.__emoonLayoutSnapshot().styles.length, value ? 0 : 1)
    owner.disabled = value
    assert.equal(win.__emoonNeedsLayout(), false)
  }
})

test('inserting and removing a style in another panel reflows a connected sibling', () => {
  const requests = []
  const win = renderer({__emoonMeasureSnapshot(input) {
    const q = JSON.parse(input)
    requests.push(q)
    const w = q.styles?.length ? 72 : 120
    return JSON.stringify([0,0,w,30,0,0,w,30,w,30,w,30,0,0])
  }})
  const doc = win.document, slot = doc.createElement('header')
  const sibling = doc.createElement('article'), style = doc.createElement('style')
  style.textContent = 'article { width:72px }'
  const anchor = doc.createElement('span')
  slot.appendChild(anchor)
  doc.body.append(slot,sibling)
  win.__emoonLayoutSnapshot(500, 200)
  for (const [change, expected] of [
    [() => slot.insertBefore(style,anchor),72],
    [() => style.remove(),120],
    [() => slot.appendChild(style),72],
    [() => { slot.textContent = '' },120],
  ]) {
    change()
    assert.equal(sibling.getBoundingClientRect().width, expected)
    assert.equal(requests.pop().queryUid, sibling._uid)
    win.__emoonLayoutSnapshot()
  }
  // Unrelated edits keep the ordinary committed path for other panels.
  slot.appendChild(anchor)
  win.__emoonLayoutSnapshot()
  anchor.className = 'normal'
  sibling.getBoundingClientRect()
  assert.deepEqual(requests.pop(), {uid:sibling._uid})
})

test('moving a subtree with a stylesheet refreshes other panels before paint', () => {
  const requests = []
  const win = renderer({__emoonMeasureSnapshot(input) {
    const q = JSON.parse(input)
    requests.push(q)
    const w = q.styles?.length ? 86 : 152
    return JSON.stringify([0,0,w,44,0,0,w,44,w,44,w,44,0,0])
  }})
  const doc = win.document, panel = doc.createElement('article')
  const slot = doc.createElement('header'), wrapper = doc.createElement('div')
  const branch = doc.createElement('section'), style = doc.createElement('style')
  const marker = doc.createElement('span')
  style.textContent = 'article { width:86px }'
  branch.appendChild(style)
  wrapper.appendChild(branch)
  slot.appendChild(marker)
  doc.body.append(slot,panel)
  win.__emoonLayoutSnapshot(500, 200)
  for (const [change, width] of [
    [() => slot.insertBefore(wrapper,marker),86],
    [() => wrapper.remove(),152],
    [() => slot.appendChild(wrapper),86],
    [() => { slot.textContent = '' },152],
    [() => slot.appendChild(wrapper.cloneNode(true)),86],
    [() => { slot.innerHTML = '<span>empty</span>' },152],
    [() => slot.replaceChildren(wrapper),86],
    [() => { slot.innerHTML = '' },152],
  ]) {
    change()
    assert.equal(panel.offsetWidth, width)
    assert.equal(requests.pop().queryUid, panel._uid)
    assert.equal(win.__emoonLayoutSnapshot().styles.length, width === 86 ? 1 : 0)
  }
  // Inserting a tree that no longer contains a sheet is a local edit.
  style.remove()
  slot.appendChild(wrapper)
  panel.getBoundingClientRect()
  assert.deepEqual(requests.pop(), {uid:panel._uid})
})

test('clearing a style slot drops every nested rule even with a plain sibling', () => {
  const requests = []
  const win = renderer({__emoonMeasureSnapshot(input) {
    const q = JSON.parse(input)
    requests.push(q)
    const height = q.styles ? 40 + q.styles.length * 30 : 160
    return JSON.stringify([0,0,120,height,0,0,120,height,120,height,120,height,0,0])
  }})
  const doc = win.document, slot = doc.createElement('div'), panel = doc.createElement('main')
  const first = doc.createElement('style'), last = doc.createElement('style')
  first.textContent = 'main { height:70px }'
  last.textContent = 'main { height:100px }'
  const wrapper = doc.createElement('aside')
  wrapper.appendChild(last)
  slot.append(first,wrapper,doc.createElement('span'))
  doc.body.append(slot,panel)
  win.__emoonLayoutSnapshot(500, 200)
  first.remove()
  assert.equal(panel.clientHeight, 70)
  win.__emoonLayoutSnapshot()
  slot.innerHTML = ''
  assert.equal(panel.clientHeight, 40)
  assert.deepEqual(requests.pop().styles, [])
  win.__emoonLayoutSnapshot()
  slot.innerHTML = '<p>plain text</p>'
  panel.getBoundingClientRect()
  assert.deepEqual(requests.pop(), {uid:panel._uid})
})

test('only real page movement cancels resize restoration, even if two writes return to the same offset', () => {
  const requests = []
  const win = renderer({__emoonMeasureSnapshot(input) {
    const req = JSON.parse(input)
    if (req.html) requests.push(req)
    const [_, x, y] = requests.at(-1).scrolls.find(r => r[0] === -1) ?? [-1, 70, 170]
    return JSON.stringify([730, 570, Math.min(x, 70), Math.min(y, 170)])
  }})
  const rows = [[-1, 70, 170, 660, 400, 730, 570]]
  win.__emoonLayoutSnapshot(660, 400)
  win.__emoonScrollMetrics(rows)
  const events = []
  win.addEventListener('scroll', () => events.push(win.scrollY))
  win.scrollTo(999, 999)
  assert.equal(win.scrollY, 170)
  assert.equal(win.__emoonLayoutSnapshot().pageMoved, false)
  win.__emoonScrollMetrics(rows)
  win.scrollBy(0, -22)
  assert.equal(win.scrollY, 148)
  win.scrollBy(0, 22)
  assert.equal(win.scrollY, 170)
  assert.equal(requests.at(-1).pageMoved, true)
  const snapshot = win.__emoonLayoutSnapshot()
  assert.equal(snapshot.pageMoved, true)
  assert.equal(JSON.stringify(snapshot.scrolls), '[[-1,70,170]]')
  assert.equal(win.__emoonScrollMetrics(rows), false)
  assert.deepEqual(events, [])
  assert.equal(win.__emoonLayoutSnapshot().pageMoved, false)
})

test('scroll destinations round after the relative addition at the host’s unit scale', () => {
  const win = renderer()
  const panel = win.document.createElement('section')
  win.document.body.appendChild(panel)
  for (const [api, port] of [[panel, panel], [win, win.document.documentElement]]) {
    port.scrollLeft = 12.49999999
    port.scrollTop = 19.5
    assert.deepEqual([port.scrollLeft, port.scrollTop], [13, 20])
    api.scrollTo(20, 30)
    for (let i = 0; i < 4; i++) api.scrollBy(.4, -.4)
    assert.deepEqual([port.scrollLeft, port.scrollTop], [20, 30])
    for (let i = 0; i < 4; i++) api.scrollBy(.5, -.5)
    assert.deepEqual([port.scrollLeft, port.scrollTop], [24, 30])
    api.scrollBy({left: Infinity, top: NaN})
    assert.deepEqual([port.scrollLeft, port.scrollTop], [24, 30])
    api.scrollTo(1e42, Infinity)
    assert.deepEqual([port.scrollLeft, port.scrollTop], [0, 0])
  }
})

test('scroll dictionaries and numeric pairs convert before assigning either axis', () => {
  const win = renderer()
  const panel = win.document.createElement('section')
  win.document.body.appendChild(panel)
  for (const [api, port] of [[panel, panel], [win, win.document.documentElement]]) {
    api.scroll('20', '30')
    assert.deepEqual([port.scrollLeft, port.scrollTop], [20, 30])
    api.scrollBy({left: '-12'})
    assert.deepEqual([port.scrollLeft, port.scrollTop], [8, 30])
    api.scrollTo({top: '45', left: undefined})
    assert.deepEqual([port.scrollLeft, port.scrollTop], [8, 45])
    const order = []
    api.scrollTo({
      get behavior() { order.push('behavior'); return 'instant' },
      get top() { order.push('top'); return null },
      get left() { order.push('left'); return true },
    })
    assert.deepEqual(order, ['behavior', 'left', 'top'])
    assert.deepEqual([port.scrollLeft, port.scrollTop], [1, 0])
    api.scrollTo({left: 5}, 8)
    assert.deepEqual([port.scrollLeft, port.scrollTop], [0, 8])
    api.scrollTo(undefined, undefined)
    assert.deepEqual([port.scrollLeft, port.scrollTop], [0, 0])
  }
})

test('instant scroll methods resolve after a synchronous update and reject invalid inputs atomically', async () => {
  const win = renderer()
  const panel = win.document.createElement('section')
  win.document.body.appendChild(panel)
  for (const [api, port] of [[panel, panel], [win, win.document.documentElement]]) {
    const pending = api.scrollTo(20, 30)
    assert.deepEqual([port.scrollLeft, port.scrollTop], [20, 30])
    assert.equal(typeof pending.then, 'function')
    assert.deepEqual({...await pending}, {interrupted: false})
    for (const task of [api.scroll(), api.scrollTo(null), api.scrollBy({})]) {
      assert.deepEqual({...await task}, {interrupted: false})
    }
    for (const args of [[17], [false], [{left: 0, behavior: 'random'}], [{left: 0, top: Symbol()}], [0, 4n]]) {
      await assert.rejects(api.scrollTo(...args), {name: 'TypeError'})
    }
    assert.throws(() => { port.scrollTop = 4n }, {name: 'TypeError'})
    assert.deepEqual([port.scrollLeft, port.scrollTop], [20, 30])
  }
})

test('subpixel scroll writes that stay on the current pixel do not queue another live event', () => {
  const win = renderer()
  const panel = win.document.createElement('section')
  win.document.body.appendChild(panel)
  const events = []
  panel.addEventListener('scroll', () => events.push(panel.scrollTop))
  win.__emoonLayoutSnapshot(160, 120)
  const publish = y => win.__emoonScrollMetrics([[panel._uid, 0, y, 100, 80, 100, 200]])
  publish(0)
  panel.scrollBy(0, .4)
  assert.equal(JSON.stringify(win.__emoonLayoutSnapshot().scrolls), '[]')
  panel.scrollBy(0, .5)
  panel.scrollBy(0, -.5)
  assert.equal(panel.scrollTop, 1)
  assert.equal(JSON.stringify(win.__emoonLayoutSnapshot().scrolls), JSON.stringify([[panel._uid, 0, 1]]))
  assert.deepEqual(events, [])
  publish(1)
  publish(1)
  assert.deepEqual(events, [1])
})

test('scrollIntoView resolves its own ancestor ports synchronously and publishes once per port', async () => {
  const calls = []
  const win = renderer({__emoonMeasureSnapshot(input) {
    const q = JSON.parse(input)
    if (!q.reveal) return ''
    calls.push(q)
    return JSON.stringify([
      [inner._uid, 162, 170], [outer._uid, 233, 221], [-1, 324, 304],
      [other._uid, 10, 10], [goal._uid, 20, 20],
    ])
  }})
  const doc = win.document
  doc.body.innerHTML = '<div><section><i id="match"></i></section></div><aside></aside>'
  const outer = doc.querySelector('div'), inner = doc.querySelector('section')
  const goal = inner.firstElementChild, other = doc.querySelector('aside')
  other.appendChild(goal.cloneNode(true))
  const events = []
  for (const [node, name] of [[inner, 'inner'], [outer, 'outer'], [doc, 'document']])
    node.addEventListener('scroll', () => events.push(name))
  win.__emoonLayoutSnapshot(660, 400)
  const pending = goal.scrollIntoView({block:'nearest'})
  assert.equal(calls.length, 1)
  assert.equal(calls[0].queryUid, goal._uid)
  assert.deepEqual(calls[0].reveal, {block:'nearest', inline:'nearest', container:'all'})
  assert.deepEqual([inner.scrollLeft, inner.scrollTop, outer.scrollLeft, outer.scrollTop, win.scrollX, win.scrollY],
    [162, 170, 233, 221, 324, 304])
  assert.deepEqual([other.scrollTop, goal.scrollTop], [0, 0])
  assert.deepEqual({...await pending}, {interrupted:false})
  assert.deepEqual(events, [])
  const frame = win.__emoonLayoutSnapshot()
  assert.equal(frame.pageMoved, true)
  assert.equal(JSON.stringify(frame.scrolls), JSON.stringify([[inner._uid,162,170],[outer._uid,233,221],[-1,324,304]]))
  const metrics = [[inner._uid,162,170,160,108,580,540],[outer._uid,233,221,240,180,720,680],[-1,324,304,660,400,1500,1300]]
  win.__emoonScrollMetrics(metrics)
  win.__emoonScrollMetrics(metrics)
  assert.deepEqual(events, ['inner', 'outer', 'document'])
  await goal.scrollIntoView({block:'nearest'})
  assert.equal(JSON.stringify(win.__emoonLayoutSnapshot().scrolls), '[]')
})

test('scrollIntoView accepts legacy booleans and ordered dictionaries without forcing a hidden clone', async () => {
  const calls = []
  const win = renderer({__emoonMeasureSnapshot(input) {
    const q = JSON.parse(input)
    if (q.reveal) calls.push(q)
    return '[]'
  }})
  const doc = win.document
  const goal = doc.createElement('p')
  goal.id = 'pending'
  goal.style.visibility = 'hidden'
  doc.body.appendChild(goal)
  const copy = goal.cloneNode(true)
  doc.body.appendChild(copy)
  await copy.scrollIntoView()
  await copy.scrollIntoView(false)
  await copy.scrollIntoView(null)
  const order = []
  await copy.scrollIntoView({
    get inline() { order.push('inline'); return 'end' },
    get container() { order.push('container'); return 'nearest' },
    get block() { order.push('block'); return 'center' },
    get behavior() { order.push('behavior'); return 'instant' },
  })
  assert.deepEqual(order, ['behavior', 'block', 'container', 'inline'])
  assert.equal(calls.length, 4)
  assert.deepEqual(calls.map(q => q.reveal.block), ['start','end','start','center'])
  assert.deepEqual(calls[3].reveal, {block:'center', inline:'end', container:'nearest'})
  for (const q of calls) {
    assert.equal(q.queryUid, copy._uid)
    assert.doesNotMatch(q.html, /visibility:visible!important/)
  }
})

test('invalid scrollIntoView options reject before layout and disconnected targets are inert', async () => {
  const calls = []
  const win = renderer({__emoonMeasureSnapshot(input) { calls.push(input); return '[]' }})
  const el = win.document.createElement('div')
  win.document.body.appendChild(el)
  for (const key of ['behavior','block','container','inline'])
    await assert.rejects(el.scrollIntoView({[key]:'invalid'}), {name:'TypeError'})
  el.remove()
  assert.deepEqual({...await el.scrollIntoView()}, {interrupted:false})
  assert.equal(calls.length, 0)
})

test('a private reveal carries pending assignments without losing another scrolling panel', async () => {
  const calls = []
  const win = renderer({__emoonMeasureSnapshot(input) {
    const q = JSON.parse(input)
    if (!q.reveal) return ''
    calls.push(q)
    return JSON.stringify([[inner._uid, 0, 70]])
  }})
  const doc = win.document
  const inner = doc.createElement('section'), other = doc.createElement('aside')
  const goal = doc.createElement('p')
  inner.appendChild(goal)
  doc.body.appendChild(inner)
  doc.body.appendChild(other)
  win.__emoonLayoutSnapshot(300, 200)
  other.scrollTop = 14
  inner.scrollTop = 30
  await goal.scrollIntoView({container:'nearest'})
  assert.equal(calls.length, 1)
  assert.deepEqual(calls[0].scrolls, [[other._uid,0,14],[inner._uid,0,30]])
  assert.equal(JSON.stringify(win.__emoonLayoutSnapshot().scrolls), JSON.stringify([[other._uid,0,14],[inner._uid,0,70]]))
})

test('navigation style edits replace their own source in private and live measurements', () => {
  const requests = []
  const win = renderer({__emoonMeasureSnapshot(value) {
    const q = JSON.parse(value)
    requests.push(q)
    return JSON.stringify([0, 0, 75, 60, 300, 600, 0, 86, 75, 60])
  }})
  const doc = win.document
  win.__emoonSetBodyHtml('<head><style id="first">#t{height:55px}</style><style id="last">.unused{}</style></head><body><div id="t"></div></body>',
    [['style',0], ['style',1]])
  const first = doc.getElementById('first'), last = doc.getElementById('last'), el = doc.getElementById('t')
  const read = () => {
    el.getBoundingClientRect()
    const privateRead = requests.at(-1)
    const live = win.__emoonLayoutSnapshot()
    assert.equal(privateRead.orderedStyles, true)
    assert.equal(live.orderedStyles, true)
    assert.deepEqual(privateRead.styles, [...live.styles])
    return privateRead.styles
  }
  assert.deepEqual([...win.__emoonLayoutSnapshot().styles], [0,1])
  last.textContent = '#t{height:88px}'
  assert.deepEqual(read(), [0,'#t{height:88px}'])
  first.firstChild.data = 'b{}'
  assert.deepEqual(read(), ['b{}','#t{height:88px}'])
  first.sheet.disabled = true
  assert.deepEqual(read(), ['#t{height:88px}'])
  first.disabled = false
  first.textContent = '#t{height:55px}'
  assert.deepEqual(read(), [0,'#t{height:88px}'])
  last.remove()
  assert.deepEqual(read(), [0])
  first.remove()
  assert.deepEqual(read(), [])
})

test('navigation and inserted sheets retain DOM order around a local stylesheet', () => {
  const win = renderer(), doc = win.document
  win.__emoonSetBodyHtml('<head><style id="a">a{}</style><link id="b" rel="stylesheet" href="base.css"><style id="c">c{}</style></head><body></body>',
    [['style',0], ['link',1], ['style',2]])
  const a = doc.getElementById('a'), b = doc.getElementById('b'), c = doc.getElementById('c')
  const snapshot = () => [...win.__emoonLayoutSnapshot().styles]
  assert.deepEqual(snapshot(), [0,1,2])
  const injected = doc.createElement('style')
  injected.textContent = 'd{}'
  doc.head.insertBefore(injected, b)
  assert.deepEqual(snapshot(), [0,'d{}',1,2])
  doc.head.appendChild(a)
  assert.deepEqual(snapshot(), ['d{}',1,2,0])
  c.media = 'print'
  assert.deepEqual(snapshot(), ['d{}',1,0])
  b.disabled = true
  assert.deepEqual(snapshot(), ['d{}',0])
  b.disabled = false
  b.href = 'other.css'
  assert.deepEqual(snapshot(), ['d{}',0])
  b.href = 'base.css'
  assert.deepEqual(snapshot(), ['d{}',1,0])
  b.remove()
  c.media = ''
  assert.deepEqual(snapshot(), ['d{}',2,0])
})

test('empty and inactive navigation styles can become active including in the body', () => {
  const win = renderer(), doc = win.document
  win.__emoonSetBodyHtml('<head><style id="a"></style><style id="b" type="text/plain">b{}</style></head><body><section><style id="c">c{}</style></section></body>',
    [['style',-1], ['style',-1], ['style',0]])
  const snapshot = () => win.__emoonLayoutSnapshot()
  assert.deepEqual([...snapshot().styles], [0])
  doc.getElementById('a').textContent = 'a{}'
  doc.getElementById('b').type = 'text/css'
  doc.getElementById('c').textContent = 'p{color:red}'
  assert.deepEqual([...snapshot().styles], ['a{}','b{}','p{color:red}'])
  assert.doesNotMatch(snapshot().html, /color:red|<style/)
  doc.getElementById('c').parentNode.remove()
  assert.deepEqual([...snapshot().styles], ['a{}','b{}'])
  win.__emoonSetBodyHtml('<head><style>unmatched{}</style></head><body></body>', [['link',0]])
  assert.deepEqual([...snapshot().styles], [])
  assert.notEqual(snapshot().orderedStyles, true)
})

test('scrollIntoView can reveal the root and body without allocating regular element IDs', async () => {
  const calls = []
  const win = renderer({__emoonMeasureSnapshot(input) {
    const q = JSON.parse(input)
    if (!q.reveal) return ''
    calls.push(q)
    return q.queryUid === -1 ? '[[-1,0,450]]' : '[[-1,26,13]]'
  }})
  const doc = win.document
  win.__emoonLayoutSnapshot(660, 400)
  const events = []
  doc.addEventListener('scroll', () => events.push([win.scrollX, win.scrollY]))
  for (const [target, uid, x, y, block] of [
    [doc.documentElement, -1, 0, 450, 'center'],
    [doc.body, -2, 26, 13, 'start'],
  ]) {
    const pending = target.scrollIntoView({block})
    assert.equal(calls.at(-1).queryUid, uid)
    assert.doesNotMatch(calls.at(-1).html, /<(body|html)\b[^>]*data-crater-domid/)
    assert.deepEqual([win.scrollX, win.scrollY], [x,y])
    assert.deepEqual({...await pending}, {interrupted:false})
    const frame = win.__emoonLayoutSnapshot()
    assert.equal(frame.pageMoved, true)
    assert.equal(JSON.stringify(frame.scrolls), JSON.stringify([[-1,x,y]]))
    win.__emoonScrollMetrics([[-1,x,y,660,400,1500,1330]])
    win.__emoonScrollMetrics([[-1,x,y,660,400,1500,1330]])
  }
  assert.deepEqual(events, [[0,450],[26,13]])
  assert.equal(doc.body.scrollTop, 0)
})

test('live and synchronous layouts preserve the document standards mode', () => {
  const requests = []
  const win = renderer({__emoonMeasureSnapshot(input) {
    requests.push(JSON.parse(input))
    return ''
  }})
  win.__emoonSetBodyHtml('<!doctype html><html><body style="height:25%"><main></main></body></html>')
  assert.equal(win.document.compatMode, 'CSS1Compat')
  const frame = win.__emoonLayoutSnapshot(660,400)
  win.document.body.scrollIntoView()
  assert.equal(requests.length, 1)
  for (const snapshot of [requests[0],frame]) {
    assert.match(snapshot.html, /^<!doctype html><html\b/)
    assert.match(snapshot.html, /<body style="height:25%"/)
  }
})

test('a timer that becomes due during live layout can update the pending frame', () => {
  let now = 1000
  const win = renderer({ Date: { now: () => now } })
  const doc = win.document
  const el = doc.createElement('span')
  doc.body.append(el)
  assert.equal(win.__emoonLayoutSnapshot().timerFrame, undefined)
  win.setTimeout(() => { el.textContent = 'updated' }, 40)
  const { timerFrame } = win.__emoonLayoutSnapshot()
  assert.ok(timerFrame)
  now += 39
  assert.equal(win.__emoonRunTimers(timerFrame), false)
  assert.equal(el.textContent, '')
  now++
  assert.equal(win.__emoonRunTimers(timerFrame), true)
  assert.equal(el.textContent, 'updated')
  assert.equal(win.__emoonRunTimers(), false)
})

test('a frame check leaves already pending work and newer callbacks for an ordinary turn', () => {
  let now = 40
  const win = renderer({ Date: { now: () => now } })
  const calls = []
  win.setTimeout(() => calls.push(1), 0)
  const { timerFrame } = win.__emoonLayoutSnapshot()
  assert.ok(timerFrame)
  win.setTimeout(() => calls.push(2), 3)
  now += 8
  assert.equal(win.__emoonRunTimers(timerFrame), false)
  assert.deepEqual(calls, [])
  assert.equal(win.__emoonRunTimers(), true)
  assert.deepEqual(calls, [1, 2])
})

test('late timer delivery preserves cancellation, interval cadence and callback order', () => {
  let now = 7
  const win = renderer({ Date: { now: () => now } })
  const calls = []
  win.setTimeout(() => calls.push(1), 0)
  win.setTimeout(() => {
    calls.push(3)
    win.clearTimeout(cancel)
    win.setTimeout(() => calls.push(5), 0)
  }, 20)
  const cancel = win.setTimeout(() => calls.push('cancelled'), 20)
  const interval = win.setInterval(() => calls.push(2), 10)
  const { timerFrame } = win.__emoonLayoutSnapshot()
  assert.ok(timerFrame)
  win.setTimeout(() => calls.push(4), 25)
  now += 60
  assert.equal(win.__emoonRunTimers(timerFrame), true)
  assert.deepEqual(calls, [1, 2, 3])
  assert.equal(win.__emoonRunTimers(), true)
  assert.deepEqual(calls, [1, 2, 3, 4, 5])
  assert.equal(win.__emoonRunTimers(), false)
  now += 10
  assert.equal(win.__emoonRunTimers(), true)
  win.clearInterval(interval)
  assert.deepEqual(calls, [1, 2, 3, 4, 5, 2])
})

test('a cancelled deadline cannot drain unrelated resize work before paint', () => {
  let now = 17
  const win = renderer({ Date: { now: () => now } })
  const el = win.document.createElement('div')
  win.document.body.appendChild(el)
  const id = win.setTimeout(() => assert.fail('cancelled'), 12)
  const { timerFrame } = win.__emoonLayoutSnapshot()
  assert.ok(timerFrame)
  new win.ResizeObserver(() => {}).observe(el)
  win.clearTimeout(id)
  now += 50
  assert.equal(win.__emoonRunTimers(timerFrame), false)
  assert.equal(win.__emoonRunTimers(), true)
})

test('CP97 authored body hit fixture keeps exact event target counters across identity and isolation changes', () => {
  const win=renderer(),doc=win.document
  const html=readFileSync(new URL('../pair/examples/cp97-body-hit-app/index.html',import.meta.url),'utf8')
  const css=[...html.matchAll(/<style[^>]*>([\s\S]*?)<\/style>/g)].map(x=>x[1])
  win.__emoonSetBodyHtml(html,css.map((_,i)=>['style',i]))
  runInNewContext(/<script>([\s\S]*?)<\/script>/.exec(html)[1],win)
  const scenario=JSON.parse(readFileSync(new URL('../pair/examples/cp97-body-hit.json',import.meta.url),'utf8'))
  const body=doc.body,tile=doc.getElementById('tile')
  const routed=['','base','tile','toggle','','','','toggle','tile','toggle','tile','toggle','base']
  for(const [i,step] of scenario.steps.entries()){
    if(step.action){
      const [x,y]=step.action.at
      if(step.action.type==='wheel')win.__emoonWheel(i===5?-1:tile._uid,x,y,0,120)
      else assert.equal(win.__emoonPointerClick(routed[i],x,y,-1),true)
    }
    assert.equal(doc.body,body)
    assert.equal(doc.getElementById('tile'),tile)
    assert.equal(doc.getElementById('status').textContent,scenario.probes[step.ready[0]].text)
    const snapshot=win.__emoonLayoutSnapshot(320,240)
    assert.match(snapshot.html,/<section[^>]*id="tile"/)
    assert.equal(body.id,i<3||i>=11?'base':'')
  }
})

test('disabled controls keep pointer events and suppress native mouse activation', () => {
  const win = renderer(), doc = win.document
  for (const tag of ['button', 'input', 'textarea', 'select']) {
    const control = doc.createElement(tag)
    control.id = tag
    control.setAttribute('disabled', '')
    doc.body.appendChild(control)
    const log = []
    for (const type of ['pointerdown', 'mousedown', 'pointerup', 'mouseup', 'click']) {
      control.addEventListener(type, e => log.push(e.type))
    }
    win.__emoonLayoutSnapshot(480, 280)
    assert.equal(win.__emoonPointerClick(tag, 8, 12), true)
    control.click()
    assert.deepEqual(log, ['pointerdown', 'pointerup'], tag)
    control.dispatchEvent(new win.MouseEvent('click', { bubbles: true }))
    assert.deepEqual(log, ['pointerdown', 'pointerup', 'click'], tag)
  }
})

test('a native mouse path ends at the disabled control without shortening script events', () => {
  const win = renderer(), doc = win.document
  const outer = doc.createElement('main'), button = doc.createElement('button'), child = doc.createElement('span')
  doc.body.appendChild(outer)
  outer.appendChild(button)
  button.appendChild(child)
  button.disabled = true
  child.id = 'child'
  const log = []
  for (const node of [outer, button, child]) {
    for (const type of ['pointerdown', 'mousedown', 'pointerup', 'mouseup', 'click']) {
      node.addEventListener(type, e => log.push(type + '/' + node.localName))
    }
    node.addEventListener('click', () => log.push('capture/' + node.localName), true)
  }
  let path
  child.onclick = e => { path = Array.from(e.composedPath(), n => n.localName) }
  win.__emoonLayoutSnapshot(480, 280)
  assert.equal(win.__emoonPointerClick('child', 8, 12), true)
  assert.deepEqual(log, [
    'pointerdown/span', 'pointerdown/button', 'pointerdown/main', 'mousedown/span',
    'pointerup/span', 'pointerup/button', 'pointerup/main', 'mouseup/span', 'capture/span', 'click/span',
  ])
  assert.deepEqual(path, ['span'])
  log.length = 0
  child.click()
  assert.deepEqual(log, ['capture/main', 'capture/button', 'capture/span', 'click/span', 'click/button', 'click/main'])
})

test('only the first legend exempts a control from a disabled fieldset', () => {
  const win = renderer(), doc = win.document
  const group = doc.createElement('fieldset')
  group.setAttribute('disabled', '')
  doc.body.appendChild(group)
  const log = []
  function add(id, tag, legend) {
    const parent = legend ? group.appendChild(doc.createElement('legend')) : group
    const node = parent.appendChild(doc.createElement(tag))
    node.id = id
    node.onclick = () => log.push(id)
    return node
  }
  const first = add('first', 'button', true)
  const regular = add('regular', 'button', false)
  const second = add('second', 'button', true)
  const plain = add('plain', 'div', false)
  win.__emoonLayoutSnapshot(480, 280)
  assert.equal(first.matches(':enabled'), true)
  assert.equal(regular.matches(':disabled'), true)
  assert.equal(regular.disabled, false)
  assert.equal(second.matches(':disabled'), true)
  for (const node of [first, regular, second, plain]) {
    win.__emoonPointerClick(node.id, 14, 12)
    node.click()
  }
  assert.deepEqual(log, ['first', 'first', 'plain', 'plain'])
  group.removeAttribute('disabled')
  assert.equal(second.matches(':enabled'), true)
  second.click()
  assert.equal(log.at(-1), 'second')
})

test('a control disabled during pointerdown still receives pointerup', () => {
  const win = renderer(), doc = win.document, control = doc.createElement('button')
  doc.body.appendChild(control)
  control.id = 'changed'
  const log = []
  control.onpointerdown = () => { log.push('down'); control.disabled = true }
  control.onpointerup = () => log.push('up')
  control.onmousedown = () => log.push('mouse')
  control.onclick = () => log.push('click')
  win.__emoonLayoutSnapshot(480, 280)
  assert.equal(win.__emoonPointerClick(control.id, 8, 12), true)
  assert.deepEqual(log, ['down', 'up'])
})

test('disabled is reflected by form controls and stays distinct from group disabledness', () => {
  const win = renderer(), doc = win.document
  for (const tag of ['input', 'button', 'select', 'textarea', 'fieldset', 'optgroup', 'option']) {
    const el = doc.createElement(tag)
    assert.equal(el.disabled, false)
    el.setAttribute('disabled', 'false')
    assert.equal(el.disabled, true)
    el.disabled = false
    assert.equal(el.hasAttribute('disabled'), false)
    el.disabled = true
    assert.equal(el.getAttribute('disabled'), '')
    el.removeAttribute('disabled')
    assert.equal(el.disabled, false)
  }
  const group = doc.createElement('optgroup')
  const option = group.appendChild(doc.createElement('option'))
  group.disabled = true
  assert.equal(option.disabled, false)
  assert.equal(option.matches(':disabled'), true)
  group.disabled = false
  assert.equal(option.matches(':enabled'), true)
})

test('point queries keep pending targets separate from the displayed frame', () => {
  const requests = []
  let upper, lower
  const win = renderer({innerWidth:320, innerHeight:240, __emoonMeasureSnapshot(input) {
    const q = JSON.parse(input)
    requests.push(q)
    const ids = [q.scratchRevision == null ? lower._uid : upper._uid, -2, -1]
    return JSON.stringify(q.all ? ids : ids.slice(0, 1))
  }})
  const doc = win.document
  lower = doc.createElement('div')
  lower.id = 'same'
  doc.body.append(lower)
  win.__emoonLayoutSnapshot(320,240)
  assert.equal(doc.elementFromPoint(10,20), lower)
  assert.deepEqual(requests[0], {hitPoint:[10,20], all:false})
  upper = lower.cloneNode(true)
  upper.setAttribute('data-crater-domid', String(lower._uid))
  doc.body.append(upper)
  assert.equal(doc.elementFromPoint('10',20), upper)
  assert.deepEqual(Array.from(doc.elementsFromPoint(10,20)), [upper,doc.body,doc.documentElement])
  assert.equal(requests[1].queryUid, -1)
  assert.equal(requests[1].html.split('data-crater-domid="' + lower._uid + '"').length, 2)
  assert.ok(requests[1].html.includes('data-crater-domid="' + upper._uid + '"'))
  assert.deepEqual(requests[2], {hitPoint:[10,20], all:true, scratchRevision:requests[1].scratchRevision})
  assert.ok(win.__emoonNeedsLayout())
  assert.equal(win.__emoonMeasureSnapshot, undefined)
  upper.remove()
  assert.equal(doc.elementFromPoint(10,20), null)
  assert.ok(requests[3].html)
  assert.notEqual(requests[1].scratchRevision, requests[3].scratchRevision)
  win.__emoonLayoutSnapshot(320,240)
  assert.equal(doc.elementFromPoint(10,20), lower)
  assert.deepEqual(requests[4], requests[0])
})

test('point queries validate coordinates and the rounded viewport without measuring outside', () => {
  let calls = 0
  const win = renderer({innerWidth:320, innerHeight:240, __emoonMeasureSnapshot() {
    calls++
    return '[-1]'
  }})
  const doc = win.document
  for (const f of ['elementFromPoint','elementsFromPoint']) {
    assert.equal(doc[f].length, 2)
    for (const args of [[],[5],[5,NaN],[Infinity,5],[5,undefined],[1n,2]])
      assert.throws(() => doc[f](...args), {name:'TypeError'})
  }
  for (const [x,y] of [[-0.5,10],[0,-1],[319.5,10],[10,239.5],[320,240],[0,3.5e38]]) {
    assert.equal(doc.elementFromPoint(x,y), null)
    assert.equal(doc.elementsFromPoint(x,y).length, 0)
  }
  assert.equal(calls, 0)
  assert.equal(doc.elementFromPoint(-0.499,null), doc.documentElement)
  assert.deepEqual(Array.from(doc.elementsFromPoint(319.49,239.49)), [doc.documentElement])
  assert.equal(calls, 2)
})

test('point reads reuse a pending scroll measurement without acknowledging the request', () => {
  const calls = []
  let tile
  const win = renderer({__emoonMeasureSnapshot(value) {
    const q = JSON.parse(value)
    calls.push(q)
    return q.hitPoint ? JSON.stringify([tile._uid]) : '[0,0,90,80,0,0,90,80,90,80,90,200,0,120]'
  }})
  const doc = win.document
  const port = doc.createElement('div')
  tile = doc.createElement('div')
  port.append(tile)
  doc.body.append(port)
  win.__emoonLayoutSnapshot(320,240)
  port.scrollTop = 900
  assert.equal(port.scrollTop, 120)
  assert.equal(doc.elementFromPoint(15,20), tile)
  assert.equal(calls.length, 2)
  assert.deepEqual(calls[1], {hitPoint:[15,20], all:false, scratchRevision:calls[0].scratchRevision})
  const snapshot = win.__emoonLayoutSnapshot(320,240)
  assert.deepEqual(Array.from(snapshot.scrolls, row => Array.from(row)), [[port._uid,0,120]])
  win.__emoonScrollMetrics([[port._uid,0,120,90,80,90,200]])
  assert.equal(doc.elementFromPoint(15,20), tile)
  assert.deepEqual(calls[2], {hitPoint:[15,20], all:false})
})

test('page client reads share a private viewport with scroll reads during mutations and resize', () => {
  const requests = []
  let answer = [730,570,0,0,645,385]
  const measure = Object.assign(input => {
    const q = JSON.parse(input)
    requests.push(q)
    assert.equal(q.queryUid ?? q.cachedUid, -1)
    return JSON.stringify(answer)
  }, {viewport:true})
  const win = renderer({innerWidth:660,innerHeight:400,__emoonMeasureSnapshot:measure})
  const doc = win.document, root = doc.scrollingElement
  const read = () => [root.clientWidth,root.clientHeight,root.scrollWidth,root.scrollHeight]
  doc.body.append(doc.createElement('main'))
  assert.deepEqual(read(), [645,385,730,570])
  assert.equal(requests.filter(q => q.html).length, 1)
  win.__emoonLayoutSnapshot(660,400)
  win.__emoonScrollMetrics([[-1,0,0,645,385,730,570]])
  requests.length = 0
  assert.deepEqual(read(), [645,385,730,570])
  assert.equal(requests.length, 0)
  answer = [660,400,0,0,660,400]
  doc.body.className = 'short'
  assert.deepEqual(read(), [660,400,660,400])
  assert.equal(requests.filter(q => q.html).length, 1)
  const clients = []
  win.addEventListener('resize', () => clients.push(read()))
  answer = [505,570,0,0,505,340]
  win.__emoonLayoutSnapshot(520,340)
  assert.deepEqual(clients, [[505,340,505,570]])
  assert.deepEqual(read(), [505,340,505,570])
  assert.equal(win.__emoonMeasureSnapshot, undefined)
})

test('dir reflects valid keywords while preserving authored casing for layout', () => {
  const win = renderer(), doc = win.document, p = doc.createElement('main')
  assert.equal(p.dir, '')
  for (const [attr, expected] of [['RTL','rtl'],['ltr','ltr'],['aUtO','auto'],[' rtl ',''],['other','']]) {
    p.dir = attr
    assert.equal(p.dir, expected)
    assert.equal(p.getAttribute('dir'), attr)
    assert.equal(p.cloneNode().dir, expected)
  }
  p.dir = 'RTL'
  doc.body.append(p)
  assert.match(win.__emoonLayoutSnapshot().html, /<main [^>]*dir="RTL"/)
})

test('the viewport bridge resolves signed offsets before events and keeps clones distinct', () => {
  const calls = [], events = []
  const measure = Object.assign(input => {
    const q = JSON.parse(input)
    const uid = q.queryUid
    const x = q.scrolls.find(r => r[0] === uid)[1]
    calls.push([uid,x])
    const clamped = Math.max(uid === -1 ? -170 : -210,Math.min(0,x))
    return JSON.stringify(uid === -1 ? [830,385,clamped,0,660,385]
      : [0,0,220,90,0,0,220,75,220,90,430,75,clamped,0])
  }, {viewport:true})
  const win = renderer({innerWidth:660,innerHeight:400,__emoonMeasureSnapshot:measure})
  const doc = win.document, port = doc.createElement('main')
  doc.documentElement.dir = 'rtl'
  const copy = port.cloneNode()
  doc.body.append(port, copy)
  win.__emoonLayoutSnapshot(660,400)
  const rows = (a,b) => [[-1,a,0,660,385,830,385],[copy._uid,b,0,220,75,430,75]]
  win.__emoonScrollMetrics(rows(0,0))
  copy.addEventListener('scroll', () => events.push(copy.scrollLeft))
  win.addEventListener('scroll', () => events.push(win.scrollX))
  copy.scrollLeft = -500
  assert.equal(copy.scrollLeft, -210)
  assert.equal(port.scrollLeft, 0)
  win.scrollTo(-800,0)
  assert.equal(win.pageXOffset, -170)
  assert.deepEqual(calls, [[copy._uid,-500],[-1,-800]])
  assert.deepEqual(events, [])
  const frame = win.__emoonLayoutSnapshot()
  assert.deepEqual(Array.from(frame.scrolls,a => [...a]), [[copy._uid,-210,0],[-1,-170,0]])
  assert.equal(win.__emoonScrollMetrics(rows(-170,-210)), true)
  assert.equal(win.__emoonScrollMetrics(rows(-170,-210)), false)
  assert.deepEqual(events.sort((a,b) => a-b), [-210,-170])
})

test('wheel listeners on document-level targets default to passive and honor explicit options', () => {
  const win = renderer(), doc = win.document, pane = doc.createElement('main')
  doc.body.append(pane)
  win.__emoonLayoutSnapshot(400,300)
  const wheel = () => win.__emoonWheel(pane._uid, 7, 8, -120, 0)
  // The vm context wrapper and its actual Window have distinct identities.
  for (const el of [win.window,doc,doc.documentElement,doc.body,pane]) {
    for (const options of [undefined,true,{capture:true},{passive:true},{passive:false}]) {
      let calls = 0
      function cancel(e) { ++calls; e.preventDefault() }
      el.addEventListener('wheel', cancel, options)
      assert.equal(wheel(), options?.passive ?? el !== pane)
      el.removeEventListener('wheel', cancel, options)
      assert.equal(wheel(), true)
      assert.equal(calls, 1)
    }
  }
})

test('handleEvent is looked up on delivery and once is removed before nested wheel dispatch', () => {
  const win = renderer(), el = win.document.createElement('div'), calls = []
  win.document.body.append(el)
  const wheel = () => el.dispatchEvent(new win.WheelEvent('wheel', {bubbles:true, cancelable:true}))
  const listener = {handleEvent() { assert.fail('stale method') }}
  el.addEventListener('wheel', listener, {once:true})
  listener.handleEvent = function(e) {
    calls.push([this === listener,e.currentTarget === el,e.target === el])
    assert.equal(wheel(), true)
    e.preventDefault()
  }
  assert.equal(wheel(), false)
  assert.equal(wheel(), true)
  assert.deepEqual(calls, [[true,true,true]])
})

test('global scroll methods default to Window and keep an explicit receiver', () => {
  const win = renderer()
  const actual = runInNewContext(`(() => {
    const port = document.createElement('main'), calls = []
    function observe(e) { calls.push([this === window, e.target === this, e.eventPhase]) }
    addEventListener('scroll', observe)
    dispatchEvent(new Event('scroll'))
    removeEventListener('scroll', observe)
    dispatchEvent(new Event('scroll'))
    const {addEventListener:listen, removeEventListener:off, dispatchEvent:send} = window
    for (const target of [null,port]) {
      listen.call(target,'scroll',observe)
      send.call(target,new Event('scroll'))
      off.call(target,'scroll',observe)
      send.call(target,new Event('scroll'))
    }
    return JSON.stringify(calls)
  })()`, win)
  assert.deepEqual(JSON.parse(actual), [[true,true,2],[true,true,2],[false,true,2]])
})

test('a detached wheel target retains local propagation without reaching the document', () => {
  const win = renderer(), doc = win.document
  const panel = doc.createElement('div'), child = doc.createElement('i'), calls = []
  doc.body.append(panel)
  panel.append(child)
  const nodes = [child,panel,doc.body,doc.documentElement,doc,win]
  nodes.forEach((node,i) => node.addEventListener('wheel', () => calls.push(i)))
  const wheel = () => child.dispatchEvent(new win.WheelEvent('wheel',{bubbles:true}))
  wheel()
  panel.remove()
  wheel()
  assert.deepEqual(calls,[0,1,2,3,4,5,0,1])
})

test('vertical offsets from a bottom origin stay signed until native layout clamps them', () => {
  const measurements = [], events = []
  let height = 286
  const measure = Object.assign(data => {
    const {queryUid, scrolls} = JSON.parse(data)
    const [,x,y] = scrolls.find(row => row[0] === queryUid) ?? [queryUid,0,0]
    measurements.push([x,y])
    const top = Math.max(164 - height, Math.min(0,y))
    return JSON.stringify([0,0,200,164,0,0,185,164,200,164,185,height,0,top])
  }, {viewport:true})
  const win = renderer({__emoonMeasureSnapshot:measure})
  const doc = win.document, p = doc.createElement('main')
  doc.body.append(p)
  win.__emoonLayoutSnapshot(660,400)
  const rows = y => [[p._uid,0,y,185,164,185,height]]
  win.__emoonScrollMetrics(rows(0))
  p.addEventListener('scroll', () => events.push(p.scrollTop))
  p.scrollTop = -1.5
  assert.equal(p.scrollTop, -1)
  p.scrollBy({top:-500})
  assert.equal(p.scrollTop, -122)
  assert.deepEqual(measurements, [[0,-1],[0,-501]])
  assert.deepEqual(events, [])
  const frame = win.__emoonLayoutSnapshot()
  assert.deepEqual(Array.from(frame.scrolls, row => [...row]), [[p._uid,0,-122]])
  assert.equal(win.__emoonScrollMetrics(rows(-122)), true)
  assert.equal(win.__emoonScrollMetrics(rows(-122)), false)
  assert.deepEqual(events, [-122])
  height = 164
  p.style.height = '164px'
  assert.equal(p.scrollTop, 0)
  height = 286
  p.style.height = '286px'
  assert.equal(p.scrollTop, 0)
})

test('CP98 authored positioned overflow fixture reports actual owner and inner scroll separately', () => {
  const win=renderer(),doc=win.document
  const html=readFileSync(new URL('../pair/examples/cp98-positioned-overflow-app/index.html',import.meta.url),'utf8')
  const css=[...html.matchAll(/<style[^>]*>([\s\S]*?)<\/style>/g)].map(x=>x[1])
  win.__emoonSetBodyHtml(html,css.map((_,i)=>['style',i]))
  runInNewContext(/<script>([\s\S]*?)<\/script>/.exec(html)[1],win)
  const scenario=JSON.parse(readFileSync(new URL('../pair/examples/cp98-positioned-overflow.json',import.meta.url),'utf8'))
  const owner=doc.getElementById('owner'),port=doc.getElementById('port'),tile=doc.getElementById('tile')
  const routed=['','front','tile','floor','inner','tile','','tile','reset','front']
  const metrics=(inn,out)=>win.__emoonScrollMetrics([[owner._uid,0,out,155,130,204,150],[port._uid,0,inn,90,105,320,190]])
  metrics(0,0)
  for(const [i,step] of scenario.steps.entries()){
    if(step.action){
      const [x,y]=step.action.at
      if(step.action.type==='wheel'){win.__emoonWheel(tile._uid,x,y,0,120);metrics(85,20)}
      else assert.equal(win.__emoonPointerClick(routed[i],x,y,-1),true)
    }
    assert.equal(doc.getElementById('status').textContent,scenario.probes[step.ready[0]].text)
    assert.equal(port.scrollTop,i>=4&&i<=7?85:0)
    assert.equal(owner.scrollTop,i===6||i===7?20:0)
    const snapshot=win.__emoonLayoutSnapshot(340,240)
    assert.match(snapshot.html,/<aside[^>]*id="tile"/)
  }
})

test('CP100 actual button fixture preserves disabled native and script event paths', () => {
  const win=renderer(),doc=win.document
  const html=readFileSync(new URL('../pair/examples/cp100-button-controls-app/index.html',import.meta.url),'utf8')
  const css=[...html.matchAll(/<style[^>]*>([\s\S]*?)<\/style>/g)].map(x=>x[1])
  win.__emoonSetBodyHtml(html,css.map((_,i)=>['style',i]))
  runInNewContext(/<script>([\s\S]*?)<\/script>/.exec(html)[1],win)
  const scenario=JSON.parse(readFileSync(new URL('../pair/examples/cp100-button-controls.json',import.meta.url),'utf8'))
  const routed=['','native','disabled','dynamic','first','regular','second','child','script']
  for(const [i,step] of scenario.steps.entries()){
    if(step.action)assert.equal(win.__emoonPointerClick(routed[i],...step.action.at,-1),true)
    assert.equal(doc.getElementById('status').textContent,scenario.probes[step.ready[0]].text)
    assert.equal(doc.getElementById('dynamic').disabled,i>=3)
    assert.equal(doc.getElementById('regular').disabled,false)
    assert.equal(doc.getElementById('regular').matches(':disabled'),true)
    assert.equal(doc.getElementById('first').matches(':enabled'),true)
    assert.equal(doc.getElementById('second').matches(':disabled'),true)
  }
})

test('CP100 generated-target fixture keeps real origin, transparency and SVG wheel counters', () => {
  const win=renderer(),doc=win.document
  const html=readFileSync(new URL('../pair/examples/cp100-generated-targets-app/index.html',import.meta.url),'utf8')
  const css=[...html.matchAll(/<style[^>]*>([\s\S]*?)<\/style>/g)].map(x=>x[1])
  win.__emoonSetBodyHtml(html,css.map((_,i)=>['style',i]))
  runInNewContext(/<script>([\s\S]*?)<\/script>/.exec(html)[1],win)
  const scenario=JSON.parse(readFileSync(new URL('../pair/examples/cp100-generated-targets.json',import.meta.url),'utf8'))
  const port=doc.getElementById('port'),svg=doc.getElementById('svgPort'),rect=doc.getElementById('rect')
  const metrics=(inn,out)=>win.__emoonScrollMetrics([[port._uid,0,inn,300,120,300,236],[svg._uid,0,out,128,56,128,88]])
  metrics(0,0)
  const anon=doc.querySelector('.anon')
  const routed=['','scroll','open','next','under','next','open','rect','','rect','','','order','named','order','']
  for(const [i,step] of scenario.steps.entries()){
    const snapshot=win.__emoonLayoutSnapshot(600,300)
    assert.equal(anon.id,'')
    assert.match(snapshot.html,/<span id="emoonHit1"[^>]*class="anon"/)
    assert.equal(win.__emoonHitTarget('emoonHit1'),anon)
    if(step.action){
      if(step.action.type==='wheel'){win.__emoonWheel(i===11?anon._uid:rect._uid,...step.action.at,0,120);metrics(100,32)}
      else assert.equal(win.__emoonPointerClick(routed[i]||'emoonHit1',...step.action.at,routed[i]?-1:anon._uid),true)
    }
    assert.equal(doc.getElementById('status').textContent,scenario.probes[step.ready[0]].text)
    assert.equal(port.scrollTop,i>=1?100:0)
    assert.equal(svg.scrollTop,i>=8?32:0)
  }
})

test('CP102 translated fixture requests and reports actual owners separately across clamp and wheel', () => {
  const win=renderer(),doc=win.document
  const html=readFileSync(new URL('../pair/examples/cp102-translated-overflow-app/index.html',import.meta.url),'utf8')
  const css=[...html.matchAll(/<style[^>]*>([\s\S]*?)<\/style>/g)].map(x=>x[1])
  win.__emoonSetBodyHtml(html,css.map((_,i)=>['style',i]))
  runInNewContext(/<script>([\s\S]*?)<\/script>/.exec(html)[1],win)
  const scenario=JSON.parse(readFileSync(new URL('../pair/examples/cp102-translated-overflow.json',import.meta.url),'utf8'))
  const port=doc.getElementById('port'),owner=doc.getElementById('owner'),inner=doc.getElementById('inner'),outer=doc.getElementById('outerTile')
  const positions=[[0,0,174,128],[84,36,174,128],[84,36,174,128],[70,28,160,120],[0,0,208,154],[118,62,208,154],[70,28,160,120]]
  const metrics=i=>{
    const [x,y,w,h]=positions[Math.min(i,6)]
    win.__emoonScrollMetrics([[port._uid,x,y,90,92,w,h],
      [owner._uid,i>=7?123:0,i>=7&&i!==9?95:0,200,160,323,255],
      [inner._uid,i>=7?70:0,i>=7?28:0,90,92,160,120]])
  }
  metrics(0)
  const routed=['','max','tile','negative','calc','max','transform','ownerMax','outerTile','','ownerMax','outerTile']
  for(const [i,step] of scenario.steps.entries()){
    win.__emoonLayoutSnapshot(660,300)
    if(step.action){
      if(step.action.type==='wheel')win.__emoonWheel(outer._uid,...step.action.at,0,-120)
      else assert.equal(win.__emoonPointerClick(routed[i],...step.action.at,-1),true)
    }
    // The real linked gate establishes actual native metrics. Here only
    // replay their committed values through the renderer identity/requests.
    win.__emoonLayoutSnapshot(660,300)
    metrics(i)
    assert.equal(doc.getElementById('status').textContent,scenario.probes[step.ready[0]].text)
    assert.deepEqual([port.scrollLeft,port.scrollTop],positions[Math.min(i,6)].slice(0,2))
    assert.deepEqual([owner.scrollLeft,owner.scrollTop],[i>=7?123:0,i>=7&&i!==9?95:0])
    assert.deepEqual([inner.scrollLeft,inner.scrollTop],[i>=7?70:0,i>=7?28:0])
  }
})

test('CP103 visibility fixture retains native target identity and committed invisible scrolling', () => {
  const win=renderer(),doc=win.document
  const html=readFileSync(new URL('../pair/examples/cp103-visibility-app/index.html',import.meta.url),'utf8')
  const css=[...html.matchAll(/<style[^>]*>([\s\S]*?)<\/style>/g)].map(x=>x[1])
  win.__emoonSetBodyHtml(html,css.map((_,i)=>['style',i]))
  runInNewContext(/<script>([\s\S]*?)<\/script>/.exec(html)[1],win)
  const scenario=JSON.parse(readFileSync(new URL('../pair/examples/cp103-visibility.json',import.meta.url),'utf8'))
  const port=doc.getElementById('port'),portTile=doc.getElementById('portTile')
  const routed=['','tile','next','tile','next','floor','next','floor','portTile','portFloor','','hiddenFloor','next','child','hiddenFloor','next','tile']
  for(const [i,step] of scenario.steps.entries()){
    win.__emoonLayoutSnapshot(520,410)
    if(step.action?.type==='wheel')win.__emoonWheel(portTile._uid,...step.action.at,0,120)
    else if(step.action)assert.equal(win.__emoonPointerClick(routed[i],...step.action.at,-1),true)
    win.__emoonLayoutSnapshot(520,410)
    win.__emoonScrollMetrics([[port._uid,0,i>=10?85:0,90,105,320,190]])
    assert.equal(doc.getElementById('status').textContent,scenario.probes[step.ready[0]].text)
    assert.equal(port.scrollTop,i>=10?85:0)
  }
})

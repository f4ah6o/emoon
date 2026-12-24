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


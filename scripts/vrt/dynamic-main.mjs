// Disposable --app-dir entry. No DSH source or captured DOM is bundled here.
import { app, BrowserWindow, protocol, session } from 'electron'

const { url, width, height, caseId, shortcut } = JSON.parse(process.env.VRT_NAVIGATION)
delete process.env.VRT_NAVIGATION
const origin = new URL(url).origin
const host = new URL(url).host
const local = `vrt-web://${host}`
const mark = stage => console.log(`VRT_NAV:${stage}`)
await app.whenReady()
mark('ready')
const window = new BrowserWindow({ width, height, show: true })
const cookies = new Map()
const cookieHeader = () => Array.from(cookies, ([k, v]) => `${k}=${v}`).join('; ')
session.defaultSession.webRequest.onBeforeSendHeaders({urls:['ws://*/*']},(details,done)=>{
  const socket = new URL(details.url)
  if (socket.protocol!=='ws:' || socket.host!==host || socket.username || socket.password) return done({cancel:true})
  done({cancel:false,requestHeaders:{origin,cookie:cookieHeader()}})
})

// Run the same gestures as Chromium inside the disposable renderer. The
// target is tagged only after observing the requested postcondition.
function drive(id,shortcut) {
  localStorage.setItem('dsh.agent-preset.composer-notice-dismissed','true')
  localStorage.setItem('dsh.sessionPanel.pinned','false')
  const seen=new Set()
  function signal(name){if(!seen.has(name)){seen.add(name);fetch('/__vrt_'+name)}}
  const all=q=>q.startsWith('@') ? all('[role]').filter(el=>el.getAttribute('role')===q.slice(1)) : Array.from(document.querySelectorAll(q))
  const label=(q,re)=>all(q).find(el=>re.test((el.getAttribute('aria-label')||el.textContent||'').trim()))
  let step=0
  function tick(){
    const rows=all('@treeitem')
    const editor=all('[contenteditable]').find(el=>el.contentEditable==='true')
    let el
    // Seeded cases start without a writable editor. Fresh workspaces must
    // finish selecting their new session before we open any other surface.
    const seeded=['W02','W04','W05','W06'].includes(id)
    if(!step){
      if(!rows.length || !label('button',/^メッセージを送信$/)) return
      if(!seeded && (!editor || rows[1]?.getAttribute('aria-selected')!=='true')) return
    }
    if (id==='W01'||id==='W03') el=editor
    else if (seeded) {
      if (!step) {
        step++
        if(rows[0].getAttribute('aria-expanded')!=='true') rows[0].click()
        return
      }
      if(rows[0]?.getAttribute('aria-expanded')!=='true') return
      if(step>=2 && (rows[1]?.getAttribute('aria-selected')!=='true' || label('@tab',/^チャット$/)?.getAttribute('aria-selected')!=='true')) return
      // Session content may mount before the preset and plugin controls.
      if(step>=2 && (!label('button',/標準モード$/) || !label('button',/^プッシュガード ON$/))) return
      if (id==='W02') el=rows[1]
      else if(step===1 && rows[1]) {step++; rows[1].click(); return}
      else if(step===2 && id==='W04') el=all('strong').find(e=>e.parentElement?.tagName==='P')
      else if(step===2 && id==='W05') el=label('pre',/console\.log/)
      else if(id==='W06') {
        const tool=document.querySelector('[data-turn-process]')
        if(step===2 && tool){step++;tool.click();return}
        if(step===3 && tool?.getAttribute('aria-expanded')==='true') el=tool
      }
    } else if(id==='W07'||id==='W08') {
      if(!step){
        if(id==='W07' && shortcut){
          step=2
          signal('shortcut')
          document.activeElement.dispatchEvent(new KeyboardEvent('keydown',{key:',',code:'Comma',ctrlKey:true,altKey:true,bubbles:true,cancelable:true}))
          return
        }
        const button=label('button',id==='W07'?/^アカウントメニュー$/:/^プラグイン$/)
        if(button){step++;signal('open');button.focus();if(document.activeElement===button)signal('focused');button.click()}
        return
      }
      if(id==='W07' && step===1){
        const menu=all('@menu')[0]
        if(menu){
          signal('menu')
          if(menu.parentElement===document.body)signal('portal')
          if(menu.contains(document.activeElement))signal('menu-focus')
        }
        const items=all('@menuitem')
        if(items.length)signal('items')
        const item=items.find(el=>menu?.contains(el) && el.textContent.trim().startsWith('設定'))
        if(item && menu.contains(document.activeElement)){step++;signal('settings');item.click()}
        else if(++attempts===32){clearInterval(timer);signal('menu-timeout')}
        return
      }
      el=id==='W07'?label('span',/^一般$/):label('h3',/^組み込みプラグイン設定$/)
      if(id==='W07' && !label('h2',/^一般$/)) return
      if(el && id==='W08'){
        const bar=document.querySelector('[data-plugin-bar]')
        const height=bar?.style?.getPropertyValue?.('--plugin-header-rest-height')
        signal('header-'+(!bar?'absent':!bar.hasAttribute('data-natural')?'pending':!height?'unset':parseFloat(height)>0?'measured':'zero'))
        if(!bar?.hasAttribute('data-natural') || !(parseFloat(height)>0)) return
      }
    } else if(id==='W09' && window.matchMedia('(prefers-color-scheme: dark)').matches) el=editor
    if(el){
      if(el!==editor) el.setAttribute('data-vrt-probe','vrt-target')
      clearInterval(timer)
      fetch('/__vrt_ready')
    }
  }
  let attempts=0
  const timer=setInterval(tick,250)
}

// Native emoon currently only resolves registered schemes. Bridge initial
// HTTP requests to this one loopback server, never follow external redirects.
protocol.handle('vrt-web', async request => {
  const parsed = new URL(request.url)
  if (parsed.protocol!=='vrt-web:' || parsed.host!==host || parsed.username || parsed.password) throw Error('Invalid test origin')
  let target = new URL(request.url === `${local}/` ? url : origin+parsed.pathname+parsed.search)
  if(target.pathname==='/__vrt_ready'){mark('case-ready');return new Response('ok')}
  if(/^\/__vrt_(open|focused|menu|portal|menu-focus|items|settings|shortcut|menu-timeout|header-(?:absent|pending|unset|measured|zero))$/.test(target.pathname)){mark(target.pathname.slice(7));return new Response('ok')}
  // DSH Web uses JSON RPC for workspace selection and session creation.
  // Never forward the renderer's own headers or follow POST redirects.
  if (request.method==='POST' && target.origin===origin && target.pathname.startsWith('/api/') &&
      request.headers.get('content-type')?.split(';')[0]==='application/json') {
    const response = await fetch(target,{method:'POST',redirect:'error',body:await request.text(),
      headers:{origin,cookie:cookieHeader(),'content-type':'application/json'}})
    mark(`rpc-${response.status}`)
    return response
  }
  for (let i = 0; i < 5; i++) {
    if (target.origin !== origin || target.username || target.password || request.method !== 'GET') break
    const cookie = cookieHeader()
    const response = await fetch(target, { redirect: 'manual', headers: cookie ? { cookie } : {} })
    for (const entry of response.headers.getSetCookie()) {
      const pair = entry.split(';')[0], sep = pair.indexOf('=')
      if (sep > 0) cookies.set(pair.slice(0, sep), pair.slice(sep + 1))
    }
    if (response.status >= 300 && response.status < 400 && response.headers.has('location')) {
      await response.body?.cancel()
      target = new URL(response.headers.get('location'), target)
      continue
    }
    if (response.ok && response.headers.get('content-type')?.startsWith('text/html') && target.pathname === '/') {
      const html = await response.text()
      // collect_scripts rejects any <base>. Only omit a redundant root base
      // for this exact root navigation; never change relative URL semantics.
      const source = html.replace(/<base\s+href=["']\.?\/["']\s*\/?\s*>/i, '')
      if (source !== html) mark('identity-base')
      if (/<base\b/i.test(source)) mark('unsupported-base')
      const init = /^W0[1-9]$/.test(caseId) ? `<script>(${drive.toString()})(${JSON.stringify(caseId)},${!!shortcut})</script>` : ''
      return new Response(source.replace(/<head\b[^>]*>/i,head=>head+init), {headers: {'content-type': 'text/html; charset=utf-8'}})
    }
    if (!response.ok) mark(`http-${response.status}`)
    return response
  }
  throw Error('Navigation outside test origin')
})
try {
  await window.loadURL(`${local}/`)
  mark('loaded')
  if (await window.webContents.executeJavaScript('document.readyState') == null) mark('no-evaluate')
} catch (error) {
  const reason = ['Missing navigation document', 'Invalid navigation response', 'Document submission failed',
    'Missing navigation renderer script', 'Renderer script failed', 'Interactive GUI unavailable',
    'emoon: renderer script collection failed'].find(message => message === error.message)
  const code = ['ERR_UNKNOWN_URL_SCHEME', 'ERR_INVALID_RESPONSE', 'ERR_ACCESS_DENIED'].find(value => value === error.code)
  mark(`error:${reason || code || 'loadURL failed'}`)
  app.quit()
}

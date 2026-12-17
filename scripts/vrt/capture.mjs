import { chromium } from 'playwright'
import { mkdir, writeFile } from 'node:fs/promises'
import { createHash } from 'node:crypto'
import { join, resolve, extname } from 'node:path'
import { pathToFileURL } from 'node:url'
import { launch } from './capture-server.mjs'

async function prepare(page, caseId) {
  const operations = []
  const button = name => page.getByRole('button', { name, exact: true })
  const editor = page.locator('[contenteditable=true]').first()
  const rows = page.getByRole('treeitem')
  const step = async (name, fn) => { await fn(); operations.push({ name, ok: true }) }
  await step('session ready', () => button('メッセージを送信').waitFor())
  if (['W02','W04','W05','W06'].includes(caseId)) {
    await step('expand workspace', async () => {
      await rows.first().waitFor()
      if(await rows.first().getAttribute('aria-expanded')!=='true') await rows.first().click()
      await page.getByRole('treeitem',{expanded:true}).first().waitFor()
      await rows.nth(1).waitFor()
    })
    if (caseId !== 'W02') await step('open session', async () => {
      await rows.nth(1).click()
      await page.getByRole('treeitem',{selected:true}).waitFor()
      await page.getByRole('tab', { name: 'チャット', exact: true, selected:true }).waitFor()
      await page.getByRole('button', { name: /標準モード$/ }).first().waitFor()
      await button('プッシュガード ON').waitFor()
    })
  } else {
    await editor.waitFor()
    await page.getByRole('treeitem',{selected:true}).waitFor()
  }
  switch (caseId) {
    case 'W03': await step('edit draft', async () => {
      await editor.fill('Hello, emoon!')
      await page.waitForFunction(el=>el.textContent==='Hello, emoon!',await editor.elementHandle())
    }); break
    case 'W04': await step('markdown', () => page.locator('p strong').first().waitFor()); break
    case 'W05': await step('code block', () => page.locator('pre').filter({hasText:'console.log'}).first().waitFor()); break
    case 'W06': await step('expand tool details', async () => {
      await page.locator('[data-turn-process]').first().click()
      await page.locator('[data-turn-process][aria-expanded=true]').first().waitFor()
    }); break
    case 'W07': await step('open settings', async () => {
      await button('アカウントメニュー').click()
      await page.getByRole('menuitem', { name: '設定', exact: true }).click()
      await page.getByRole('dialog').getByRole('heading',{name:'一般',exact:true}).waitFor()
    }); break
    case 'W08': await step('open plugins', async () => {
      await button('プラグイン').click()
      await page.getByRole('heading',{name:'組み込みプラグイン設定',exact:true}).waitFor()
      await page.waitForFunction(()=>{
        const bar=document.querySelector('[data-plugin-bar][data-natural]')
        return bar && parseFloat(bar.style.getPropertyValue('--plugin-header-rest-height'))>0
      })
    }); break
    case 'W09': await step('dark mode', () => page.waitForFunction(() => matchMedia('(prefers-color-scheme: dark)').matches)); break
  }
  return operations
}

// Keep authored styles (including custom properties), not computed bounding boxes.
function snapshot() {
  const css = [...document.styleSheets, ...document.adoptedStyleSheets].filter(sheet => !sheet.disabled).map(sheet => {
    // CSSOM serializes partially overridden var() shorthands as empty
    // longhands (notably font/line-height). Preserve authored CSS instead.
    const source = sheet.ownerNode?.textContent || [...sheet.cssRules].map(rule => rule.cssText).join('\n')
    const media = sheet.media.mediaText
    return {source, media, href:sheet.href, base: sheet.href || document.baseURI}
  })
  let index = 0
  for (const element of document.querySelectorAll('body,body *:not(script,style,link)')) {
    element.dataset.vrtId = `v${++index}`
  }
  const html = document.documentElement.cloneNode(true)
  html.querySelectorAll('script,style,link,base,meta[http-equiv],iframe,object,embed,noscript').forEach(el => el.remove())
  for (const element of html.querySelectorAll('*')) {
    for (const name of element.getAttributeNames()) {
      if (/^on|^nonce$|^srcset$|^integrity$/i.test(name)) element.removeAttribute(name)
    }
    if (element.matches('a[href]')) element.setAttribute('href','#')
    if (element.matches('input,textarea,select')) {
      const live = document.querySelector(`[data-vrt-id="${element.dataset.vrtId}"]`)
      if (element.matches('input')) {
        element.toggleAttribute('checked',live.checked)
        if (live.type !== 'password') element.setAttribute('value', live.value)
        else element.removeAttribute('value')
      } else if (element.matches('textarea')) element.textContent = live.value
      else Array.from(element.options).forEach((o,i) => o.toggleAttribute('selected',live.options[i].selected))
    }
  }
  const link = document.createElement('link')
  link.rel = 'stylesheet'; link.href = 'styles.css'
  html.querySelector('head').append(link)
  return { html:'<!doctype html>\n'+html.outerHTML, css, base:document.baseURI }
}

function measure() {
  const entries = []
  for (const el of document.querySelectorAll('body,body *:not(script,style,link)')) {
    const {x,y,width,height} = el.getBoundingClientRect()
    if (width<=0 || height<=0 || x>=innerWidth || y>=innerHeight || x+width<=0 || y+height<=0 || !el.checkVisibility({opacityProperty:true,visibilityProperty:true})) continue
    const text = Array.from(el.childNodes).filter(n => n.nodeType === 3).map(n=>n.textContent).join('').trim()
    const region = el.matches('[class$="_sidebarCol"],[class*="_sidebarCol "]') ? 'sidebar' :
      el.matches('[class$="_mainPanel"],[class*="_mainPanel "]') ? 'main' : el.matches('[contenteditable=true]') ? 'editor' : ''
    const required = !!region || (el.matches('button,[role=treeitem],h1,h2,h3,pre') && width>=10 && height>=10)
    const style = getComputedStyle(el)
    const probe=el.matches('[role=treeitem]')?'tree':el.matches('p strong')?'strong':el.matches('pre')?'pre':el.matches('[data-turn-process]')?'tool':''
    entries.push({id:el.dataset.vrtId,x,y,width,height,text,required,probe,region,editor:region==='editor',scroll:[el.scrollLeft,el.scrollTop],style:{display:style.display,font:style.font,color:style.color,background:style.backgroundColor}})
  }
  return entries
}

async function store(page, out, {html,css,base}) {
  const assets = new Map()
  await mkdir(join(out,'assets'), {recursive:true})
  async function local(url) {
    if (url.origin !== new URL(base).origin) throw Error('Non-local snapshot asset: '+url.origin)
    const response = await page.request.get(url.href, { maxRedirects:0 })
    if (!response.ok()) throw Error(`Missing asset ${url.pathname}: ${response.status()}`)
    const body = await response.body()
    const suffix = extname(url.pathname).match(/^\.[a-z0-9]{1,8}$/i)?.[0] ?? ''
    const name = 'assets/'+createHash('sha256').update(body).digest('hex')+suffix
    await writeFile(join(out,name),body)
    return name+url.hash
  }
  async function replace(source, pattern, relativeTo) {
    let result = '', cursor = 0
    for (const match of source.matchAll(pattern)) {
      const [whole,prefix,value,suffix] = match
      if (!value || /^(data:|#)/i.test(value)) continue
      const url = new URL(value.replaceAll('&amp;','&'),relativeTo)
      if (!assets.has(url.href)) assets.set(url.href,local(url))
      result += source.slice(cursor,match.index)+prefix+await assets.get(url.href)+suffix
      cursor = match.index + whole.length
    }
    return result + source.slice(cursor)
  }
  const urls = /(url\(\s*["']?)([^"')]+)(["']?\s*\))/gi
  const sheets = []
  for (const sheet of css) {
    let source = sheet.source
    if (sheet.href) {
      if (new URL(sheet.href).origin !== new URL(base).origin) throw Error('Non-local stylesheet')
      const response = await page.request.get(sheet.href, {maxRedirects:0})
      if (!response.ok()) throw Error('Stylesheet unavailable')
      source = await response.text()
    }
    if (sheet.media) source = `@media ${sheet.media}{${source}}`
    sheets.push(await replace(source,urls,sheet.base))
  }
  html = await replace(html,/(\s(?:src|poster)=")([^"]+)(")/gi,base)
  await writeFile(join(out,'styles.css'),sheets.join('\n'))
  await writeFile(join(out,'snapshot.html'),html)
}

async function settle(page) {
  await page.waitForFunction(() => document.fonts.status==='loaded' && [...document.images].every(i=>!i.src || (i.complete && i.naturalWidth)), null, {polling:100,timeout:10000})
  let previous = ''
  for (let i=0;i<20;i++) {
    const current = JSON.stringify(await page.evaluate(measure))
    if (current===previous) return
    previous=current
    await new Promise(resolve=>setTimeout(resolve,80))
  }
  throw Error('Layout did not settle')
}

export async function capture({ dshRoot, out, caseId, width=1280, height=820 }) {
  if (!/^W0[1-9]$/.test(caseId)) throw Error('Unsupported case '+caseId)
  out = resolve(out)
  await mkdir(out,{recursive:true})
  const server = await launch(dshRoot,caseId)
  try {
    const browser = await chromium.launch({args:['--num-raster-threads=1','--disable-gpu'],env:{HOME:server.home,PATH:process.env.PATH,LANG:'ja_JP.UTF-8',TZ:'UTC'}})
    try {
      const options = {viewport:{width,height},locale:'ja-JP',timezoneId:'UTC',deviceScaleFactor:1,reducedMotion:'reduce',colorScheme:caseId==='W09'?'dark':'light'}
      const page = await browser.newPage(options)
      page.setDefaultTimeout(15000)
      await page.addInitScript(()=>{
        localStorage.setItem('dsh.agent-preset.composer-notice-dismissed','true')
        localStorage.setItem('dsh.sessionPanel.pinned','false')
      })
      await page.route('**/*',route => new URL(route.request().url()).origin === new URL(server.url).origin ? route.continue() : route.abort())
      try { await page.goto(server.url) } catch { throw Error('Could not navigate to isolated DSH Web') }
      const operations = await prepare(page, caseId).catch(async error => {
        await page.screenshot({path:join(out,'incomplete.png'),timeout:2500}).catch(()=>{})
        throw error
      })
      await page.mouse.move(1,1)
      await page.addStyleTag({content:'*,*::before,*::after{transition:none!important;animation:none!important;caret-color:transparent!important}'})
      await settle(page)
      const data = await page.evaluate(snapshot)
      async function record(target, name) {
        let layout, previous, png, stable=0
        const stop=Date.now()+10000
        while(Date.now()<stop && stable<3){
          const current = await target.evaluate(measure)
          png = await target.screenshot({animations:'disabled'})
          stable=previous?.equals(png) && JSON.stringify(current)===JSON.stringify(layout) ? stable+1 : 1
          previous=png
          layout=current
          if(stable<3) await new Promise(resolve=>setTimeout(resolve,120))
        }
        if(stable<3) throw Error(`Chromium ${name} frame did not settle`)
        await writeFile(join(out,`a11y-${name}.txt`),await target.locator('body').ariaSnapshot())
        await writeFile(join(out,`layout-${name}.json`), JSON.stringify(layout,null,2)+'\n')
        await writeFile(join(out,name+'.png'),png)
      }
      await record(page,'reference')
      await store(page,out,data)
      const replay = await browser.newPage({...options,javaScriptEnabled:false})
      await replay.route(/^https?:/,route=>route.abort())
      await replay.goto(pathToFileURL(join(out,'snapshot.html')).href)
      await settle(replay)
      await record(replay,'replay')
      return {...server,operations}
    } finally { await browser.close() }
  } catch (error) { await server.close(); throw error }
}

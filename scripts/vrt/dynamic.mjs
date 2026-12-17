import { copyFileSync, mkdirSync, writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { setTimeout as delay } from 'node:timers/promises'
import { withDisplay, frame } from './desktop.mjs'
import { PNG, save, json, layout } from './compare.mjs'

export async function dynamic({url, out, emoonBin, caseId, width, height}) {
  if (!URL.canParse(url)) throw Error('Expected authenticated Web scaffold URL')
  const target = new URL(url)
  if (target.protocol !== 'http:' || target.hostname !== '127.0.0.1' || !target.port || target.port === '3080' || target.username || target.password)
    throw Error('Dynamic navigation requires an isolated loopback Web scaffold')
  if (process.env.VRT_DEBUG) throw Error('Disable VRT_DEBUG before authenticated dynamic navigation')
  return withDisplay(async ({env, run, start}) => {
    const dir = join(env.HOME, 'app')
    mkdirSync(dir)
    writeFileSync(join(dir, 'package.json'), JSON.stringify({name:'dynamic-vrt', version:'1.0.0', main:'main.mjs', type:'module'}))
    copyFileSync(new URL('./dynamic-main.mjs', import.meta.url), join(dir, 'main.mjs'))
    const shortcut=caseId==='W07' && process.env.VRT_SETTINGS_SHORTCUT==='1'
    env.VRT_NAVIGATION = JSON.stringify({url, width, height,caseId,shortcut})
    env.EMOON_TEST_LAYOUT = '1'
    // Match Playwright headless Chromium (--hide-scrollbars) on all Web pages.
    env.EMOON_HIDE_SCROLLBARS = '1'
    env.LANG = 'ja_JP.UTF-8'
    env.EMOON_TEST_CLASS_SUFFIXES = '_mainPanel,_sidebarCol'
    env.EMOON_COLOR_SCHEME = caseId==='W09'?'dark':'light'
    if (caseId==='W03') Object.assign(env,{EMOON_IPC_DIAGNOSTICS:'1',EMOON_TEST_EXPECT_EDITABLE:'Hello, emoon!'})
    env.EMOON_IPC_DIAGNOSTICS='1'
    const counts = Object.create(null)
    const child = start('stdbuf', ['-oL','-eL',resolve(emoonBin), '--app-dir', dir], chunk => {
      for (const [,event] of String(chunk).matchAll(/emoon: transport (ws-start (?:send|open|poll|close)|ws-event (?:open|message|error|close)|ws-failure|ws-end)/g)) counts[event]=(counts[event]??0)+1
    })
    delete env.VRT_NAVIGATION
    let stage='initial',pending='',lastLayout=[],loaded=false
    child.stdout.setEncoding('utf8').on('data',chunk=>{
      const lines=(pending+chunk).split('\n')
      pending=lines.pop()
      for(const line of lines){
        if(line.startsWith('emoon: layout ') && line.endsWith(']')) {
          lastLayout=JSON.parse(line.slice('emoon: layout '.length))
          continue
        }
        if(line.includes('VRT_NAV:loaded'))loaded=true
        const sheets=line.match(/^emoon: sheets initial=(\d+) live=(\d+)$/)
        if(sheets){counts.initialSheets=Number(sheets[1]);counts.liveSheets=Number(sheets[2])}
        const header=line.match(/VRT_NAV:(header-(?:absent|pending|unset|measured|zero))\b/)
        if(header)counts[header[1]]=1
        const name=line.match(/VRT_NAV:(open|focused|menu-timeout|menu-focus|menu|portal|items|settings|shortcut|case-ready)\b/)?.[1]
        if(!name)continue
        counts[name]=1
        if(stage!=='case-ready')stage=name
      }
    })
    const end = Date.now() + 60000
    while (Date.now() < end) {
      const log = child.stdoutText
      const failure = log.match(/VRT_NAV:error:([\w :_-]+)/)
      if (failure) throw Error(`BrowserWindow.loadURL(vrt-web): ${failure[1]}`)
      if (loaded) {
        // Preserve the actual window as evidence only. A visible frame does
        // not prove that the app mounted, let alone that a case succeeded.
        const boxes = () => lastLayout
        const reference=json(join(out,'layout-reference.json'))
        const probe={W02:'tree',W04:'strong',W05:'pre',W06:'tool'}[caseId]
        const target=probe?reference.filter(b=>b.probe===probe)[caseId==='W02'?1:0]:reference.find(b=>caseId==='W07'?b.text==='一般':caseId==='W08'?b.text==='組み込みプラグイン設定':b.editor)
        if(!target) throw Error('Missing Chromium case target')
        const key=target.editor?'@editor':'vrt-target'
        const expected=[{...target,required:true,id:key}]
        const regionKeys={editor:'@editor',main:'@class:_mainPanel',sidebar:'@class:_sidebarCol'}
        for(const box of reference) {
          if(box!==target && box.region) expected.push({...box,id:regionKeys[box.region],required:true})
        }
        save(join(out,'layout-required.json'),expected)
        const visible=b=>b.width>0 && b.height>0 && b.x<width && b.y<height && b.x+b.width>0 && b.y+b.height>0
        const complete=()=>expected.every(e=>boxes().some(b=>b.id===e.id && visible(b)))
        const editorBox=()=>boxes().find(b=>b.id==='@editor' && b.width>0 && b.height>0)
        const ready=()=>stage==='case-ready' && complete()
        const deadline=end
        while (Date.now()<deadline && !ready() && !counts['menu-timeout']) await delay(150)
        const done=ready(),editor=editorBox()
        save(join(out,'transport.json'),counts)
        save(join(out,'layout-probe.json'),boxes().map(({text,...box})=>box))
        const ids = run('xdotool','search','--onlyvisible','--pid',String(child.pid)).toString().trim().split('\n').filter(Boolean)
        for (const id of ids) {
          if (!run('xdotool','getwindowgeometry',id).includes(`Geometry: ${width}x${height}`)) continue
          if (done) {
            const operations = [{name:'emoon '+caseId+' ready',ok:true}]
            if(caseId==='W07') {
              if(shortcut) operations.push({name:'shortcut only (menu unverified)',ok:false})
              else for(const step of ['open','focused','menu','portal','items','menu-focus','settings','case-ready']) {
                operations.push({name:`account menu: ${step}`,ok:!!counts[step]})
              }
            }
            if (caseId==='W03') {
              run('xdotool','windowfocus',id,'mousemove','--window',id,String(Math.round(editor.x+editor.width/2)),String(Math.round(editor.y+editor.height/2)),'click','1','type','--delay','120','Hello, emoon!')
              const matched = () => /editable-check id=\d+ matched=true/.test(child.stdoutText)
              const stop = Date.now()+8000
              while (!matched() && Date.now()<stop) await delay(200)
              operations.push({name:'emoon draft',ok:matched()})
            }
            run('xdotool','mousemove','--window',id,'1','1')
            // Reject a transient paint even if its layout has already settled.
            let image, previous, geometry, stable=0
            const stop=Date.now()+10000
            while(Date.now()<stop && stable<3){
              await delay(150)
              image=frame(run,id,width,height)
              const current=JSON.stringify(boxes().filter(b=>expected.some(e=>e.id===b.id)))
              if(!image || !complete()) stable=0
              else stable=current===geometry && previous?.data.equals(image.data) ? stable+1 : 1
              previous=image
              geometry=current
            }
            save(join(out,'transport.json'),counts)
            save(join(out,'layout-probe.json'),boxes().map(({text,...box})=>box))
            if(stable<3){
              if(image) writeFileSync(join(out,'incomplete.png'),PNG.sync.write(image))
              throw Error('Dynamic Web frame did not settle')
            }
            if(caseId==='W03') operations.push({name:'settled draft',ok:editorBox()?.text==='Hello, emoon!'})
            writeFileSync(join(out,'candidate.png'),PNG.sync.write(image))
            const actual = boxes().filter(b=>expected.some(e=>e.id===b.id))
            save(join(out,'layout-candidate.json'),actual)
            return {operations,layout:layout(expected,actual)}
          }
          const png = frame(run,id,width,height)
          if (png) writeFileSync(join(out,'incomplete.png'),PNG.sync.write(png))
          break
        }
        throw Error(`Web ${caseId} postcondition not observed (${stage}); see incomplete frame`)
      }
      if (child.exitCode !== null || child.signalCode || child.failed) throw Error('emoon exited before Web readiness; check --app-dir support')
      await delay(150)
    }
    throw Error('BrowserWindow.loadURL(vrt-web) timed out waiting for Web readiness')
  })
}

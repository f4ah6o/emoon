// Actual linked desktop fixtures: exact scenario motion and renderer labels,
// plus local pixel tests for bounded inline SVG artwork. Not stock Electron parity.
import assert from 'node:assert/strict'
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import { PNG } from 'pngjs'
import { capture } from '../capture.mjs'
import { validate } from '../scenario.mjs'
const bin=resolve(process.env.EMOON_BIN)
const point=(f,k)=>k==='$scroll'?f.scroll:f.boxes[k]&&[f.boxes[k].x,f.boxes[k].y]
const names=['grid-labels','page-offsets','resize-scroll','color-wheels','live-size','aligned-items','wrapped-text','ipc-layout','ipc-primary','svg-definitions','font-fallback','list-markers','cp37-edges','cp39-corners','cp40-opacity','round-targets']
for(const name of names){
  const root=resolve(import.meta.dirname,'../examples')
  const raw=JSON.parse(readFileSync(join(root,name+'.json'),'utf8'))
  // Require a renderer-written marker before sending the first input.
  if(name==='grid-labels') raw.steps[0].ready.push('empty')
  if(name==='page-offsets'||name==='resize-scroll'){
    raw.probes.readyEvents={id:'events',text:'Events 0 / 0'}
    raw.steps[0].observe.push('readyEvents');raw.steps[0].ready.push('readyEvents')
  }
  // A stable frame with an old status is not a complete action; wait for
  // every expected renderer-written label, not just geometry readiness.
  for(const step of raw.steps)for(const id of step.observe){
    if(raw.probes[id].text!==undefined&&!step.ready.includes(id))step.ready.push(id)
  }
  const s=validate(raw)
  const dir=mkdtempSync(join(tmpdir(),'emoon-cp21-'))
  let trace
  try{
    const app=name==='ipc-primary'?resolve(root,'../../../tests/fixtures/app-dir-ipc'):join(root,name+'-app')
    trace=await capture({s,app,engine:'emoon',bin,dir,side:'cp21'})
    assert.equal(trace.error,undefined,JSON.stringify(trace.error))
    assert.equal(trace.steps.length,s.steps.length)
    let markerOpen
    for(const [i,st] of s.steps.entries()){
      const f=trace.steps[i],prev=trace.steps[i-1]
      assert.ok(f.complete,st.id)
      assert.deepEqual(f.size,st.size)
      assert.equal(f.window,trace.steps[0].window)
      for(const key of st.observe)assert.ok(f.boxes[key],name+' '+st.id+' '+key+' '+f.issues[key])
      if(st.action?.type==='click'){
        assert.equal(f.clicks,prev.clicks+1)
        assert.deepEqual(f.lastClick,f.input.point)
      }else if(st.action?.type==='wheel'){
        assert.equal(f.wheels,prev.wheels+st.action.ticks)
        assert.deepEqual(f.lastWheel.slice(0,2),f.input.point)
        assert.equal(Math.sign(f.lastWheel[3]),st.action.direction==='down'?1:-1)
      }
      for(const c of st.checks){
        const before=trace.steps[s.steps.findIndex(x=>x.id===c.from)]
        const a=point(before,c.probe),b=point(f,c.probe),axis=c.axis==='x'?0:1
        assert.ok(a&&b,'missing motion probe '+c.probe)
        const delta=b[axis]-a[axis]
        assert.ok(delta>=c.range[0]&&delta<=c.range[1],name+' '+st.id+' '+c.probe+' '+c.axis+': '+delta+' != '+c.range)
      }
      if(name==='grid-labels'){
        assert.equal(f.boxes.last.x-f.boxes.first.x,128,'NBSP grid column')
        if(st.id==='wide'){
          const png=PNG.sync.read(readFileSync(join(dir,f.file)))
          for(const id of 'abcdefgh'){
            const b=f.boxes[id],label=f.boxes[id+id]
            assert.ok(Math.abs((label.x+label.width/2)-(b.x+b.width/2))<=1,'label horizontal center '+id)
            assert.ok(Math.abs((label.y+label.height/2)-(b.y+b.height/2))<=1,'label vertical center '+id)
            let ink=0
            for(let y=Math.max(0,Math.ceil(label.y));y<Math.min(png.height,Math.floor(label.y+label.height));y++){
              for(let x=Math.max(0,Math.ceil(label.x));x<Math.min(png.width,Math.floor(label.x+label.width));x++){
                const j=(y*png.width+x)*4
                if(png.data[j]<100&&png.data[j+1]<110&&png.data[j+2]<135)ink++
              }
            }
            assert.ok(ink>=4,'actual dark glyph pixels '+id+': '+ink)
          }
        }
      }
      if(name==='color-wheels'){
        const png=PNG.sync.read(readFileSync(join(dir,f.file)))
        const pixel=(id,x,y)=>{
          const b=f.boxes[id],px=Math.round(b.x+x*b.width),py=Math.round(b.y+y*b.height)
          assert.ok(px>=0&&py>=0&&px<png.width&&py<png.height,'probe outside viewport')
          const j=(py*png.width+px)*4;return [...png.data.subarray(j,j+3)]
        }
        const near=(rgb,ref)=>rgb.every((v,j)=>Math.abs(v-ref[j])<=5)
        const middle=pixel('ring',.5,.5),hole=pixel('ring',.5,.29),paint=pixel('ring',.5,.17)
        assert.ok(near(middle,[17,34,68]),'ring center '+middle)
        assert.ok(near(hole,[255,255,255]),'clip hole '+hole)
        assert.ok(!near(paint,[255,255,255])&&!near(paint,[17,34,68])&&Math.max(...paint)-Math.min(...paint)>20,'painted ring '+paint)
        assert.ok(near(pixel('dial',.5,.5),[17,34,68]),'dial needle center')
        assert.ok(near(pixel('swatch',.08,.5),[17,34,68]),'swatch border')
      }
      if(name==='svg-definitions'){
        const png=PNG.sync.read(readFileSync(join(dir,f.file)))
        const sample=(x,y)=>{
          x=Math.round(x);y=Math.round(y)
          assert.ok(x>=0&&y>=0&&x<png.width&&y<png.height,'probe outside viewport')
          const j=(y*png.width+x)*4
          return [...png.data.subarray(j,j+3)]
        }
        const center=id=>{
          const b=f.boxes[id]
          return sample(b.x+b.width/2,b.y+b.height/2)
        }
        const near=(rgb,ref)=>rgb.every((v,j)=>Math.abs(v-ref[j])<=5)
        assert.ok(near(center('one'),st.id==='change'?[40,149,131]:[24,119,192]),'left local symbol color '+center('one'))
        assert.ok(near(center('two'),[40,149,131]),'unchanged right symbol color '+center('two'))
        assert.ok(near(sample(400,140),[255,255,255]),'offscreen symbol template must not paint')
      }
      if(name==='font-fallback'){
        // The authored 112px buttons with 12px gaps must not acquire
        // indentation as extra flex items. Compare the same-face inline
        // labels at the two authored parent tops, even during scroll.
        assert.equal(f.boxes.plain.x-f.boxes.pan.x,124,'font fixture first flex gap')
        assert.equal(f.boxes.code.x-f.boxes.plain.x,124,'font fixture second flex gap')
        assert.equal(f.boxes.plain.y,f.boxes.pan.y,'font fixture first aligned button')
        assert.equal(f.boxes.code.y,f.boxes.pan.y,'font fixture second aligned button')
        assert.equal(f.boxes.sample.y-f.boxes.label.y,52,'font fixture same-face baseline')
        assert.equal(f.boxes.sample.width,f.boxes.label.width,'font fixture same-face width')
      }
      if(name==='list-markers'){
        // The authored panel is x24..324; list rows start at x72.
        // These samples are blank interiors, not glyphs or rounded edges.
        const png=PNG.sync.read(readFileSync(join(dir,f.file)))
        const pixel=(x,y)=>{
          assert.ok(x>=0&&y>=0&&x<png.width&&y<png.height,'marker sample outside viewport')
          const j=(y*png.width+x)*4
          return [...png.data.subarray(j,j+3)]
        }
        assert.deepEqual(pixel(62,32),[239,243,249],'suppressed marker gap must show panel')
        if(st.id!=='open'){
          const hovered=st.id==='move'||st.id==='home'
          assert.deepEqual(pixel(280,44),hovered?[113,197,239]:[197,233,221],'row interior hover '+st.id)
        }
      }
      if(name==='cp37-edges'){
        // Center-only acceptance: no corner parity assertion. For alpha
        // compositing allow only a one-unit channel rounding difference.
        const png=PNG.sync.read(readFileSync(join(dir,f.file)))
        const pixel=(x,y)=>{
          x=Math.round(x);y=Math.round(y)
          assert.ok(x>=0&&y>=0&&x<png.width&&y<png.height,'edge sample outside viewport')
          const j=(y*png.width+x)*4
          return [...png.data.subarray(j,j+3)]
        }
        const scrolled=st.id==='down'||st.id==='change'
        const origin=scrolled?-60:20
        const panel=f.boxes.panel,first=f.boxes.first,second=f.boxes.second,last=f.boxes.last
        assert.deepEqual([panel.x,panel.y,panel.width,panel.height],[20,20,280,100],'fixed border panel geometry')
        assert.deepEqual([first.x,first.y,first.width,first.height],[20,origin,240,80],'first full card geometry')
        assert.deepEqual([second.x,second.y,second.width,second.height],[20,origin+80,240,80],'second full card geometry')
        assert.deepEqual([last.x,last.y,last.width,last.height],[20,origin+160,240,20],'terminal card geometry')
        // The exact layout extent, not a changed input or wider tolerance,
        // clamps a normal 120px X11 notch to 80px at the scroll boundary.
        assert.deepEqual(f.scrollers?.panel,{offset:[0,scrolled?80:0],client:[280,100],extent:[280,180]},'CP37 exact scroll clamp')
        const b=scrolled?second:first
        assert.deepEqual([b.x,b.y,b.width,b.height],[20,20,240,80],'visible card geometry')
        const changed=st.id==='change'||st.id==='up'
        const top=changed?[116,52,108]:[36,92,148]
        const near=(a,b)=>a.every((v,i)=>Math.abs(v-b[i])<=1)
        assert.deepEqual(pixel(b.x+1,b.y+40),[221,40,60],'opaque left border')
        assert.deepEqual(pixel(b.x+120,b.y+78),[188,224,18],'opaque bottom override')
        assert.ok(near(pixel(b.x+120,b.y+1),top),'sRGB top center: '+pixel(b.x+120,b.y+1)+' expected '+top)
        assert.ok(near(pixel(b.x+238,b.y+40),[56,112,64]),'RGBA right center: '+pixel(b.x+238,b.y+40))
        assert.deepEqual(pixel(b.x+120,b.y+40),[32,64,96],'card interior')
        // All three numbers must actually produce dark glyph ink left
        // of the author boxes; long-to-short attribute updates shrink
        // the ink extent, and scrolling must not change that extent.
        const marker=name=>{
          const r=f.boxes[name]
          let left=Infinity,count=0
          for(let y=Math.ceil(r.y);y<Math.floor(r.y+r.height);y++){
            for(let x=Math.max(0,Math.ceil(r.x)-90);x<Math.floor(r.x);x++){
              const c=pixel(x,y)
              if(c[0]<100&&c[1]<120&&c[2]<140){left=Math.min(left,x);count++}
            }
          }
          assert.ok(count>=5,'missing decimal marker ink '+name)
          return left
        }
        const markerLeft=['numberA','numberB','numberC'].map(marker)
        if(st.id==='open')markerOpen=markerLeft
        else if(changed)assert.ok(markerLeft.every((x,i)=>x>markerOpen[i]+8),'short decimal markers '+markerLeft)
        else assert.deepEqual(markerLeft,markerOpen,'restored decimal marker geometry')
      }
      if(name==='cp39-corners'){
        // Square integer-pixel joins only, as promised by the implementation.
        // Test both half-covered and fully transparent corner pixels.
        const png=PNG.sync.read(readFileSync(join(dir,f.file)))
        const pixel=(x,y)=>{
          x=Math.round(x);y=Math.round(y)
          assert.ok(x>=0&&y>=0&&x<png.width&&y<png.height,'corner sample outside viewport')
          const j=(y*png.width+x)*4
          return [...png.data.subarray(j,j+3)]
        }
        const exact=(x,y,want,label)=>assert.deepEqual(pixel(x,y),want,label)
        const blend=(x,y,want,label)=>{
          const got=pixel(x,y)
          assert.ok(got.every((v,i)=>Math.abs(v-want[i])<=1),label+' '+got+' expected '+want)
        }
        const white=[255,255,255]
        const a=f.boxes.seam,m=f.boxes.mixed,c=f.boxes.chip
        assert.deepEqual([a.x,a.y,a.width,a.height],[300,20,40,24],'square transparent seam geometry')
        assert.deepEqual([m.x,m.y,m.width,m.height],[360,20,40,24],'unequal translucent seam geometry')
        assert.deepEqual([c.x,c.y,c.width,c.height],[300,64,80,50],'scoped override geometry')
        for(const x of [a.x,a.x+39]){
          blend(x,a.y,[238,143,159],'half top corner')
          blend(x,a.y+23,[151,202,199],'half bottom corner')
          exact(x,a.y+1,white,'transparent pixel below top corner')
          exact(x,a.y+22,white,'transparent pixel above bottom corner')
        }
        exact(a.x+1,a.y,[222,32,64],'opaque top neighbor')
        exact(a.x+38,a.y+23,[48,149,144],'opaque bottom neighbor')
        blend(m.x,m.y,[159,127,223],'quarter red three-quarter blue translucent seam')
        blend(m.x+1,m.y,[223,127,159],'three-quarter red quarter blue translucent seam')
        blend(m.x,m.y+1,[127,127,255],'fully blue side without double blend')
        blend(m.x+39,m.y,[255,127,127],'equal red sides without double blend')
        const changed=st.id==='change'||st.id==='up'
        exact(c.x+1,c.y+15,changed?[24,194,249]:[112,90,177],'scoped left color')
        exact(c.x+40,c.y+1,changed?white:[216,50,48],'scoped transparent top override')
        const scrolled=st.id==='down'||st.id==='change'
        const box=f.boxes.card
        assert.deepEqual([box.x,box.y,box.width,box.height],[20,scrolled?-30:20,180,140],'anonymous descendant container geometry')
        exact(box.x+22,box.y+75,[187,213,240],'positioned anonymous span painted after scroll')
        if(!scrolled)exact(box.x+22,box.y+18,changed?white:[48,69,96],'scoped plain inline tag shown/hidden')
      }
      if(name==='cp40-opacity'){
        // These are the constant, opaque backdrop cases only. Check
        // actual painted pixels, not merely the group's command alpha.
        const png=PNG.sync.read(readFileSync(join(dir,f.file)))
        const pixel=(x,y)=>{
          x=Math.round(x);y=Math.round(y)
          assert.ok(x>=0&&y>=0&&x<png.width&&y<png.height,'opacity sample outside viewport')
          const j=(y*png.width+x)*4
          return [...png.data.subarray(j,j+3)]
        }
        const near=(a,b)=>a.every((v,i)=>Math.abs(v-b[i])<=1)
        const sample=(x,y,want,label)=>{
          const got=pixel(x,y)
          assert.ok(near(got,want),label+' '+got+' expected '+want)
        }
        const panel=f.boxes.panel,t=f.boxes.tile,b=f.boxes.bar,c=f.boxes.canvas,ct=f.boxes.colorTile
        const offset=st.id==='down'?20:0
        assert.deepEqual([panel.x,panel.y,panel.width,panel.height],[20,20,220,70],'opaque panel geometry')
        assert.deepEqual([t.x,t.y,t.width,t.height],[20,20-offset,185,90],'opacity group geometry')
        assert.deepEqual([b.x,b.y,b.width,b.height],[32,50-offset,50,40],'nested bar geometry')
        sample(panel.x+174,panel.y+10,[159,166,172],'white canvas group background')
        sample(b.x+25,b.y+20,[228,238,249],'opaque nested bar faded exactly once')
        assert.deepEqual([c.x,c.y,c.width,c.height],[280,20,220,142],'colored opaque canvas geometry')
        assert.deepEqual([ct.x,ct.y,ct.width,ct.height],[304,44,160,54],'colored opacity tile geometry')
        sample(c.x+5,c.y+5,[32,64,96],'colored untouched canvas')
        sample(ct.x+145,ct.y+45,[136,143,168],'colored canvas group background')
        const glyph=(id,want,clip)=>{
          const rect=f.boxes[id]
          let count=0
          for(let y=Math.max(Math.ceil(rect.y),Math.ceil(clip.y));y<Math.min(Math.floor(rect.y+rect.height),Math.floor(clip.y+clip.height));y++){
            for(let x=Math.max(Math.ceil(rect.x),Math.ceil(clip.x));x<Math.min(Math.floor(rect.x+rect.width),Math.floor(clip.x+clip.width));x++){
              if(near(pixel(x,y),want))count++
            }
          }
          assert.ok(count>=4,'missing full-coverage glyph ink '+id+' expected '+want+' count '+count)
        }
        glyph('whiteText',[255,255,255],panel)
        glyph('colorText',[132,103,148],ct)
      }
      if(name==='round-targets'){
        const markerX=[20,36,36,136,136,36,196,256,256,256][i]
        const rearOffset=i>=2&&i<9?88:0
        const frontOffset=i>=4&&i<8?88:0
        for(const key of ['rear','front']){
          const box=f.boxes[key]
          assert.deepEqual([box.x,box.y,box.width,box.height],[20,20,220,150],key+' fixed rounded pane')
        }
        assert.deepEqual(f.scrollers?.rear,{offset:[0,rearOffset],client:[220,150],extent:[220,238]},'rear exact independent scrollport')
        assert.deepEqual(f.scrollers?.front,{offset:[0,frontOffset],client:[220,150],extent:[220,238]},'front exact independent scrollport')
        for(const [key,offset] of [['backline',rearOffset],['topline',frontOffset]]){
          const box=f.boxes[key]
          assert.deepEqual([box.x,box.y,box.width,box.height],[90,119-offset,80,12],key+' exact scrolled band')
        }
        const mark=f.boxes.mark
        assert.deepEqual([mark.x,mark.y,mark.width,mark.height],[markerX,204,32,22],'exact click target marker')
        const png=PNG.sync.read(readFileSync(join(dir,f.file)))
        const at=(x,y)=>{
          assert.ok(x>=0&&y>=0&&x<png.width&&y<png.height,'rounded target sample outside viewport')
          const j=(y*png.width+x)*4
          return [...png.data.subarray(j,j+3)]
        }
        // Interior samples well away from antialiased diagonals: paint
        // must match the pointer target, not merely move the marker.
        assert.deepEqual(at(markerX+16,215),[145,54,114],'actual click target marker paint')
        assert.deepEqual(at(24,24),[141,205,214],'top-left rounded cutout reveals rear')
        assert.deepEqual(at(234,26),[24,56,76],'top-right square front')
        assert.deepEqual(at(236,166),[141,205,214],'bottom-right rounded cutout reveals rear')
        assert.deepEqual(at(283,67),[69,138,149],'small rounded overlay cutout')
        assert.deepEqual(at(300,84),[23,66,87],'small rounded overlay interior')
      }
      const checkpoint=name==='live-size'?'CP24':name==='aligned-items'||name==='wrapped-text'?'CP28b':name==='ipc-layout'||name==='ipc-primary'||name==='svg-definitions'?'CP31':name==='font-fallback'?'CP34':name==='list-markers'?'CP35':name==='cp37-edges'?'CP37':name==='cp39-corners'?'CP39':name==='cp40-opacity'?'CP40':name==='round-targets'?'CP43':'CP21'
      console.log('PASS native '+checkpoint+' '+JSON.stringify({name,step:st.id,checks:st.checks.length,scroll:f.scroll,clicks:f.clicks,wheels:f.wheels}))
    }
  }catch(error){
    // Only these authored synthetic fixtures; never export their temp HOME,
    // process environment, application stdout, or arbitrary files.
    if(process.env.EMOON_CP21_FAILURE_DIR){
      try{
        const out=join(resolve(process.env.EMOON_CP21_FAILURE_DIR),name)
        mkdirSync(out,{recursive:true})
        writeFileSync(join(out,'failure.json'),JSON.stringify({name,message:String(error.message),trace},null,2))
        for(const frame of trace?.steps??[]){
          if(!/^cp21-[a-zA-Z0-9_-]+\.png$/.test(frame.file))throw Error('unexpected frame filename')
          copyFileSync(join(dir,frame.file),join(out,frame.file))
        }
      }catch(saveError){ console.error('Unable to preserve authored fixture evidence:',saveError.message) }
    }
    throw error
  }finally{rmSync(dir,{recursive:true,force:true})}
}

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
const names=['grid-labels','page-offsets','resize-scroll','color-wheels','live-size','aligned-items','wrapped-text','ipc-layout','ipc-primary','svg-definitions','font-fallback','list-markers','cp37-edges','cp39-corners','cp40-opacity','round-targets','corner-shapes','cp49-overflow-svg','cp51-class-baseline','cp52-has-cache','cp55-relative-selectors','cp56-fractional-svg','cp58-image-sizing','cp61-svg-viewport','cp65-backdrop-ink','cp66-resize-observer','resize-page','cp94-reveal','cp94-layout','cp97-body-hit','cp98-positioned-overflow','cp100-button-controls','cp100-generated-targets','cp102-translated-overflow','cp103-visibility','cp108-point-viewport','cp110-rtl-wheel','cp112-reverse-column','cp115-fractional-overflow','cp117-mask-clip','cp118-static-owner','cp118-static-gutter']
for(const name of names){
  const root=resolve(import.meta.dirname,'../examples')
  const raw=JSON.parse(readFileSync(join(root,name+'.json'),'utf8'))
  // Require a renderer-written marker before sending the first input.
  if(name==='grid-labels') raw.steps[0].ready.push('empty')
  if(name==='page-offsets'||name==='resize-scroll'||name==='resize-page'){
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
  let trace, startupStderr=""
  try{
    const app=name==='ipc-primary'?resolve(root,'../../../tests/fixtures/app-dir-ipc'):join(root,name==='resize-page'?'page-offsets-app':name+'-app')
    // Only the authored CP52/CP55/CP56 apps need bounded startup diagnostics when
    // they exit before the first native frame; preserve no arbitrary app logs.
    const onStderr=(name==='cp52-has-cache'||name==='cp55-relative-selectors'||name==='cp56-fractional-svg'||name==='cp58-image-sizing'||name==='cp61-svg-viewport'||name==='cp65-backdrop-ink'||name==='cp66-resize-observer'||name==='cp94-layout'||name==='cp94-reveal'||name==='cp97-body-hit'||name==='cp98-positioned-overflow'||name==='cp100-button-controls'||name==='cp100-generated-targets'||name==='cp102-translated-overflow'||name==='cp103-visibility'||name==='cp108-point-viewport'||name==='cp110-rtl-wheel'||name==='cp112-reverse-column'||name==='cp115-fractional-overflow'||name==='cp117-mask-clip'||name==='cp118-static-owner'||name==='cp118-static-gutter')?chunk=>{
      startupStderr=(startupStderr+chunk).slice(-8192)
    }:undefined
    trace=await capture({s,app,engine:'emoon',bin,dir,side:'cp21',onStderr})
    assert.equal(trace.error,undefined,JSON.stringify(trace.error))
    assert.equal(trace.steps.length,s.steps.length)
    let markerOpen, titlePrefix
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
        if(st.action.direction==='left'||st.action.direction==='right'){
          assert.equal(Math.sign(f.lastWheel[2]),st.action.direction==='right'?1:-1)
          assert.equal(f.lastWheel[3],0)
        }else assert.equal(Math.sign(f.lastWheel[3]),st.action.direction==='down'?1:-1)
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
      if(name==='corner-shapes'){
        const square=i>=5&&i<=7,squircle=i>=8&&i<=10
        const rearOffset=i>=2&&i<12?88:0
        const frontOffset=(i>=4&&i<7)||(i>=10&&i<13)?88:0
        const markerX=i===0?20:i<=2?36:136
        for(const key of ['rear','front']){
          const box=f.boxes[key]
          assert.deepEqual([box.x,box.y,box.width,box.height],[20,20,220,150],key+' fixed shape pane')
        }
        assert.deepEqual(f.scrollers?.rear,{offset:[0,rearOffset],client:[220,150],extent:[220,238]},'bevel rear scrollport')
        assert.deepEqual(f.scrollers?.front,{offset:[0,frontOffset],client:[220,150],extent:[220,238]},'shape front scrollport')
        const mark=f.boxes.mark
        assert.deepEqual([mark.x,mark.y,mark.width,mark.height],[markerX,204,32,22],'shape click marker')
        const png=PNG.sync.read(readFileSync(join(dir,f.file)))
        const at=(x,y)=>{
          assert.ok(x>=0&&y>=0&&x<png.width&&y<png.height,'shape sample outside viewport')
          const j=(y*png.width+x)*4;return [...png.data.subarray(j,j+3)]
        }
        assert.deepEqual(at(34,34),square||squircle?[24,56,76]:[141,205,214],'shape cutout paint matches target')
        assert.deepEqual(at(22,22),square?[24,56,76]:[141,205,214],'square limit differs from both curved contours')
        assert.deepEqual(at(60,60),[24,56,76],'shape interior paint')
        assert.deepEqual(at(markerX+16,215),[145,54,114],'shape target marker paint')
        const alpha=f.boxes.alpha,stroke=f.boxes.stroke
        assert.deepEqual([alpha.x,alpha.y,alpha.width,alpha.height],[300,130,100,60],'alpha shape geometry')
        assert.deepEqual([stroke.x,stroke.y,stroke.width,stroke.height],[420,130,100,60],'stroke shape geometry')
        assert.deepEqual(at(302,132),[255,255,255],'alpha bevel cutout')
        assert.ok(at(350,160).every((v,k)=>Math.abs(v-[136,144,153][k])<=1),'alpha center composited exactly once')
        assert.deepEqual(at(470,132),[100,63,136],'opaque superellipse stroke')
        assert.deepEqual(at(470,160),[255,255,255],'hollow superellipse stroke center')
      }
      if(name==='cp49-overflow-svg'){
        const offset=st.id==='down'?80:0
        const pane=f.boxes.pane
        assert.deepEqual([pane.x,pane.y,pane.width,pane.height],[20,20,120,80],'stationary overflow contour')
        assert.deepEqual(f.scrollers?.pane,{offset:[0,offset],client:[120,80],extent:[120,160]},'exact clipped row scrollport')
        for(const [key,y,h] of [['one',20,40],['two',60,80],['three',140,40]]){
          const box=f.boxes[key]
          assert.deepEqual([box.x,box.y,box.width,box.height],[20,y-offset,120,h],'moving row '+key)
        }
        for(const [key,x,w] of [['circle',200,64],['ellipse',300,96]]){
          const box=f.boxes[key]
          assert.deepEqual([box.x,box.y,box.width,box.height],[x,20,w,w],'SVG geometry '+key)
        }
        const png=PNG.sync.read(readFileSync(join(dir,f.file)))
        const at=(x,y)=>{
          assert.ok(x>=0&&y>=0&&x<png.width&&y<png.height,'CP49 sample outside viewport')
          const j=(y*png.width+x)*4;return [...png.data.subarray(j,j+3)]
        }
        for(const [x,y] of [[22,22],[137,22],[22,97],[137,97]])
          assert.deepEqual(at(x,y),[255,255,255],'stationary rounded padding cutout')
        assert.deepEqual(at(80,25),offset?[249,203,115]:[20,50,88],'paint row at top after scroll')
        assert.deepEqual(at(80,75),offset?[106,195,146]:[249,203,115],'paint row at bottom after scroll')
        assert.deepEqual(at(232,52),[255,255,255],'SVG circle hollow center')
        assert.deepEqual(at(206,52),[33,55,89],'SVG circle opaque stroke center')
        assert.deepEqual(at(201,52),[255,255,255],'SVG circle exterior')
        assert.deepEqual(at(348,68),[255,255,255],'SVG ellipse hollow center')
        assert.deepEqual(at(316,68),[33,69,101],'SVG ellipse opaque stroke center')
        assert.deepEqual(at(310,68),[255,255,255],'SVG ellipse exterior')
      }
      if(name==='cp51-class-baseline'){
        const height=Number(process.env.CP51_NORMAL_HEIGHT),delta=Number(process.env.CP51_FIXED_DELTA)
        assert.ok(Number.isSafeInteger(height)&&height>0&&Number.isSafeInteger(delta)&&delta!==0,'actual fallback C reference is required')
        const deck=i<=1||i>=6,wide=i>=4&&i<=6
        const offset=[0,4,0,40,40,65,0,0][i]
        const client=deck?[188,92]:[193,100]
        const itemSize=deck?[260,96]:[120,wide?165:140]
        const extent=[Math.max(client[0],itemSize[0]),Math.max(client[1],itemSize[1])]
        const pane=f.boxes.pane,item=f.boxes.item
        assert.deepEqual([pane.x,pane.y,pane.width,pane.height],[20,20,200,100],'class fixture fixed pane')
        assert.deepEqual([item.x,item.y,item.width,item.height],[20,20-offset,...itemSize],'restored ordered class/media rule')
        assert.deepEqual(f.scrollers?.pane,{offset:[0,offset],client,extent},'class-specific scrollbar and extent')
        const normal=f.boxes.normal,fixed=f.boxes.fixed,title=f.boxes.title
        assert.equal(normal.height,height,'real normal strut height')
        assert.equal(fixed.height,height,'equal fixed line height')
        assert.equal(normal.width,fixed.width,'identical fallback label width')
        assert.equal(normal.y,fixed.y,'equal line top')
        assert.deepEqual([title.x,title.y,title.width,title.height],[20,190,deck?260:wide?70:45,height],'ellipsis line geometry preserved')
        const png=PNG.sync.read(readFileSync(join(dir,f.file)))
        const dark=(x,y)=>{
          const j=(y*png.width+x)*4
          return png.data[j]<120&&png.data[j+1]<140&&png.data[j+2]<160
        }
        const ink=b=>{
          let top=Infinity,count=0
          for(let y=Math.ceil(b.y)-4;y<Math.ceil(b.y+b.height)+4;y++)
            for(let x=Math.ceil(b.x);x<Math.floor(b.x+b.width);x++)
              if(dark(x,y)){top=Math.min(top,y-b.y);count++}
          assert.ok(count>=5,'actual fallback glyph ink')
          return top
        }
        assert.equal(ink(fixed)-ink(normal),delta,'fixed leading versus fallback normal ink baseline')
        // Compare an unchanged leading glyph region through clipping,
        // rather than treating an absence of visible ellipsis as success.
        const prefix=[]
        for(let y=title.y-4;y<title.y+height+4;y++)
          for(let x=title.x;x<title.x+15;x++) prefix.push(dark(x,y))
        assert.ok(prefix.some(Boolean),'actual title ink')
        if(i===0)titlePrefix=prefix
        else assert.deepEqual(prefix,titlePrefix,'unabridged baseline of stable title prefix')
        if(!deck){
          for(let y=title.y-4;y<title.y+height+4;y++)
            for(let x=title.x+title.width;x<title.x+title.width+12;x++)
              assert.equal(dark(x,y),false,'ellipsis must not paint outside its box')
        }
      }
      if(name==='cp52-has-cache'){
        const offsets=[0,100,20,20,20,20,20,0]
        const widths=[180,180,110,180,180,180,180,180]
        const heights=[170,170,90,170,90,170,170,170]
        const [offset,width,height]=[offsets[i],widths[i],heights[i]]
        const pane=f.boxes.pane,part=f.boxes.part,next=f.boxes.next
        assert.deepEqual([pane.x,pane.y,pane.width,pane.height],[20,20,200,70],'fixed relative selector pane')
        assert.deepEqual([part.x,part.y,part.width,part.height],[20,20-offset,width,height],'current relative predicate geometry')
        assert.deepEqual([next.x,next.y,next.width,next.height],[240,20,60,40],'fixed click target')
        assert.deepEqual(f.scrollers?.pane,{offset:[0,offset],client:[200,70],extent:[200,height]},'clamp and restore current scroll extent')
        const png=PNG.sync.read(readFileSync(join(dir,f.file)))
        const at=(x,y)=>{
          assert.ok(x>=0&&y>=0&&x<png.width&&y<png.height,'CP52 sample outside viewport')
          const j=(y*png.width+x)*4;return [...png.data.subarray(j,j+3)]
        }
        const fill=height===170?[118,186,150]:[229,176,107]
        assert.deepEqual(at(80,55),fill,'current descendant selector paint')
        assert.deepEqual(at(170,55),width===180?fill:[230,243,248],'current relative sibling width paint')
        assert.deepEqual(at(215,55),[230,243,248],'fixed pane backdrop beyond content')
        assert.deepEqual(at(80,96),[255,255,255],'scroll clip outside pane')
      }
      if(name==='cp55-relative-selectors'){
        const offsets=[0,100,18,18,18,18,18,18,18,0]
        const widths=[121,121,80,80,121,80,80,80,121,121]
        const heights=[170,170,88,170,88,88,88,88,170,170]
        const mixed=[55,55,24,55,55,55,24,24,55,55]
        const [offset,width,height,mixHeight]=[offsets[i],widths[i],heights[i],mixed[i]]
        for(const [key,box] of [['pane',[20,20,200,70]],['part',[20,20-offset,width,height]],['next',[240,20,60,40]],['mix',[20,130,180,mixHeight]]]){
          const b=f.boxes[key]
          assert.deepEqual([b.x,b.y,b.width,b.height],box,'CP55 exact '+key)
        }
        assert.deepEqual(f.scrollers?.pane,{offset:[0,offset],client:[200,70],extent:[200,height]},'CP55 exact relative scroll clamp')
        const png=PNG.sync.read(readFileSync(join(dir,f.file)))
        const at=(x,y)=>{
          assert.ok(x>=0&&y>=0&&x<png.width&&y<png.height,'CP55 sample outside viewport')
          const j=(y*png.width+x)*4;return [...png.data.subarray(j,j+3)]
        }
        const fill=height===170?[118,186,150]:[229,176,107]
        const mixFill=mixHeight===55?[55,108,152]:[220,228,233]
        assert.deepEqual(at(60,55),fill,'CP55 direct predicate paint')
        assert.deepEqual(at(125,55),width===121?fill:[230,243,248],'CP55 adjacency width paint')
        assert.deepEqual(at(215,55),[230,243,248],'CP55 pane backdrop')
        assert.deepEqual(at(60,96),[255,255,255],'CP55 clipped outside pane')
        assert.deepEqual(at(60,140),mixFill,'CP55 mixed predicate paint')
        assert.deepEqual(at(60,170),mixHeight===55?mixFill:[255,255,255],'CP55 exact mixed height paint')
      }
      if(name==='cp56-fractional-svg'){
        const offsets=[0,40,40,40,0,0,0]
        const xs=[36.5,36.5,36,36.25,36.25,36.5,36.5]
        const ys=[70.5,30.5,30,30.25,70.25,70.5,70.5]
        const dims=[23.5,23.5,23.5,24.75,24.75,23.5,23.5]
        const [offset,x,y,d]=[offsets[i],xs[i],ys[i],dims[i]]
        for(const [key,box] of [['pane',[20,20,160,100]],['glyph',[x,y,d,d]],['ghost',[120.5,30.5-offset,23.5,23.5]],['toggle',[240,20,60,40]]]){
          const b=f.boxes[key]
          assert.deepEqual([b.x,b.y,b.width,b.height],box,'CP56 exact fractional '+key)
        }
        assert.deepEqual(f.scrollers?.pane,{offset:[0,offset],client:[160,100],extent:[160,140]},'CP56 exact scroller')
        const png=PNG.sync.read(readFileSync(join(dir,f.file)))
        const at=(px,py)=>{
          assert.ok(px>=0&&py>=0&&px<png.width&&py<png.height,'CP56 sample outside viewport')
          const j=(py*png.width+px)*4;return [...png.data.subarray(j,j+3)]
        }
        const left=Math.floor(x+.5),top=Math.floor(y+.5)
        const right=Math.floor(x+d+.5),bottom=Math.floor(y+d+.5)
        // The device clip snaps, but the inline rectangle retains its CSS
        // extent. A 23.5px square at an integer origin covers half of the
        // last column and one quarter of the bottom-right pixel. Check the
        // entire snapped box, including fully opaque interior pixels.
        for(let py=top;py<bottom;py++){
          const h=Math.min(1,d-(py-top))
          for(let px=left;px<right;px++){
            const w=Math.min(1,d-(px-left))
            const alpha=Math.round(255*w*h)
            const expected=[37,69,107].map(c=>Math.round(c*alpha/255)+255-alpha)
            assert.deepEqual(at(px,py),expected,'fractional SVG coverage at '+px+','+py)
          }
        }
        for(const [px,py] of [[left-1,top],[right,top],[left,top-1],[left,bottom]])
          assert.deepEqual(at(px,py),[255,255,255],'snapped SVG exterior')
        assert.deepEqual(at(121,31),offset?[255,255,255]:[157,87,46],'negative scrolled SVG correctly clipped')
        assert.deepEqual(at(120,31),[255,255,255],'fractional ghost left exterior')
        assert.deepEqual(at(144,31),[255,255,255],'fractional ghost right exterior')
      }
      if(name==='cp58-image-sizing'){
        const large=i===2||i===3
        const w=large?100:80,h=large?50:40
        const external=[['both',[20,20,w/2,h/2]],['auto',[20,20+h/2,w/2,w/4]],
          ['fixed',[130,20,30,h/2]],['percent',[130,20+h/2,w*.75,28]],
          ['intrinsic',[240,20,w*.75,w*.375]],['wide',[20,100,w*.75,w*.375]],
          ['tall',[130,100,h,h/2]]]
        const inline=['meet','none','left','right','sliceTop','sliceBottom']
        for(const [key,box] of [...external,...inline.map((k,j)=>[k,[20+50*j,170,36,18]]),['toggle',[240,100,60,40]]]){
          const b=f.boxes[key]
          assert.deepEqual([b.x,b.y,b.width,b.height],box,'CP58 exact '+key)
        }
        const png=PNG.sync.read(readFileSync(join(dir,f.file)))
        const at=(x,y)=>{
          assert.ok(x>=0&&y>=0&&x<png.width&&y<png.height,'CP58 sample outside viewport')
          const j=(y*png.width+x)*4;return [...png.data.subarray(j,j+3)]
        }
        const blue=[37,69,107],white=[255,255,255]
        for(const [key,[x,y,bw,bh]] of external){
          const r=Math.floor(x+bw+.5),b=Math.floor(y+bh+.5)
          assert.deepEqual(at(x,y),blue,'CP58 local SVG first pixel '+key)
          assert.deepEqual(at(r-1,b-1),blue,'CP58 local SVG last pixel '+key)
          // Adjacent stacked images may occupy the bottom edge, but the
          // right-hand interior/exterior boundary is authored blank.
          assert.deepEqual(at(r,y+1),white,'CP58 local SVG right exterior '+key)
        }
        const samples=[[2,2,i===1||i===2],[2,2,true],[2,2,true],[33,2,true],[25,14,true],[25,2,false]]
        for(const [j,[x,y,opaque]] of samples.entries()){
          assert.deepEqual(at(20+50*j+x,170+y),opaque?blue:white,'CP58 preserveAspectRatio '+inline[j])
          if(j<4)assert.deepEqual(at(20+50*j+18,186),white,'CP58 unpainted lower half '+inline[j])
        }
      }
      if(name==='cp61-svg-viewport'){
        const d=i===1?23.75:23.5
        for(const [key,box] of [['inline',[20.25,20.5,d,d]],['replaced',[70.25,20.5,d,d]],
          ['turn',[130,20,7.5,7.5]],['masked',[20,90,48,24]],['gradient',[130,90,40,20]],['toggle',[240,20,60,40]]]){
          const b=f.boxes[key]
          assert.deepEqual([b.x,b.y,b.width,b.height],box,'CP61 exact logical '+key)
        }
        const png=PNG.sync.read(readFileSync(join(dir,f.file)))
        const at=(x,y)=>{
          assert.ok(x>=0&&y>=0&&x<png.width&&y<png.height,'CP61 sample outside viewport')
          const j=(y*png.width+x)*4;return [...png.data.subarray(j,j+3)]
        }
        const blue=[37,69,107],white=[255,255,255]
        const composite=alpha=>blue.map(c=>Math.round(c*alpha/255)+255-alpha)
        // The CSS viewport differs but both destination rectangles remain
        // 24x23. Replaced images fit all samples; inline clips 1/2 or 3/4.
        for(let y=21;y<44;y++){
          for(let x=0;x<24;x++){
            assert.deepEqual(at(20+x,y),composite(x===23?(i===1?191:128):255),'CP61 inline logical extent')
            assert.deepEqual(at(70+x,y),blue,'CP61 replaced image fit')
          }
        }
        for(const x of [19,44,69,94])assert.deepEqual(at(x,22),white,'CP61 exact snapped exterior')
        for(const [x,y,a] of [[130,20,128],[137,20,255],[130,27,64],[137,27,128]])
          assert.deepEqual(at(x,y),composite(a),'CP61 quarter-turn coverage')
        for(const [x,y,expected] of [[30,102,white],[48,102,white],[51,102,[184,0,69]],[64,102,[18,0,235]],[67,102,white],
          [164,92,[222,0,31]],[164,107,[31,0,222]],[133,107,[31,0,222]]])
          assert.deepEqual(at(x,y),expected,'CP61 exact mask/gradient alignment')
      }
      if(name==='cp65-backdrop-ink'){
        for(const [key,box] of [['direct',[50,26,142,40]],['nested',[220,26,142,40]],
          ['inner',[260.4375,33,61.125,25]],['canvas',[20,125,224,120]],
          ['colorTile',[44,149,160,54]],['colorText',[56,153,62.6875,38]],
          ['toggle',[425,20,80,40]],['backing',[35,14,338,64]]]){
          const b=f.boxes[key]
          assert.deepEqual([b.x,b.y,b.width,b.height],box,'CP65 exact '+key)
        }
        const png=PNG.sync.read(readFileSync(join(dir,f.file)))
        const at=(x,y)=>{
          assert.ok(x>=0&&y>=0&&x<png.width&&y<png.height,'CP65 sample outside viewport')
          const j=(y*png.width+x)*4;return [...png.data.subarray(j,j+3)]
        }
        const white=[255,255,255],faded=[159,166,172],mixed=[39,129,101]
        for(let y=0;y<160;y++)for(let x=0;x<4;x++)
          assert.deepEqual(at(x,y),[18,52,86],'CP65 all 640 unrelated quads painted')
        assert.deepEqual(at(4,20),white,'CP65 unrelated quads exterior')
        assert.deepEqual(at(175,50),faded,'CP65 exact direct background')
        assert.deepEqual(at(345,50),faded,'CP65 exact nested background')
        assert.deepEqual(at(76,55),i===1?mixed:faded,'CP65 mixed backdrop paint or closed clip')
        assert.deepEqual(at(70,12),i===1?[55,194,136]:i===2?[51,102,170]:white,'CP65 strip or real one-pixel clip')
        assert.deepEqual(at(72,20),i===1?[55,194,136]:white,'CP65 popped clip exterior')
        assert.deepEqual(at(25,130),[32,64,96],'CP65 opaque colored backing')
        assert.deepEqual(at(185,195),[136,143,168],'CP65 colored group background')
        const count=(rect,want)=>{
          let n=0
          for(let y=rect[1];y<rect[3];y++)for(let x=rect[0];x<rect[2];x++){
            const rgb=at(x,y);if(rgb.every((v,j)=>v===want[j]))n++
          }
          return n
        }
        // Exact full coverage is measured in a bounded text region, on
        // the far side of the strip. Mixed/closed cases must not promote
        // partially transparent source ink to full white.
        const direct=[120,33,152,63],nested=[258,33,324,63],colored=[56,158,120,191]
        const directColor=i===1||i===2?[197,202,205]:white
        assert.ok(count(direct,directColor)>=4,'CP65 exact full-coverage direct ink')
        if(i===1||i===2)assert.equal(count(direct,white),0,'CP65 mixed/closed fallback never promotes ink')
        assert.ok(count(nested,white)>=4,'CP65 exact full-coverage span ink')
        assert.ok(count(colored,[132,103,148])>=4,'CP65 exact full-coverage colored ink')
      }
      if(name==='cp66-resize-observer'){
        for(const [key,bounds] of [['pad',[20,20,280,50]],['a',[20,90,120,40]],['b',[160,90,90,40]],['c',[270,90,80,40]]]){
          const b=f.boxes[key]
          assert.deepEqual([b.x,b.y,b.width,b.height],bounds,'CP66 exact '+key)
        }
        const png=PNG.sync.read(readFileSync(join(dir,f.file)))
        for(const [x,y,rgb] of [[25,25,[216,229,247]],[40,110,[170,187,204]],[180,110,[170,204,187]],[290,110,[204,187,170]]]){
          const j=(y*png.width+x)*4
          assert.deepEqual([...png.data.subarray(j,j+3)],rgb,'CP66 unchanged actual paint')
        }
      }
      if(name==='resize-page'){
        assert.deepEqual(f.scroll,[[0,0],[216,276],[184,228],[124,188],[124,228],[124,228],[124,148],[50,100],[50,100],[0,0]][i])
        const flag=f.boxes.flag,panel=f.boxes.panel
        assert.deepEqual([flag.x,flag.y,flag.width,flag.height],[288-f.scroll[0],290-f.scroll[1],56,26])
        assert.deepEqual([panel.x,panel.y,panel.width,panel.height],[20,62,548,202])
      }
      if(name==='cp94-layout'){
        const png=PNG.sync.read(readFileSync(join(dir,f.file)))
        const at=(x,y)=>{const j=(y*png.width+x)*4;return [...png.data.subarray(j,j+3)]}
        assert.deepEqual(at(345,100),i===3||i===4||i===5?[133,69,37]:[66,35,96],'CP94 stacking and hit order')
        assert.deepEqual(at(400,100),[133,69,37],'CP94 inherited clip exterior')
        assert.deepEqual(at(22,20),i<3||i===6?[35,132,114]:[255,255,255],'CP94 viewport-fixed escape / transformed local fallback')
        // A transform on the outer wrapper contains the fixed box. Its
        // intervening static port scrolls independently of the fixed box.
        assert.deepEqual(f.scrollers.port.offset,[0,i===5?70:0],'CP94 scroll the intervening port')
        assert.deepEqual([f.boxes.pin.x,f.boxes.pin.y],i<3||i===6?[10,8]:[70,108],'CP94 fixed containing block')
        if(i>=3&&i<=5) assert.deepEqual(at(120,124),[35,132,114],'CP94 locally fixed paint')
        assert.equal(f.boxes.text.width,i<3||i===6?120:180,'CP94 synchronous sheet width')
        assert.deepEqual([f.boxes.sticky.x,f.boxes.sticky.y],i===5?[333,188]:[362,214])
      }
      if(name==='cp94-reveal'){
        assert.deepEqual(f.scroll,[[0,0],[0,0],[744,524],[0,0],[0,0]][i])
        if(i===2){
          const goal=f.boxes.goal,png=PNG.sync.read(readFileSync(join(dir,f.file)))
          assert.deepEqual([goal.x,goal.y,goal.width,goal.height],[0,0,62,32])
          const j=(3*png.width+3)*4
          assert.deepEqual([...png.data.subarray(j,j+3)],[35,132,114],'CP94 target visible outside fixed controls')
        }
      }
      if(name==='cp97-body-hit'){
        const tile=f.boxes.tile,button=f.boxes.toggle
        assert.deepEqual([tile.x,tile.y,tile.width,tile.height],[0,0,210,160])
        assert.deepEqual([button.x,button.y,button.width,button.height],[224,12,80,36])
        assert.deepEqual(f.scroll,[0,0])
        const png=PNG.sync.read(readFileSync(join(dir,f.file)))
        for(const [x,y] of [[18,31],[5,8],[90,103],[146,48]]){
          const j=(y*png.width+x)*4
          assert.deepEqual([...png.data.subarray(j,j+3)],[66,35,96],'CP97 identical negative-layer paint under changed hit routing')
        }
      }
      if(name==='cp98-positioned-overflow'){
        const inn=i>=4&&i<=7?85:0,out=i===6||i===7?20:0
        assert.deepEqual(f.scrollers.owner.offset,[0,out])
        assert.deepEqual(f.scrollers.port.offset,[0,inn])
        assert.deepEqual([f.boxes.tile.x,f.boxes.tile.y,f.boxes.tile.width,f.boxes.tile.height],[24,18-out,180,46])
        assert.deepEqual([f.boxes.owner.x,f.boxes.owner.y,f.boxes.owner.width,f.boxes.owner.height],[0,0,155,130])
        assert.deepEqual([f.boxes.front.x,f.boxes.front.y,f.boxes.front.width,f.boxes.front.height],[0,inn+out===0?0:-inn-out,240,70])
        const png=PNG.sync.read(readFileSync(join(dir,f.file)))
        const at=(x,y)=>[...png.data.subarray((y*png.width+x)*4,(y*png.width+x)*4+3)]
        assert.deepEqual(at(40,35-out),inn===0?[133,69,37]:[66,35,96],'CP98 sibling clip and restoration')
        assert.deepEqual(at(120,35-out),[66,35,96],'CP98 escaping layer inside owner')
        assert.deepEqual(at(180,35-out),[255,255,255],'CP98 containing clip exterior')
      }
      if(name==='cp100-button-controls'){
        for(const [id,x,y] of [['native',20,20],['dark',160,20],['disabled',300,20],['script',440,20],['author',20,80],['outset',160,80],['dynamic',300,80],['nested',440,80],['first',20,140],['regular',160,140],['second',300,140]]){
          const b=f.boxes[id];assert.deepEqual([b.x,b.y,b.width,b.height],[x,y,120,42])
        }
        const child=f.boxes.child;assert.deepEqual([child.x,child.y,child.width,child.height],[475,83,50,20])
        const png=PNG.sync.read(readFileSync(join(dir,f.file)))
        const at=(x,y)=>[...png.data.subarray((y*png.width+x)*4,(y*png.width+x)*4+3)]
        const gray=v=>[v,v,v]
        assert.deepEqual(at(30,35),gray(i===1?229:239),'CP100 native face and actual hover')
        assert.deepEqual(at(170,35),gray(107),'CP100 dark native face')
        assert.deepEqual(at(310,35),gray(238),'CP100 disabled face, no hover')
        assert.deepEqual(at(30,95),[16,51,85],'CP100 authored background')
        assert.deepEqual(at(170,95),gray(255),'CP100 author-transparent face')
        assert.deepEqual(at(220,80),gray(168),'CP100 two-pixel authored outset top')
        assert.deepEqual(at(220,121),gray(84),'CP100 authored outset bottom')
        assert.deepEqual(at(310,95),gray(i>=3?238:239),'CP100 dynamic disabled face')
        assert.deepEqual(at(30,155),gray(i===4?229:239),'CP100 first legend remains enabled')
        assert.deepEqual(at(170,155),gray(238),'CP100 fieldset disabled control')
        assert.deepEqual(at(310,155),gray(238),'CP100 second legend disabled control')
      }
      if(name==='cp100-generated-targets'){
        const inn=i>=1?100:0,sy=i>=8?32:0
        assert.deepEqual(f.scrollers.port.offset,[0,inn])
        assert.deepEqual(f.scrollers.svgPort.offset,[0,sy])
        const card=f.boxes.card,open=f.boxes.open,rect=f.boxes.rect
        assert.deepEqual([card.x,card.y,card.width,card.height],[20,160-inn,240,96])
        assert.deepEqual([open.x,open.y,open.width,open.height],[36,176-inn,64,24])
        assert.deepEqual([rect.x,rect.y,rect.width,rect.height],[378,40-sy,72,48])
        const png=PNG.sync.read(readFileSync(join(dir,f.file)))
        const at=(x,y)=>[...png.data.subarray((y*png.width+x)*4,(y*png.width+x)*4+3)]
        assert.deepEqual(at(220,80),i===0?[240,245,247]:[208,230,251],'CP100 generated hit overlay does not alter host paint')
        assert.deepEqual(at(410,sy?35:60),[71,89,128],'CP100 SVG graphic inside viewport')
        assert.deepEqual(at(410,80),[255,255,255],'CP100 SVG viewport excludes overflowing paint')
        assert.deepEqual(at(405,185),i===12||i===13?[133,69,37]:[66,35,96],'CP100 generated display contents paint ordering')
      }
      if(name==='cp102-translated-overflow'){
        const offsets=[[0,0,174,128],[84,36,174,128],[84,36,174,128],[70,28,160,120],[0,0,208,154],[118,62,208,154],[70,28,160,120]]
        const [x,y,w,h]=offsets[Math.min(i,6)]
        assert.deepEqual(f.scrollers.port.offset,[x,y])
        assert.deepEqual(f.scrollers.port.extent,[w,h])
        assert.deepEqual(f.scrollers.port.client,[90,92])
        const tiles=[[34,28],[-50,-8],[-50,-8],[-64,-16],[68,54],[-50,-8],[-64,-16]]
        const t=f.boxes.tile
        assert.deepEqual([t.x,t.y,t.width,t.height],[...tiles[Math.min(i,6)],160,120])
        const ox=i>=7?123:0,oy=i>=7&&i!==9?95:0,ix=i>=7?70:0,iy=i>=7?28:0
        assert.deepEqual(f.scrollers.owner.offset,[ox,oy])
        assert.deepEqual(f.scrollers.owner.extent,[323,255])
        assert.deepEqual(f.scrollers.inner.offset,[ix,iy])
        assert.deepEqual(f.scrollers.inner.extent,[160,120])
        const ot=f.boxes.outerTile
        assert.deepEqual([ot.x,ot.y,ot.width,ot.height],[443-ox,207-oy,56,40])
        const png=PNG.sync.read(readFileSync(join(dir,f.file)))
        const at=(x,y)=>[...png.data.subarray((y*png.width+x)*4,(y*png.width+x)*4+3)]
        assert.deepEqual(at(115,40),[255,255,255],'CP102 translated tile clipped at port edge')
        assert.deepEqual(at(105,105),i===3||i>=6?[240,245,247]:[66,35,96],'CP102 positive/negative translated extent paint')
        assert.deepEqual(at(330,130),i>=7&&i!==9?[133,69,37]:[240,245,247],'CP102 translated absolute child follows actual containing owner')
        assert.deepEqual(at(410,130),[255,255,255],'CP102 translated absolute child clipped outside owner')
      }
      if(name==='cp103-visibility'){
        for(const [id,x,y,w,h] of [['floor',10,10,220,160],['portFloor',250,10,230,156],['hiddenFloor',10,190,220,120],['next',250,320,90,36]]){
          const b=f.boxes[id];assert.deepEqual([b.x,b.y,b.width,b.height],[x,y,w,h])
        }
        if(i>=2&&i<=5||i>=15){
          const b=f.boxes.tile;assert.deepEqual([b.x,b.y,b.width,b.height],[34,28,124,44])
        }
        if(i>=12&&i<=14){
          const b=f.boxes.child;assert.deepEqual([b.x,b.y,b.width,b.height],[34,208,120,48])
        }
        const png=PNG.sync.read(readFileSync(join(dir,f.file)))
        const at=(x,y)=>[...png.data.subarray((y*png.width+x)*4,(y*png.width+x)*4+3)]
        assert.deepEqual(at(54,41),i>=15?[66,35,96]:[180,216,186],'CP103 opacity zero or hidden suppresses ink, not always input')
        assert.deepEqual(at(300,45),[208,230,251],'CP103 invisible negative layer does not paint')
        assert.deepEqual(at(350,45),[208,230,251],'CP103 invisible scroller clip exterior')
        assert.deepEqual(at(54,221),i>=12&&i<=14?[66,35,96]:[180,216,186],'CP103 visible descendant can paint')
        assert.deepEqual(at(111,221),[180,216,186],'CP103 hidden ancestor clips visible descendant')
        for(const [x,y] of [[260,200],[300,215],[260,250],[400,270]])assert.deepEqual(at(x,y),[255,255,255],'CP103 invisible control chrome and marker area')
        assert.deepEqual(f.scroll,[0,0])
      }
      if(name==='cp108-point-viewport'){
        const two=i===7,bars=i===6||two,wrap=f.boxes.wrap,pin=f.boxes.pin
        assert.deepEqual([wrap.x,wrap.y,wrap.width,wrap.height],[two?-5:0,two?-35:0,90,80])
        assert.deepEqual([pin.x,pin.y,pin.width,pin.height],[bars?637:652,40,8,20])
        const png=PNG.sync.read(readFileSync(join(dir,f.file)))
        const at=(x,y)=>[...png.data.subarray((y*png.width+x)*4,(y*png.width+x)*4+3)]
        assert.deepEqual(at(500,220),bars?[77,182,169]:[129,53,71],'CP108 canvas propagation and root color')
        assert.deepEqual(at(150,25),bars?[129,53,71]:[66,35,96],'CP108 negative layer paint ordering')
        assert.deepEqual(at(25,25),[208,230,251],'CP108 transparent top layer preserves underlying paint')
        assert.deepEqual(at(bars?640:655,45),[77,182,169],'CP108 fixed pin follows usable viewport')
      }
      if(name==='cp110-rtl-wheel'){
        const page=[0,0,0,0,0,-120,-170,-170,0,0][i]
        const offset=[0,-120,-120,-120,-210,-210,-210,-90,0,0][i]
        const lane=[230,350,350,350,440,560,610,490,550,230][i]
        const shrunk=i===8,p=f.boxes.port,b=f.boxes.lane
        assert.deepEqual(f.scroll,[page,0],'CP110 signed page scroll')
        assert.deepEqual(f.scrollers.port,{offset:[offset,0],client:[220,shrunk?90:75],extent:[shrunk?220:430,shrunk?90:75]},'CP110 signed port scroll')
        assert.deepEqual([p.x,p.y,p.width,p.height],[440-page,0,220,90])
        assert.deepEqual([b.x,b.y,b.width,b.height],[lane,0,shrunk?110:430,30])
        const png=PNG.sync.read(readFileSync(join(dir,f.file)))
        const at=(x,y)=>[...png.data.subarray((y*png.width+x)*4,(y*png.width+x)*4+3)]
        if(i===0||i===9){
          assert.deepEqual(at(625,82),[139,139,139],'CP110 RTL thumb starts at right')
          assert.deepEqual(at(470,82),[252,252,252],'CP110 unoccupied left track')
        }else if(i===1||i===2||i===3||i===4){
          assert.deepEqual(at(510,82),[139,139,139],'CP110 signed offset moves thumb left')
          assert.deepEqual(at(630,82),[252,252,252],'CP110 unoccupied right track')
        }
        if(shrunk)assert.deepEqual(at(500,82),[208,230,251],'CP110 shrink removes horizontal bar')
      }
      if(name==='cp112-reverse-column'){
        const outer=[35,35,35,0,0,0,0,0,0,0,0,0][i]
        const offset=[0,-120,-122,-122,-122,-2,0,-116,0,0,-120,-120][i]
        const lane=[-157,-37,-35,0,0,-120,-122,-6,94,-122,-2,-2][i]
        const shrunk=i===8,p=f.boxes.port,b=f.boxes.lane,g=f.boxes.goal
        assert.deepEqual(f.scroll,[0,0])
        assert.deepEqual(f.scrollers.outer,{offset:[0,outer],client:[265,190],extent:[265,524]},'CP112 nested chain')
        assert.deepEqual(f.scrollers.port,{offset:[0,offset],client:[shrunk?200:185,164],extent:[shrunk?200:185,shrunk?164:286]},'CP112 signed port clamp')
        assert.deepEqual([p.x,p.y,p.width,p.height],[0,outer===0?0:-outer,200,164])
        assert.deepEqual([b.x,b.y,b.width,b.height],[0,lane,144,shrunk?70:286])
        assert.deepEqual([g.x,g.y,g.width,g.height],[4,lane+6,50,24])
        const png=PNG.sync.read(readFileSync(join(dir,f.file)))
        const at=(x,y)=>[...png.data.subarray((y*png.width+x)*4,(y*png.width+x)*4+3)]
        if(i===0){
          assert.deepEqual(at(192,105),[139,139,139],'CP112 bottom-origin thumb at bottom')
          assert.deepEqual(at(192,10),[252,252,252],'CP112 initial top track')
        }else if(i===1||i===2){
          assert.deepEqual(at(192,35),[139,139,139],'CP112 upward wheel moves thumb up')
          assert.deepEqual(at(192,105),[252,252,252],'CP112 initial bottom track')
        }else if(i===3||i===4||i===7||i>=10){
          assert.deepEqual(at(192,30),[139,139,139],'CP112 top-origin clamp thumb')
          assert.deepEqual(at(192,145),[252,252,252],'CP112 unoccupied lower track')
        }else if(i===5||i===6||i===9){
          assert.deepEqual(at(192,120),[139,139,139],'CP112 reverse wheel restores bottom thumb')
          assert.deepEqual(at(192,30),[252,252,252],'CP112 unoccupied upper track')
        }else if(shrunk)assert.deepEqual(at(192,100),[208,230,251],'CP112 shrink removes scrollbar')
        if(i===3||i===4||i>=10)assert.deepEqual(at(22,14),[66,35,96],'CP112 revealed target ink')
      }
      if(name==='cp115-fractional-overflow'){
        const modes=[0,1,2,2,2,3,4,5,6,7,8,9],m=modes[i]
        const expected=[[0,0,200,301,164,287,-100.5,-38.5],[1,1,200,301,164,287,-101.5,-39.5],[-100,-122,200,301,164,287,-0.5,83.5],[0,0,200,301,164,287,-100.5,-38.5],[0,0,200,300,164,286,-100,-38],[-100,-122,200,300,164,286,0,84],[1,1,200,301,164,287,-101.5,-39.5],[0,0,200,300,164,286,-100.25,-38.25],[-100,-122,200,301,164,287,-0.75,83.25],[1,1,200,301,164,287,-101.75,-39.75]]
        const [sx,sy,cw,sw,ch,sh,rx,cy]=expected[m],fraction=[.5,.5,.5,.5,0,0,.5,.25,.75,.75][m]
        const rect=b=>[b.x,b.y,b.width,b.height]
        assert.deepEqual(rect(f.boxes.left),[0,0,200,84])
        assert.deepEqual(rect(f.boxes.bottom),[0,84,180,164])
        assert.deepEqual(rect(f.boxes.row),[rx,0,300+fraction,68])
        assert.deepEqual(rect(f.boxes.column),[0,cy,146,286+fraction])
        assert.deepEqual(f.scrollers.left,{offset:[sx,0],client:[cw,84],extent:[sw,84]})
        assert.deepEqual(f.scrollers.bottom,{offset:[0,sy],client:[180,ch],extent:[180,sh]})
        const png=PNG.sync.read(readFileSync(join(dir,f.file)))
        const at=(x,y)=>[...png.data.subarray((y*png.width+x)*4,(y*png.width+x)*4+3)]
        assert.deepEqual(at(10,20),[66,35,96],'CP115 actual horizontal lane')
        assert.deepEqual(at(10,110),[22,71,55],'CP115 actual vertical lane')
        assert.deepEqual(at(205,20),[255,255,255],'CP115 no paint outside hidden port')
      }
      if(name==='cp117-mask-clip'){
        const modes=[0,0,0,1,1,2,2,3,3,4,4,5,5,6,6,7,8,9,9],mode=modes[i]
        const positions=[[0,0],[0,0],[0,0],[0,0],[29,9],[29,9],[23,3],[0,0],[0,0],[0,0]]
        const pixels=[[[22,[133,69,37]],[23,[66,35,96]],[106,[66,35,96]],[107,[255,255,255]]],[[28,[133,69,37]],[29,[66,35,96]],[100,[66,35,96]],[101,[255,255,255]]],[[118,[66,35,96]]],[[118,[255,255,255]]],[[109,[66,35,96]],[110,[255,255,255]]],[[106,[66,35,96]],[107,[22,71,55]]],[[106,[66,35,96]],[107,[22,71,55]]],[[28,[133,69,37]],[29,[66,35,96]],[100,[66,35,96]],[101,[255,255,255]]],[[19,[133,69,37]],[20,[66,35,96]],[109,[66,35,96]],[110,[255,255,255]]],[[3,[66,35,96]],[110,[66,35,96]]]]
        const rect=b=>[b.x,b.y,b.width,b.height]
        assert.deepEqual(rect(f.boxes.base),[20,0,90,80])
        assert.deepEqual(rect(f.boxes.cover),[0,0,68,80])
        assert.deepEqual(rect(f.boxes.tile),[...positions[mode],120,64])
        assert.deepEqual(f.scroll,[0,0])
        if(mode===4||mode===5||mode===6){
          assert.deepEqual(f.scrollers.base,{offset:[0,0],client:[84,74],extent:[mode===6?120:126,74]},'CP117 flow vs raised geometry')
        }else assert.equal(f.scrollers?.base,undefined,'CP117 mask does not create a scrollport')
        const png=PNG.sync.read(readFileSync(join(dir,f.file)))
        const at=(x,y)=>[...png.data.subarray((y*png.width+x)*4,(y*png.width+x)*4+3)]
        for(const [px,color] of pixels[mode])assert.deepEqual(at(px,25),color,'CP117 mask paint at '+px)
      }
      if(name==='cp118-static-owner'||name==='cp118-static-gutter'){
        const owner=name==='cp118-static-owner',rect=b=>[b.x,b.y,b.width,b.height]
        const ownerStates=[[0,0,629,28],[0,0,629,28],[1,-37,666,28],[1,-37,666,28],[2,0,629,8],[2,0,629,8],[2,-86,629,8],[2,-86,629,8],[3,0,636,38],[3,0,636,38],[4,-36,636,38],[5,0,8,38],[5,0,8,38],[6,0,635,47],[7,0,636,38],[8,-36,672,38],[8,-36,672,38]]
        const gutterStates=[[0,607,29,24],[0,607,29,24],[1,545,29,24],[1,545,29,24],[2,576,29,24],[2,576,29,24],[3,597.53125,29,27],[3,597.53125,29,27],[4,608,29,24],[4,608,29,24],[5,551,29,79],[5,551,29,79],[6,606,29,24],[6,606,29,24]]
        const pixels=owner?[[[639,33,[66,35,96]]],[[639,33,[66,35,96]]],[[639,31,[180,216,186]]],[[639,31,[180,216,186]]],[[639,13,[66,35,96]]],[[639,13,[66,35,96]]],[[639,13,[66,35,96]]],[[639,13,[66,35,96]]],[[646,43,[66,35,96]]],[[646,43,[66,35,96]]],[[646,43,[66,35,96]]],[[18,43,[66,35,96]]],[[18,43,[66,35,96]]],[[645,52,[66,35,96]]],[[646,43,[66,35,96]]],[[639,45,[180,216,186]]],[[639,45,[180,216,186]]]]:[[[617,35,[66,35,96]]],[[617,35,[66,35,96]]],[[555,35,[66,35,96]]],[[555,35,[66,35,96]]],[[586,35,[66,35,96]]],[[586,35,[66,35,96]]],[[607,35,[66,35,96]]],[[607,35,[66,35,96]]],[[618,35,[66,35,96]]],[[618,35,[66,35,96]]],[[561,35,[66,35,96]]],[[561,35,[66,35,96]]],[[616,35,[66,35,96]]],[[616,35,[66,35,96]]]]
        assert.deepEqual(f.scroll,[0,0])
        assert.deepEqual(rect(f.boxes.next),[20,200,100,36])
        if(owner){
          const [mode,sx,tx,ty]=ownerStates[i],extent=mode<3?286:236
          assert.deepEqual(rect(f.boxes.port),[460,20,200,86])
          assert.deepEqual(rect(f.boxes.lane),[660-extent-sx,20,extent,40])
          assert.deepEqual(rect(f.boxes.tile),[tx,ty,24,18])
          assert.deepEqual(f.scrollers.port,{offset:[sx,0],client:[200,71],extent:[extent,71]})
        }else{
          const [,tx,ty,width]=gutterStates[i]
          assert.deepEqual(rect(f.boxes.port),[516,20,144,40])
          assert.deepEqual(rect(f.boxes.tile),[tx,ty,width,18])
          assert.deepEqual(f.scrollers.port,{offset:[0,0],client:[108,19],extent:[108,24]})
        }
        const png=PNG.sync.read(readFileSync(join(dir,f.file)))
        const at=(x,y)=>[...png.data.subarray((y*png.width+x)*4,(y*png.width+x)*4+3)]
        for(const [px,py,color] of pixels[i])assert.deepEqual(at(px,py),color,'CP118 positioned paint/hit at '+px+','+py)
      }
      const checkpoint=name==='live-size'?'CP24':name==='aligned-items'||name==='wrapped-text'?'CP28b':name==='ipc-layout'||name==='ipc-primary'||name==='svg-definitions'?'CP31':name==='font-fallback'?'CP34':name==='list-markers'?'CP35':name==='cp37-edges'?'CP37':name==='cp39-corners'?'CP39':name==='cp40-opacity'?'CP40':name==='round-targets'?'CP43':name==='corner-shapes'?'CP45':name==='cp49-overflow-svg'?'CP49':name==='cp51-class-baseline'?'CP51':name==='cp52-has-cache'?'CP52':name==='cp55-relative-selectors'?'CP55':name==='cp56-fractional-svg'?'CP56':name==='cp58-image-sizing'?'CP58':name==='cp61-svg-viewport'?'CP61':name==='cp65-backdrop-ink'?'CP65':name==='cp66-resize-observer'?'CP66':name==='resize-page'?'CP75':name==='cp94-layout'||name==='cp94-reveal'?'CP94':name==='cp97-body-hit'?'CP97':name==='cp98-positioned-overflow'?'CP98':name==='cp100-button-controls'||name==='cp100-generated-targets'?'CP100':name==='cp102-translated-overflow'?'CP102':name==='cp103-visibility'?'CP103':name==='cp108-point-viewport'?'CP108':name==='cp110-rtl-wheel'?'CP110':name==='cp112-reverse-column'?'CP112':name==='cp115-fractional-overflow'?'CP115':name==='cp117-mask-clip'?'CP117':name==='cp118-static-owner'||name==='cp118-static-gutter'?'CP118':'CP21'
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
        if((name==='cp52-has-cache'||name==='cp55-relative-selectors'||name==='cp56-fractional-svg'||name==='cp58-image-sizing'||name==='cp61-svg-viewport'||name==='cp65-backdrop-ink'||name==='cp66-resize-observer'||name==='cp94-layout'||name==='cp94-reveal'||name==='cp97-body-hit'||name==='cp98-positioned-overflow'||name==='cp100-button-controls'||name==='cp100-generated-targets'||name==='cp102-translated-overflow'||name==='cp103-visibility'||name==='cp108-point-viewport'||name==='cp110-rtl-wheel'||name==='cp112-reverse-column'||name==='cp115-fractional-overflow'||name==='cp117-mask-clip'||name==='cp118-static-owner'||name==='cp118-static-gutter')&&startupStderr)
          writeFileSync(join(out,'startup-stderr.txt'),startupStderr.replace(/[^\x09\x0a\x0d\x20-\x7e\u0080-\uffff]/g,''))
        for(const frame of trace?.steps??[]){
          if(!/^cp21-[a-zA-Z0-9_-]+\.png$/.test(frame.file))throw Error('unexpected frame filename')
          copyFileSync(join(dir,frame.file),join(out,frame.file))
        }
      }catch(saveError){ console.error('Unable to preserve authored fixture evidence:',saveError.message) }
    }
    throw error
  }finally{rmSync(dir,{recursive:true,force:true})}
}

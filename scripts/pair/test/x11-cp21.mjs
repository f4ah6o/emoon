// Actual linked desktop fixtures: exact scenario motion and renderer labels,
// plus local pixel tests for bounded inline SVG artwork. Not stock Electron parity.
import assert from 'node:assert/strict'
import { mkdtempSync, readFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import { PNG } from 'pngjs'
import { capture } from '../capture.mjs'
import { validate } from '../scenario.mjs'
const bin=resolve(process.env.EMOON_BIN)
const point=(f,k)=>k==='$scroll'?f.scroll:f.boxes[k]&&[f.boxes[k].x,f.boxes[k].y]
const names=['grid-labels','page-offsets','resize-scroll','color-wheels','live-size','aligned-items','wrapped-text','ipc-layout','ipc-primary','svg-definitions']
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
  try{
    const app=name==='ipc-primary'?resolve(root,'../../../tests/fixtures/app-dir-ipc'):join(root,name+'-app')
    const trace=await capture({s,app,engine:'emoon',bin,dir,side:'cp21'})
    assert.equal(trace.error,undefined,JSON.stringify(trace.error))
    assert.equal(trace.steps.length,s.steps.length)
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
      const checkpoint=name==='live-size'?'CP24':name==='aligned-items'||name==='wrapped-text'?'CP28b':name==='ipc-layout'||name==='ipc-primary'||name==='svg-definitions'?'CP31':'CP21'
      console.log('PASS native '+checkpoint+' '+JSON.stringify({name,step:st.id,checks:st.checks.length,scroll:f.scroll,clicks:f.clicks,wheels:f.wheels}))
    }
  }finally{rmSync(dir,{recursive:true,force:true})}
}

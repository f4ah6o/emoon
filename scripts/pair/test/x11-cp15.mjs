// Real X11 frame checks for CP15 orientation and overflow fixtures.
// This tests emoon's submitted frame geometry, not Electron screenshot parity.
import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { realpathSync } from 'node:fs'
import { resolve } from 'node:path'
import { frameReader } from '../adapters.mjs'
import { stopGroup, until, withDisplay } from '../x11.mjs'

const bin=realpathSync(process.env.EMOON_BIN)
async function fixture(name,size,probes,run){
  const reader=frameReader()
  const app=resolve(import.meta.dirname,'../examples',name+'-app')
  await withDisplay({locale:'C.UTF-8',steps:[{size}]},undefined,async d=>{
    const child=spawn('stdbuf',['-oL','-eL',bin,'--app-dir',app],{
      cwd:d.home,env:{...d.env,EMOON_TEST_FRAMES:JSON.stringify(probes),EMOON_RENDERER_DIAGNOSTICS:'1'},
      detached:true,stdio:['ignore','pipe','pipe'],
    })
    let error,stdout='',stderr='',last,serial=0,window
    child.on('error',e=>{error=e})
    child.stdout.setEncoding('utf8').on('data',chunk=>{stdout=(stdout+chunk).slice(-8192);reader.feed(chunk)})
    child.stderr.on('data',chunk=>{stderr=(stderr+chunk).slice(-4096)})
    const live=()=>{if(error)throw error;if(child.exitCode!==null||child.signalCode)throw Error('emoon exited')}
    try{
      const xid=await until(name+' window',20000,()=>{live();return d.find(child.pid,size)})
      const frame=async(label,viewport,predicate)=>{
        const v=await until(name+' '+label,15000,()=>{
          live()
          const hits=[...reader.get().values()].filter(f=>f.viewport.every((x,i)=>x===viewport[i]))
          if(hits.length>1)throw Error('ambiguous frame window')
          const f=hits[0]
          if(!f||f.serial<=serial||(window&&f.window!==window))return
          const rows=Object.fromEntries(f.boxes.map(b=>[b.id,b]))
          last={serial:f.serial,viewport,rows,wheels:f.wheels,scroll:f.scroll}
          if(!predicate(f,rows))return
          return {f,rows}
        })
        window=v.f.window;serial=v.f.serial
        return v
      }
      await run({d,xid,frame})
    }catch(e){console.error('CP15 fixture diagnostic',JSON.stringify({name,last,stdout,stderr}));throw e}
    finally{await stopGroup(child)}
  })
}
const geom=id=>({id,text:false})
const txt=id=>({id,text:true})
const signs=['right','down','left','up','again']
const data=['paint','client','offset','border','content','copy']
await fixture('orientation',[530,320],['card',...signs].map(geom).concat(data.map(txt)),async({d,xid,frame})=>{
  const check=async(width,layoutWidth)=>{
    const expected={
      paint:'Bounds 48 x '+layoutWidth,client:'Client '+(layoutWidth-4)+' x 44',
      offset:'Offset '+layoutWidth+' x 48',border:'Border '+layoutWidth+' x 48',
      content:'Content '+(layoutWidth-16)+' x 32',copy:'Copy '+(layoutWidth-4)+' x 44',
    }
    const v=await frame('orientation '+width,[width,320],(f,r)=>
      Object.entries(expected).every(([id,text])=>r[id]?.text===text)&&signs.every(id=>r[id]))
    assert.deepEqual([v.rows.card.width,v.rows.card.height],[48,layoutWidth])
    // The SVG has a yellow square off centre at original (11,22).
    // Verify native X11 pixels at the turn-specific destinations, not
    // visual similarity or only the swapped destination dimensions.
    const sample=[[11,22],[21,11],[52,21],[22,52],[21,11]]
    const expectedSize=[[64,44],[44,64],[64,44],[44,64],[44,64]]
    for(let i=0;i<signs.length;i++){
      const b=v.rows[signs[i]]
      assert.deepEqual([b.width,b.height],expectedSize[i])
    }
    await until('actual rotated SVG marker pixels '+width,15000,()=>{
      const png=d.frame(xid,{size:[width,320],masks:[]})
      return signs.every((id,i)=>{
        const b=v.rows[id], [dx,dy]=sample[i]
        const x=Math.round(b.x+dx),y=Math.round(b.y+dy)
        const j=(y*png.width+x)*4
        return png.data[j]>=240&&png.data[j+1]>=175&&png.data[j+1]<=212&&png.data[j+2]>=55&&png.data[j+2]<=90
      })
    })
    console.log('PASS native orientation '+JSON.stringify({width,layoutWidth,signs:5,expected}))
  }
  await check(530,116)
  d.x('windowsize',xid,436,320);await check(436,96)
  d.x('windowsize',xid,530,320);await check(530,116)
})
await fixture('overflow',[464,360],['active','moving','passive','positioned','track','cell','empty','spill','editors'].map(geom).concat(['line','minimum','editStatus'].map(txt)),async({d,xid,frame})=>{
  const size=[464,360]
  const base=await frame('initial',size,(f,r)=>r.active?.offsets&&r.track?.offsets&&r.line&&r.minimum&&r.cell&&r.moving&&r.editStatus?.text==='0:""')
  assert.deepEqual(base.rows.active.offsets,[0,0])
  assert.deepEqual(base.rows.track.offsets,[0,0])
  assert.equal(base.rows.line.height,34)
  assert.equal(base.rows.minimum.height,60)
  assert.ok(['','\u200b'].includes(base.rows.line.text))
  assert.ok(['','\u200b'].includes(base.rows.minimum.text))
  d.focus(xid)
  let count=base.f.wheels
  for(const [at,button,flow,grid] of [[[72,48],5,27,0],[[84,166],5,27,11],[[84,166],5,27,11],[[84,166],4,27,0],[[72,48],4,0,0]]){
    d.move(xid,at);d.x('click',button);count+=1
    const v=await frame('wheel '+count,size,(f,r)=>f.wheels===count&&r.active?.offsets?.[1]===flow&&r.track?.offsets?.[1]===grid)
    assert.equal(v.rows.moving.y,base.rows.moving.y-flow)
    assert.equal(v.rows.cell.y,base.rows.cell.y-grid)
    assert.equal(v.rows.editors.y,base.rows.editors.y)
    assert.deepEqual(v.f.scroll,[0,0])
    console.log('PASS native overflow '+JSON.stringify({flow,grid,wheels:count}))
  }
  const p=base.rows.line
  d.move(xid,[Math.round(p.x+8),Math.round(p.y+12)]);d.x('click',1)
  d.type('A')
  await frame('empty editor receives real key input',size,(f,r)=>r.line?.text==='A'&&r.editStatus?.text==='1:"A"')
  d.x('key','BackSpace')
  const cleared=await frame('editor empty again',size,(f,r)=>r.editStatus?.text==='2:""'&&['','\u200b'].includes(r.line?.text))
  assert.equal(cleared.rows.line.height,34)
  assert.ok(['','\u200b'].includes(cleared.rows.minimum.text))
  assert.deepEqual(cleared.f.scroll,[0,0])
  console.log('PASS native empty editable key and line geometry')
})

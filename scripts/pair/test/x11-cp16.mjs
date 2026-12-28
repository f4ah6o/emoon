// Real X11 frame checks for CP16 media lines and inset rings fixtures.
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
    }catch(e){console.error('CP16 fixture diagnostic',JSON.stringify({name,last,stdout,stderr}));throw e}
    finally{await stopGroup(child)}
  })
}
const geom=id=>({id,text:false})
const ids=['pane','art','row','line','fixed','other','ring','join','layer','pill']
await fixture('media-lines',[470,252],ids.map(geom),async({d,xid,frame})=>{
  const wide=[470,252],narrow=[390,252]
  const base=await frame('initial',wide,(f,r)=>ids.every(id=>r[id])&&r.pane.offsets)
  assert.deepEqual(base.rows.pane.offsets,[0,0])
  assert.deepEqual([base.rows.art.width,base.rows.art.height],[128,88])
  assert.deepEqual([base.rows.line.width,base.rows.line.height],[64,6])
  assert.equal(base.rows.row.height,23)
  assert.equal(base.rows.fixed.height,23)
  assert.deepEqual(base.f.scroll,[0,0])
  const rgb=hex=>[0,2,4].map(i=>parseInt(hex.slice(i,i+2),16))
  const near=(png,x,y,hex)=>{
    const j=(Math.round(y)*png.width+Math.round(x))*4
    return rgb(hex).every((c,i)=>Math.abs(png.data[j+i]-c)<=4)
  }
  async function pixels(v,size,compact){
    await until('real media and inset ring pixels '+size[0],15000,()=>{
      const png=d.frame(xid,{size,masks:[]})
      const {ring,join,layer,pill,art,line}=v.rows
      const mid=b=>b.x+b.width/2
      const pixel=(x,y)=>{const i=(Math.round(y)*png.width+Math.round(x))*4;return [...png.data.subarray(i,i+3)]}
      const outer=pixel(art.x+12,art.y+44), overlay=pixel(art.x+64,art.y+44)
      // The translucent green foreground composites over the blue SVG
      // gradient; the local accent and inset outlines retain their colors.
      return outer[2]>outer[0]&&overlay[1]>outer[1]+25&&
        near(png,mid(line),line.y+3,'294a73')&&
        near(png,mid(ring),ring.y+2,compact?'a65038':'258b7e')&&
        near(png,mid(ring),ring.y+5,compact?'a65038':'dcebf4')&&
        near(png,mid(ring),ring.y+9,'dcebf4')&&
        near(png,mid(join),join.y+1,'16394c')&&
        near(png,mid(layer),layer.y+1,'245679')&&
        near(png,mid(layer),layer.y+5,'91c5dc')&&
        near(png,mid(pill),pill.y+2,'353f96')
    })
    console.log('PASS native media inset ring pixels '+JSON.stringify({width:size[0],compact}))
  }
  await pixels(base,wide,false)
  d.focus(xid);d.move(xid,[80,80])
  let count=base.f.wheels
  const scroll=async(label,size,button,offset,paneDelta,artDelta,lineDelta,otherDelta)=>{
    d.x('click',button);count++
    const v=await frame(label,size,(f,r)=>f.wheels===count&&r.pane?.offsets?.[1]===offset)
    for(const [id,delta] of [['pane',paneDelta],['art',artDelta],['line',lineDelta],['other',otherDelta]])
      assert.equal(v.rows[id].y,base.rows[id].y+delta,label+' '+id)
    assert.deepEqual(v.f.scroll,[0,0])
    console.log('PASS native media line wheel '+JSON.stringify({label,offset,wheels:count}))
    return v
  }
  await scroll('down',wide,5,6,0,-6,0,0)
  await scroll('edge',wide,5,6,0,-6,0,0)
  d.x('windowsize',xid,390,252)
  const small=await frame('narrow',narrow,(f,r)=>r.pane?.offsets?.[1]===6&&r.row?.height===35)
  for(const [id,delta] of [['pane',12],['art',6],['line',18],['other',42]])
    assert.equal(small.rows[id].y,base.rows[id].y+delta,'narrow '+id)
  assert.deepEqual(small.f.scroll,[0,0])
  await pixels(small,narrow,true)
  await scroll('more',narrow,5,12,12,0,18,42)
  d.x('windowsize',xid,470,252)
  const restored=await frame('wide',wide,(f,r)=>r.pane?.offsets?.[1]===6&&r.row?.height===23)
  for(const [id,delta] of [['pane',0],['art',-6],['line',0],['other',0]])
    assert.equal(restored.rows[id].y,base.rows[id].y+delta,'wide '+id)
  await pixels(restored,wide,false)
  await scroll('home',wide,4,0,0,0,0,0)
})

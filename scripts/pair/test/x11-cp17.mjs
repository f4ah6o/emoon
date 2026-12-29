// Real X11 input and committed geometry/renderer state. Not a pixel parity claim.
import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { realpathSync } from 'node:fs'
import { resolve } from 'node:path'
import { frameReader } from '../adapters.mjs'
import { stopGroup, until, withDisplay } from '../x11.mjs'

const size=[578,348]
const app=resolve(import.meta.dirname,'../examples/nested-app')
const bin=realpathSync(process.env.EMOON_BIN)
const labels=['live','source','mirror','extent','positions','events']
const ids=['panel','tile','mark','shift','edge','home','read',...labels]
const reader=frameReader()
await withDisplay({locale:'C.UTF-8',steps:[{size}]},undefined,async d=>{
  d.x('mousemove',1,1)
  const child=spawn('stdbuf',['-oL','-eL',bin,'--app-dir',app],{
    cwd:d.home,env:{...d.env,EMOON_TEST_FRAMES:JSON.stringify(ids.map(id=>({id,text:labels.includes(id)}))),EMOON_RENDERER_DIAGNOSTICS:'1'},
    detached:true,stdio:['ignore','pipe','pipe']
  })
  let expectedClicks=0,expectedClick=null
  let error,stdout='',stderr='',last,serial=0,window
  child.on('error',e=>{error=e})
  child.stdout.setEncoding('utf8').on('data',chunk=>{stdout=(stdout+chunk).slice(-8192);reader.feed(chunk)})
  child.stderr.on('data',chunk=>{stderr=(stderr+chunk).slice(-4096)})
  const live=()=>{if(error)throw error;if(child.exitCode!==null||child.signalCode)throw Error('emoon exited')}
  try{
    const xid=await until('nested window',20000,()=>{live();return d.find(child.pid,size)})
    const frame=async(label,expected)=>{
      const v=await until(label,15000,()=>{
        live()
        const hits=[...reader.get().values()].filter(f=>f.viewport.every((n,i)=>n===size[i]))
        if(hits.length>1)throw Error('ambiguous frame window')
        const f=hits[0]
        if(!f||f.serial<=serial||(window&&f.window!==window))return
        const rows=Object.fromEntries(f.boxes.map(b=>[b.id,b]))
        last={serial:f.serial,rows,scroll:f.scroll,clicks:f.clicks,lastClick:f.lastClick}
        if(f.clicks!==expectedClicks || JSON.stringify(f.lastClick)!==JSON.stringify(expectedClick))return
        if(!ids.slice(0,7).every(id=>rows[id]))return
        if(!Object.entries(expected).every(([id,text])=>rows[id]?.text===text))return
        return {f,rows}
      })
      serial=v.f.serial;window=v.f.window
      assert.deepEqual(v.f.scroll,[0,0])
      return v
    }
    let v=await frame('ready',{live:'Ready',events:'Events 0 / 0'})
    const base=v.rows
    async function click(id,label,outer,inner,liveText,mirror,events,deltas){
      const p=v.rows[id]
      expectedClicks++
      expectedClick=[Math.round(p.x+p.width/2),Math.round(p.y+p.height/2)]
      d.focus(xid);d.move(xid,expectedClick);d.x('click',1)
      v=await frame(label,{live:'Live '+liveText,source:'Original '+liveText,mirror:'Copy '+mirror,
        extent:'Copy content 164 x 70',positions:'Offsets '+outer.join(', ')+' / '+inner.join(', '),events:'Events '+events+' / '+events})
      assert.deepEqual(v.rows.panel.offsets,outer)
      assert.deepEqual(v.rows.tile.offsets,inner)
      for(const [id,dx,dy] of [['tile',deltas[0],deltas[1]],['mark',deltas[2],deltas[3]]]){
        assert.equal(v.rows[id].x,base[id].x+dx,label+' '+id+' x')
        assert.equal(v.rows[id].y,base[id].y+dy,label+' '+id+' y')
      }
      console.log('PASS native CP17 '+JSON.stringify({label,outer,inner,events,serial,liveText,mirror}))
    }
    for (const id of ['shift','read']) await click(id,id+' shift',[16,48],[8,10],'58, 50 / 68, 58','100, 102 / 111, 111',1,[-16,-48,-24,-58])
    for (const id of ['edge','read']) await click(id,id+' corner',[76,112],[56,22],'-2, -14 / -40, -18','40, 38 / 51, 47',2,[-76,-112,-132,-134])
    for (const id of ['home','read']) await click(id,id+' home',[0,0],[0,0],'74, 98 / 92, 116','116, 150 / 127, 159',3,[0,0,0,0])
  } catch(e){console.error('CP17 fixture diagnostic',JSON.stringify({last,stdout,stderr}));throw e}
  finally{await stopGroup(child)}
})

// Real X11 frame checks for CP14 gutter and typography fixtures.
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
    }catch(e){console.error('CP14 fixture diagnostic',JSON.stringify({name,last,stdout,stderr}));throw e}
    finally{await stopGroup(child)}
  })
}
const geom=id=>({id,text:false})
await fixture('gutter',[420,296],['pane','head','one','two','three'].map(geom),async({d,xid,frame})=>{
  const base=await frame('initial',[420,296],(f,r)=>r.pane?.offsets&&r.head&&r.three)
  assert.deepEqual(base.rows.pane.offsets,[0,0])
  assert.deepEqual(base.rows.pane.client,[364,264])
  assert.equal(base.rows.head.width,410,'oversized DOM box remains unchanged')
  assert.deepEqual(base.f.scroll,[0,0])
  d.focus(xid);d.move(xid,[80,180])
  let count=base.f.wheels
  for(const [button,offset,ticks] of [[5,120,1],[5,132,1],[4,12,1],[4,0,1]]){
    for(let i=0;i<ticks;i++)d.x('click',button)
    count+=ticks
    const next=await frame('offset '+offset,[420,296],(f,r)=>f.wheels===count&&r.pane?.offsets?.[1]===offset)
    assert.equal(next.rows.head.y,base.rows.head.y)
    assert.equal(next.rows.head.width,410)
    assert.equal(next.rows.three.y,base.rows.three.y-offset)
    assert.deepEqual(next.rows.pane.client,[364,264])
    assert.deepEqual(next.f.scroll,[0,0])
    console.log('PASS native gutter '+JSON.stringify({offset,wheels:count,headY:next.rows.head.y,thirdY:next.rows.three.y}))
  }
})
const labels=['release 1.0.0','開発ツールと設定','Recent documents','Chapter 3の図表','Cafe\u0301 window','Plot timeline','Reading preferences']
const textProbe=id=>({id,text:true})
await fixture('typography',[704,418],['mode',...labels.flatMap((_,i)=>['direct'+i,'nested'+i])].map(textProbe),async({d,xid,frame})=>{
  const qualify=async(width,mode)=>{
    const result=await frame(mode,[width,418],(f,r)=>r.mode?.text===mode && labels.every((text,i)=>r['direct'+i]?.text===text&&r['nested'+i]?.text===text))
    for(let i=0;i<labels.length;i++){
      const a=result.rows['direct'+i],b=result.rows['nested'+i]
      for(const box of [a,b])assert.ok(box.width>0&&box.height>0)
      // Wrappers must not change inherited text width or vertical leading.
      assert.ok(Math.abs(a.width-b.width)<=1,'direct/nested width mismatch '+i)
      assert.ok(Math.abs(a.height-b.height)<=1,'direct/nested height mismatch '+i)
    }
    console.log('PASS native typography '+JSON.stringify({width,mode,labels:labels.length}))
    return result
  }
  const first=await qualify(704,'Standard')
  d.x('windowsize',xid,568,418)
  const compact=await qualify(568,'Compact')
  assert.equal(compact.rows.nested0.x-first.rows.nested0.x,-64)
  d.x('windowsize',xid,704,418)
  const restored=await qualify(704,'Standard')
  for(let i=0;i<labels.length;i++)for(const prefix of ['direct','nested']){
    const id=prefix+i
    for(const k of ['x','y','width','height'])assert.equal(restored.rows[id][k],first.rows[id][k])
  }
})

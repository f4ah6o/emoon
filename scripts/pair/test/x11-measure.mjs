// Native emoon + embedded V8 + GPU frame evidence for CP11 measure fixture.
import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { realpathSync } from 'node:fs'
import { resolve } from 'node:path'
import { frameReader } from '../adapters.mjs'
import { stopGroup, until, withDisplay } from '../x11.mjs'

const bin = realpathSync(process.env.EMOON_BIN)
const app = resolve(import.meta.dirname, '../examples/measure-app')
const ids = ['stats','boxes','insets','copyData','bar','copyBar']
const reader = frameReader()
const probes = JSON.stringify(ids.map(id=>({id,text:['stats','boxes','insets','copyData'].includes(id)})))
await withDisplay({locale:'C.UTF-8',steps:[{size:[560,400]}]}, undefined, async d=>{
  d.x('mousemove',1,1)
  const child=spawn('stdbuf',['-oL','-eL',bin,'--app-dir',app], {
    cwd:d.home,env:{...d.env,EMOON_TEST_FRAMES:probes,EMOON_RENDERER_DIAGNOSTICS:'1'},
    detached:true,stdio:['ignore','pipe','pipe'],
  })
  let failure, stdout='',stderr='',last
  child.on('error',e=>{failure=e})
  child.stdout.setEncoding('utf8').on('data',chunk=>{stdout=(stdout+chunk).slice(-8192); reader.feed(chunk)})
  child.stderr.on('data',chunk=>{stderr=(stderr+chunk).slice(-4096)})
  const live=()=>{
    if(failure)throw failure
    if(child.exitCode!==null||child.signalCode)throw Error('emoon exited')
  }
  let serial=0, window
  try {
    const xid=await until('measure window',20000,()=>{live(); return d.find(child.pid,[560,400])})
    const check=async(label,width,inner,copy,barWidth)=>{
      const f=await until(label,15000,()=>{
        live()
        const hit=[...reader.get().values()].filter(f=>f.viewport[0]===width&&f.viewport[1]===400)
        if(hit.length>1)throw Error('ambiguous measurement window')
        const f=hit[0]
        if(!f||f.serial<=serial||(window&&f.window!==window))return
        const rows=Object.fromEntries(f.boxes.map(b=>[b.id,b]))
        last={serial:f.serial,viewport:f.viewport,rows}
        // Readiness is renderer-generated text, not a raw HTML initial frame.
        if(rows.stats?.text!==inner||rows.boxes?.text!=='Border 224 / client 220 x 84'||
           rows.insets?.text!=='Inset 2, 2 / 184 x 28'||rows.copyData?.text!==copy)return
        return f
      })
      window=f.window
      serial=f.serial
      const bar=f.boxes.find(b=>b.id==='bar')
      assert.ok(bar,'measure bar must be present in committed frame')
      assert.equal(bar.width,barWidth,'painted bar width must reflect observer content width')
      console.log('PASS native measure '+label+' '+JSON.stringify({viewport:f.viewport,serial,inner,copy}))
    }
    await check('initial',560,'Inner 192 x 64 at 14, 10','Copy content width 92 px',192)
    d.x('windowsize',xid,460,400)
    await check('padding change',460,'Inner 172 x 52 at 24, 16','Copy content width 92 px',172)
    d.x('windowsize',xid,400,400)
    await check('hidden copy',400,'Inner 172 x 52 at 24, 16','Copy content width 0 px',172)
    d.x('windowsize',xid,560,400)
    await check('restored copy',560,'Inner 192 x 64 at 14, 10','Copy content width 92 px',192)
  } catch(error){
    console.error('measure diagnostic',JSON.stringify({last,stdout,stderr}))
    throw error
  } finally {await stopGroup(child)}
})

// Actual X11 + embedded V8 + emoon renderer fixture; not a synthetic DOM test.
// Run on the CI Fiddle runtime after the real libnode link.
import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { realpathSync } from 'node:fs'
import { resolve } from 'node:path'
import { frameReader } from '../adapters.mjs'
import { stopGroup, until, withDisplay } from '../x11.mjs'

const bin = realpathSync(process.env.EMOON_BIN)
const app = resolve(import.meta.dirname, '../../../tests/fixtures/app-dir-pointer-leave')
const reader = frameReader()
const aSize = [240, 200], bSize = [200, 180]
const probes = JSON.stringify([{id:'status',text:true},{id:'target',text:false}])
await withDisplay({locale:'C.UTF-8',steps:[{size:[900,650]}]}, undefined, async d => {
  d.x('mousemove',800,600) // park before either window is mapped
  const child = spawn('stdbuf', ['-oL','-eL',bin,'--app-dir',app], {
    cwd:d.home, env:{...d.env,EMOON_TEST_FRAMES:probes,EMOON_RENDERER_DIAGNOSTICS:'1'}, detached:true,
    stdio:['ignore','pipe','pipe'],
  })
  let failure, stderr = '', stdout = ''
  const recent = new Map()
  child.on('error', error => { failure = error })
  child.stdout.setEncoding('utf8').on('data', chunk => {
    stdout = (stdout + chunk).slice(-8192)
    reader.feed(chunk)
  })
  child.stderr.on('data', chunk => { stderr = (stderr + chunk).slice(-4096) })
  const live = () => {
    if (failure) throw failure
    if (child.exitCode !== null || child.signalCode) throw Error('emoon stopped: '+stderr)
  }
  function state(size) {
    live()
    const f = [...reader.get().values()].find(f=>f.viewport.every((v,i)=>v===size[i]))
    const row = f?.boxes.find(b=>b.id==='status')
    const m = row?.text?.match(/^(inside|outside):(\d+):(\d+):(\d+):(-?\d+):(-?\d+)$/)
    if (f) recent.set(size.join('x'), {window:f.window, serial:f.serial, status:row?.text,target:f.boxes.find(b=>b.id==='target')})
    return m && { serial:f.serial, inside:m[1]==='inside', enters:+m[2], leaves:+m[3], moves:+m[4], x:+m[5], y:+m[6] }
  }
  const waitState = (label,size,predicate) => until(label, 12000, ()=>{
    const value=state(size)
    return value && predicate(value) && value
  })
  // Wait for a settled, renderer-ready snapshot after mapping/positioning.
  // Three consecutive identical observed frames avoid using an intermediate
  // hover transition as the baseline.
  const baseline = (label,size) => {
    let previous='', consecutive=0
    return waitState(label,size,s=>{
      const key=JSON.stringify(s)
      consecutive=!s.inside&&key===previous ? consecutive+1 : 0
      previous=key
      return !s.inside&&consecutive>=2
    })
  }
  const rootPosition = () => Object.fromEntries(d.x('getmouselocation','--shell').split('\n').map(line=>line.split('=')))
  const moveRoot = (x,y) => {
    d.x('mousemove',x,y)
    const pos=rootPosition()
    assert.deepEqual([Number(pos.X),Number(pos.Y)],[x,y], 'actual X11 root pointer position')
  }
  const place = (id,x,y) => {
    d.x('windowmove',id,x,y)
    const info=Object.fromEntries(d.x('getwindowgeometry','--shell',id).split('\n').map(line=>line.split('=')))
    assert.deepEqual([Number(info.X),Number(info.Y)],[x,y], 'actual X11 window origin')
  }
  let a,b
  try {
    a=await until('window A',20000,()=> {live();return d.find(child.pid,aSize)})
    b=await until('window B',20000,()=> {live();return d.find(child.pid,bSize)})
    // Park the pointer on the desktop while placing the two windows.
    moveRoot(800,600)
    place(a,100,100)
    place(b,400,100)
    const a0=await baseline('A initial',aSize)
    const b0=await baseline('B initial',bSize)
    moveRoot(130,130)
    await waitState('enter A',aSize,s=>s.serial>a0.serial&&s.inside&&s.enters===a0.enters+1)
    moveRoot(131,131)
    const a1=await waitState('A motion observed',aSize,s=>s.serial>a0.serial&&s.inside&&s.x===31&&s.y===31)
    moveRoot(800,600)
    const a2=await waitState('A to desktop',aSize,s=>!s.inside&&s.leaves===a1.leaves+1)
    assert.deepEqual([a2.x,a2.y],[700,500])
    assert.equal(a2.moves,a1.moves,'native leave is not a phantom pointer move')
    console.log('PASS native A -> desktop exact coordinates and hover clear')
    moveRoot(130,130)
    const a3=await waitState('re-enter A',aSize,s=>s.inside&&s.enters===a1.enters+1)
    moveRoot(430,130)
    const a4=await waitState('A to B leave',aSize,s=>!s.inside&&s.leaves===a3.leaves+1)
    const b1=await waitState('B enter',bSize,s=>s.inside&&s.enters===b0.enters+1)
    assert.deepEqual([a4.x,a4.y],[330,30])
    console.log('PASS native A -> B independent hover ownership')
    moveRoot(160,160)
    const a5=await waitState('A third enter',aSize,s=>s.inside&&s.enters===a3.enters+1)
    await waitState('B leave',bSize,s=>!s.inside&&s.leaves===b1.leaves+1)
    // Cover the stationary pointer: the X11 leave coordinates are inside
    // A, but its hover must be cleared, not restored by the next layout.
    place(b,140,140)
    d.x('windowraise',b)
    const a6=await waitState('covered A leave',aSize,s=>!s.inside&&s.leaves===a5.leaves+1)
    assert.deepEqual([a6.x,a6.y],[60,60])
    await waitState('covering B enter',bSize,s=>s.inside)
    console.log('PASS native stationary inside-bounds occlusion clear')
    // Resizing covered A triggers layout; leave must remain cleared.
    d.x('windowsize',a,250,210)
    const after=await waitState('covered A resized',[250,210],s=>!s.inside)
    assert.equal(after.leaves,a6.leaves)
    assert.equal(after.enters,a6.enters)
    console.log('PASS native resize after leave cannot revive hover')
    // The implicit mouse grab must not clear hover merely on press/release,
    // but moving the pointer to the desktop must clear it by release.
    place(b,400,100)
    moveRoot(130,130)
    const grabbed=await waitState('before button grab',[250,210],s=>s.inside)
    d.x('mousedown',1)
    d.x('mouseup',1)
    moveRoot(132,132) // ensure the event stream progressed past button release
    const same=await waitState('stationary button release',[250,210],s=>s.inside&&s.x===32&&s.y===32)
    assert.equal(same.leaves,grabbed.leaves)
    d.x('mousedown',1)
    moveRoot(800,600)
    d.x('mouseup',1)
    await waitState('drag outside and release',[250,210],s=>!s.inside&&s.leaves===same.leaves+1)
    console.log('PASS native button grab has no false stationary leave and clears after exit')

  } catch (error) {
    const observe = fn => { try { return fn() } catch (e) { return String(e) } }
    console.error('pointer-leave diagnostic', JSON.stringify({recent:[...recent],pointer:observe(rootPosition),windows:[a,b].filter(Boolean).map(id=>observe(()=>d.x('getwindowgeometry','--shell',id))),stdout,stderr}))
    throw error
  } finally {
    await stopGroup(child)
  }
})

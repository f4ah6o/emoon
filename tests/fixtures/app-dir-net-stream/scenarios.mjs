import assert from 'node:assert/strict'
import { Writable } from 'node:stream'
import { pipeline } from 'node:stream/promises'
import { once } from 'node:events'
import { setTimeout as delay } from 'node:timers/promises'

export async function verify(net, base) {
  const make = (path, options = {}) => net.request({url: base + path, ...options})
  const response = req => {
    const result = once(req, 'response').then(([res]) => res)
    req.end()
    return result
  }
  {
    const req = make('/chunks')
    const events = []
    req.on('close', () => events.push('close'))
    const closed = once(req, 'close')
    const res = await response(req)
    assert.equal(res.statusCode, 206)
    assert.equal(res.headers['x-fixture'], 'stream')
    assert.equal(typeof res.pipe, 'function', 'IncomingMessage.pipe must exist')
    let parts = []
    let first
    const writing = new Promise(resolve => first = resolve)
    let release
    const gate = new Promise(resolve => release = resolve)
    const sink = new Writable({ highWaterMark: 1, write(chunk, _, cb) {
      assert.ok(Buffer.isBuffer(chunk))
      parts.push(Buffer.from(chunk))
      if (parts.length === 1) { first(); gate.then(() => cb()) } else cb()
    }})
    res.on('end', () => events.push('end'))
    const completed = pipeline(res, sink)
    await writing
    assert.deepEqual(Buffer.concat(parts), Buffer.from([0, 255, 128]))
    assert.equal(res.isPaused(), true)
    // Signal the server that the first bytes were observed before it releases
    // the second chunk. A response buffered to EOF deadlocks and fails.
    const ack = await response(make('/release')); ack.resume(); await once(ack,'end')
    await delay(80)
    assert.equal(parts.length, 1)
    release()
    await completed
    await closed
    assert.deepEqual(Buffer.concat(parts), Buffer.from([0,255,128,10,42]))
    assert.deepEqual(events, ['end', 'close'])
    req.abort()
    req.on('error', () => events.push('late-error'))
    assert.equal(req.write('late'), false)
    await delay(0)
    assert.deepEqual(events, ['end', 'close'])
    console.log('NET_STREAM pipe delayed bytes/backpressure PASS')
  }
  {
    const req = make('/echo', {method:'POST',headers:{'X-Probe':'initial'}})
    assert.equal(req.getHeader('x-probe'), 'initial')
    req.setHeader('X-Probe','changed')
    let callbacks = 0
    const result = once(req,'response')
    req.write('ff','hex', () => callbacks++)
    req.end(Buffer.from([0,128]), () => callbacks++)
    const [res] = await result
    const chunks = []
    for await (const chunk of res) chunks.push(chunk)
    assert.equal(res.headers['x-probe'], 'changed')
    assert.deepEqual(Buffer.concat(chunks),Buffer.from([255,0,128]))
    assert.equal(callbacks,2)
    console.log('NET_STREAM write encoding/headers PASS')
  }
  {
    const req = make('/stall')
    let aborts=0, closes=0, responses=0
    req.on('abort',()=>aborts++)
    req.on('close',()=>closes++)
    req.on('response',()=>responses++)
    const closed=once(req,'close')
    req.end()
    const started = await response(make('/stall-started'))
    started.resume(); await once(started, 'end')
    req.abort(); req.abort()
    await closed
    await delay(150)
    assert.deepEqual([aborts,closes,responses],[1,1,0])
    console.log('NET_STREAM abort before response PASS')
  }
  {
    const req = make('/partial')
    const closed=once(req,'close')
    const res=await response(req)
    let aborted=0, ended=0, bytes=0
    res.on('aborted',()=>aborted++)
    res.on('end',()=>ended++)
    res.on('data', data=>{ bytes+=data.length; req.abort() })
    await closed
    await delay(80)
    assert.deepEqual([aborted,ended,bytes],[1,0,3])
    console.log('NET_STREAM abort during response PASS')
  }
  {
    const req = make('/broken')
    let requestErrors=0, closes=0, ended=0, bodyErrors=0
    req.on('error',()=>requestErrors++)
    req.on('close',()=>closes++)
    const closed=new Promise(resolve=>req.once('close',resolve))
    const res=await response(req)
    res.on('error',()=>bodyErrors++)
    res.on('end',()=>ended++)
    const chunks=[]
    let failure
    try { for await (const chunk of res) chunks.push(chunk) }
    catch (error) { failure=error }
    await closed
    assert.ok(failure instanceof Error)
    assert.ok(chunks.length>0 && chunks.every(Buffer.isBuffer))
    assert.deepEqual(Buffer.concat(chunks),Buffer.from('abc'))
    assert.deepEqual([bodyErrors,ended,requestErrors,closes],[1,0,0,1])
    console.log('NET_STREAM body transport error PASS')
  }
  {
    const req = make('/reset')
    const events=[]
    req.on('response',()=>events.push('response'))
    req.on('error',error=>events.push(error instanceof Error ? 'error' : 'invalid-error'))
    const closed=new Promise(resolve=>req.once('close',()=>{events.push('close');resolve()}))
    req.end()
    await closed
    req.abort(); await delay(0)
    assert.deepEqual(events,['error','close'])
    console.log('NET_STREAM pre-response transport error PASS')
  }
}

import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import { readFileSync } from 'node:fs'
import { spawn } from 'node:child_process'
import { once } from 'node:events'
import { fileURLToPath } from 'node:url'
import { verify } from '../fixtures/app-dir-net-stream/scenarios.mjs'
let release, child
let stallArrived
const stallReady = new Promise(resolve=>stallArrived=resolve)
let stalledClosed=0, partialClosed=0
const server=createServer((req,res)=>{
  if (req.url==='/chunks') {
    res.writeHead(206,{'x-fixture':'stream'})
    res.write(Buffer.from([0,255,128]))
    release=()=>res.end(Buffer.from([10,42]))
  } else if (req.url==='/release') {
    assert.ok(release); release(); res.end('ok')
  } else if(req.url==='/echo') {
    res.setHeader('x-probe',req.headers['x-probe']); req.pipe(res)
  } else if(req.url==='/stall') {
    res.on('close',()=>stalledClosed++)
    stallArrived()
  } else if(req.url==='/stall-started') {
    stallReady.then(()=>res.end('started'))
  } else if(req.url==='/partial') {
    res.on('close',()=>partialClosed++)
    res.write(Buffer.from([1,2,3]))
  } else if(req.url==='/broken') {
    res.writeHead(200,{'content-length':'10'}); res.write('abc')
    setTimeout(()=>res.destroy(),100)
  } else if(req.url==='/reset') {
    req.socket.destroy()
  } else {res.writeHead(404); res.end()}
})
const timer=setTimeout(async()=>{
  console.error('NET_STREAM TIMEOUT')
  if(child && child.exitCode===null && child.signalCode===null) {
    const reaped=once(child,'close'); child.kill('SIGKILL'); await reaped
  }
  process.exit(1)
},20000)
try {
  server.listen(0,'127.0.0.1')
  await once(server,'listening')
  const base='http://127.0.0.1:'+server.address().port
  if(process.env.EMOON_BIN || process.env.ELECTRON_BIN) {
    const emoon=process.env.EMOON_BIN
    const fixture=fileURLToPath(new URL('../fixtures/app-dir-net-stream',import.meta.url))
    child=spawn(emoon || process.env.ELECTRON_BIN,emoon?['--app-dir',fixture]:[fixture,'--no-sandbox'],{
      env:{...process.env,EMOON_NET_TEST_URL:base},stdio:['ignore','pipe','pipe']})
    let output=''
    child.stdout.on('data',b=>{ output+=b; process.stdout.write(b) })
    child.stderr.on('data',b=>process.stderr.write(b))
    const [code]=await once(child,'close')
    assert.equal(code,0)
    assert.match(output,/NET_STREAM ALL PASS/)
  } else {
    const p=process.env.NET_SRC || new URL('../../electron_v2/electron_module_js.mbt',import.meta.url)
    const source=readFileSync(p,'utf8').split('\n').filter(l=>l.trimStart().startsWith('#|')).map(l=>l.replace(/^\s*#\|/,'')).join('\n')
    const {createElectronModule}=await import('data:text/javascript;base64,'+Buffer.from(source).toString('base64'))
    await verify(createElectronModule().net,base)
    console.log('NET_STREAM ALL PASS')
  }
  assert.equal(stalledClosed,1,'server saw abort before response')
  assert.equal(partialClosed,1,'server saw abort during body')
} finally {clearTimeout(timer);server.closeAllConnections();server.close()}

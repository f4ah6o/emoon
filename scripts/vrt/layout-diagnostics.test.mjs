import { test } from 'node:test'
import assert from 'node:assert/strict'
import { mkdtempSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { execFileSync, spawn } from 'node:child_process'
import { createInterface } from 'node:readline'
import { once } from 'node:events'
import { fileURLToPath } from 'node:url'

test('concurrent native diagnostic JSON lines exceed PIPE_BUF without mixing', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'emoon-layout-lines-'))
  try {
    const binary = join(dir, 'writer')
    execFileSync(process.env.CC || 'cc', ['-std=c11','-Wall','-Wextra','-Werror','-pthread',
      fileURLToPath(new URL('../../tests/fixtures/layout-diagnostics/concurrent.c', import.meta.url)),
      '-o', binary])
    const child = spawn(binary, [], {stdio: ['ignore','pipe','inherit']})
    const exit = once(child, 'exit')
    const seen = new Set()
    for await (const line of createInterface({input: child.stdout})) {
      assert.ok(line.startsWith('emoon: layout '))
      const [{writer, seq, text}] = JSON.parse(line.slice('emoon: layout '.length))
      assert.ok(writer >= 0 && writer < 4 && seq >= 0 && seq < 60)
      assert.equal(text, String.fromCharCode(97 + writer).repeat(32768))
      assert.ok(!seen.has(writer + ':' + seq))
      seen.add(writer + ':' + seq)
    }
    assert.deepEqual(await exit, [0, null])
    assert.equal(seen.size, 240)
  } finally {
    rmSync(dir, {recursive: true, force: true})
  }
})

test('terminal native IPC diagnostic is observable before process exit even with fully buffered stdout', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'emoon-terminal-lines-'))
  const terminal = 'emoon: ipc preload-settled window=1 document=25 request=448 js_id=420 channel="ipc:chain-report" ok=true type=string\n'
  try {
    const binary = join(dir, 'writer')
    execFileSync(process.env.CC || 'cc',['-std=c11','-Wall','-Wextra','-Werror','-pthread',
      fileURLToPath(new URL('../../tests/fixtures/layout-diagnostics/terminal.c',import.meta.url)),
      '-o',binary])
    for(const mode of ['old','flush']){
      const child=spawn(binary,[mode],{stdio:['pipe','pipe','pipe']})
      const exit=once(child,'exit'),closed=once(child,'close')
      let stdout='',stderr=''
      let readyResolve,lineResolve
      const ready=new Promise(r=>{readyResolve=r}),line=new Promise(r=>{lineResolve=r})
      child.stdout.on('data',chunk=>{stdout+=chunk;if(stdout.includes('\n'))lineResolve()})
      child.stderr.on('data',chunk=>{stderr+=chunk;if(stderr.includes('ready\n'))readyResolve()})
      let timeout
      try{
        await Promise.race([ready,new Promise((_,reject)=>{timeout=setTimeout(()=>reject(Error('writer ready timeout')),3000)})])
        clearTimeout(timeout)
        if(mode==='old'){
          // The child has completed its write and waits for stdin. Old
          // fully buffered stdout cannot expose a complete line yet.
          const premature=await Promise.race([line.then(()=>true),new Promise(r=>{timeout=setTimeout(()=>r(false),100)})])
          assert.equal(premature,false)
          assert.equal(stdout,'')
        }else{
          await Promise.race([line,new Promise((_,reject)=>{timeout=setTimeout(()=>reject(Error('terminal diagnostic not flushed')),3000)})])
          assert.equal(stdout,terminal)
          assert.equal(child.exitCode,null,'line must be available while writer is live')
        }
        clearTimeout(timeout)
        child.stdin.end('q')
        assert.deepEqual(await exit,[0,null])
        await closed
        assert.equal(stdout,terminal)
      }finally{
        clearTimeout(timeout)
        if(child.exitCode===null&&child.signalCode===null)child.kill()
      }
    }
  }finally{
    rmSync(dir,{recursive:true,force:true})
  }
})

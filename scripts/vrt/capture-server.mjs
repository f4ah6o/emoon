import { spawn } from 'node:child_process'
import { mkdtemp, writeFile, symlink, rm, readFile, watch } from 'node:fs/promises'
import { join, resolve } from 'node:path'
import { tmpdir } from 'node:os'
import { once } from 'node:events'

// Use the upstream test lane's TS aliases/decorators, without its .env loader.
// The generated test root, profile, workspace and all Vite caches are disposable.
export async function launch(dshRoot, caseId) {
  const root = resolve(dshRoot)
  const home = await mkdtemp(join(tmpdir(), 'emoon-web-'))
  const path = name => JSON.stringify(join(root, name))
  const scenario = { W02: 'fresh-round-trip', W04: 'markdown-cjk-strong-open', W05: 'markdown-cjk-strong-open', W06: 'tool-details' }[caseId]
  let child, exited, log = '', closing
  async function stop() {
    try {
      if (!child?.pid) return
      const kill = () => { if (child.exitCode == null && !child.signalCode) process.kill(-child.pid, 'SIGKILL') }
      const watchdog = setTimeout(kill, 10000)
      try {
        await writeFile(join(home, 'stop'), '')
        const [code] = await exited
        if (code !== 0) throw new Error('DSH Web scaffold failed: ' + log)
      } finally { clearTimeout(watchdog) }
    } finally { await rm(home, { recursive: true, force: true }) }
  }
  const close = () => closing ??= stop()
  try {
    await symlink(join(root, 'node_modules'), join(home, 'node_modules'))
    await writeFile(join(home, 'vitest.config.mjs'), `
      import paths from 'vite-tsconfig-paths'
      import { standardDecoratorPlugin, vitestExecArgv } from ${path('vitest.shared.ts')}
      export default {cacheDir:'./cache',plugins:[paths({projects:[${path('tsconfig.base.json')}]}), standardDecoratorPlugin()],
        test:{execArgv:vitestExecArgv,testTimeout:600000}}`)
    await writeFile(join(home, 'capture.test.mjs'), `
      import { test } from 'vitest'
      import { readFile, writeFile, watch, rename } from 'node:fs/promises'
      import { launchWebScaffold, seedSession, parseSeedFixture, renderSeedFixture, selectedSessionFixture } from ${path('apps/web/tests/scaffold.ts')}
      test('temporary web reference',async () => {
        const home = process.env.HOME
        const server = await launchWebScaffold({firstUse:${!scenario},profile:{hmr:false}})
        try {
          ${scenario ? `const fixture = await selectedSessionFixture(${path(`snapshots/web/${scenario}/session.v3.jsonl`)})
          let text = await readFile(fixture,'utf8')
          if (${caseId === 'W05'}) {
            const {headerLine, events} = parseSeedFixture(text)
            const reply = events.find(e=>e.type==='assistant/message').data
            reply.stream = []
            reply.message.content = [{type:'text',text:'Example:\\n\\n~~~js\\nconst name = "emoon";\\nconsole.log(name);\\n~~~'}]
            text = renderSeedFixture(headerLine,events)
          }
          await seedSession(server, text, 'vrt-session', undefined, {createdAt: 1770000000000})` : ''}
          const changes = watch(home)
          const wait = (async()=>{for await(const event of changes) if(event.filename==='stop') break})()
          await writeFile(home+'/pending',server.authenticatedUrl,{mode:0o600})
          await rename(home+'/pending',home+'/ready')
          await wait
        } finally { await server.close() }
      })`)
    const controller = new AbortController()
    const ready = (async () => {
      for await (const event of watch(home, { signal: controller.signal })) {
        if (event.filename === 'ready') return readFile(join(home, 'ready'), 'utf8')
      }
    })()
    child = spawn(process.execPath, [join(root, 'node_modules/vitest/vitest.mjs'), 'run', '--root', home, '--configLoader', 'runner'], {
      cwd: home, detached: true, stdio: ['ignore','pipe','pipe'],
      env: { HOME: home, TMPDIR: home, PATH: process.env.PATH, DSH_SNAPSHOT: 'replay', LANG: 'ja_JP.UTF-8', TZ: 'UTC' }
    })
    for (const stream of [child.stdout, child.stderr]) stream.on('data', chunk => { log = (log + chunk).slice(-3000).replace(/token=[^\s]+/g, 'token=[redacted]') })
    exited = once(child, 'close')
    const timer = setTimeout(() => controller.abort(), 60000)
    try {
      const url = await Promise.race([ready, exited.then(() => { throw Error('Web startup failed: ' + log) })])
      return { url, close, home }
    } finally { clearTimeout(timer); controller.abort() }
  } catch (error) { await close(); throw error }
}

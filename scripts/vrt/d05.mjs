import { randomBytes, createHash } from 'node:crypto'
import { readFileSync, readlinkSync } from 'node:fs'
import { spawnSync } from 'node:child_process'
import { resolve, dirname } from 'node:path'
import { verifyIsolation } from './d05-isolation.mjs'

if (import.meta.main === undefined) throw Error('D05 requires Node 24.2 or newer')
if (import.meta.main) {
  const net = readlinkSync('/proc/self/ns/net')
  const [, , parent] = process.argv
  if (!parent) {
    const packedMode = process.env.EMOON_PACKED_MODE === '1'
    const env = { PATH: `${dirname(process.execPath)}:/usr/sbin:/usr/bin:/bin`, LANG: 'C.UTF-8' }
    if (packedMode) env.EMOON_PACKED_MODE = '1'
    for (const passthrough of [
      'EMOON_REQUIRE_CHILD_RUNTIME_HANDOFF',
      'EMOON_EXPECT_HOST_HELPER_SHA256',
      'EMOON_EXPECT_HOST_FLAG',
      'EMOON_PERF_TRACE',
      'D05_RESULT_DIR',
    ]) {
      if (process.env[passthrough]) env[passthrough] = process.env[passthrough]
    }
    const required = packedMode
      ? ['EMOON_BIN', 'VRT_XVFB_BIN']
      : ['DSH_ROOT', 'EMOON_BIN', 'VRT_ELECTRON_BIN', 'VRT_XVFB_BIN']
    for (const key of required) {
      if (!process.env[key]) { console.error(`missing ${key}`); process.exit(2) }
      env[key] = resolve(process.env[key])
    }
    const hashes = packedMode
      ? [env.EMOON_BIN, env.VRT_XVFB_BIN]
      : [env.EMOON_BIN, env.VRT_ELECTRON_BIN, env.VRT_XVFB_BIN, resolve(env.DSH_ROOT,'apps/desktop/lib/main.js')]
    for (const file of hashes) {
      console.log(file, createHash('sha256').update(readFileSync(file)).digest('hex'))
    }
    const id = randomBytes(6).toString('hex')
    const engines = packedMode ? ['emoon-packed'] : ['Electron', 'emoon']
    for (const engine of engines) {
      console.log(engine, 'isolation preflight')
      const result = spawnSync('unshare', ['--map-current-user','--keep-caps','--net','--pid','--fork',
        '--kill-child','--mount-proc','--ipc','sh','-ec',
        'ip link set lo up; mount -t tmpfs tmpfs /run; mount -t tmpfs -o mode=1777 tmpfs /tmp; exec setpriv --inh-caps=-all --ambient-caps=-all "$@"',
        'd05', process.execPath, import.meta.filename, net, engine, id], { env, timeout: 300000, killSignal: 'SIGKILL',
        stdio: ['ignore','inherit','inherit'] })
      if (result.status !== 0) {
        console.error(engine, 'D05 failed', result.error?.code ?? result.status ?? result.signal)
        process.exitCode = result.status ?? 2
      }
    }
  } else {
    verifyIsolation()
    console.log('D05 isolated: private PID and network, loopback only')
    const { smoke } = await import('./d05-desktop.mjs')
    await smoke(process.argv[3], process.argv[4])
    // Exit PID 1 even on a failed GUI step; the kernel reaps this test only.
    process.exit(process.exitCode ?? 0)
  }
}

// Print allowlisted diagnostics only. Boot delivery is not proof of a usable workspace.
import { readFileSync, existsSync } from 'node:fs'
import { join } from 'node:path'
import { createHash } from 'node:crypto'

function evidence(dir) {
  const lines = readFileSync(join(dir, 'stdout.log'), 'utf8').split(/\r?\n/)
  const stderr = readFileSync(join(dir, 'stderr.log'), 'utf8')
  const boot = lines.map(line => /^emoon: ipc preload-settled window=(\d+) document=(\d+) request=(\d+) js_id=\d+ channel="dsh-desktop:boot" ok=true type=object$/.exec(line)).find(Boolean)
  const deliveries = lines.map(line => /^emoon: ipc notify-delivered window=(\d+) document=(\d+) send_id=(\d+) channel="dsh-desktop:enter-workspace" listeners=[1-9]\d* errors=0$/.exec(line)).filter(Boolean)
  const screenshots = {}
  for (const name of ['01-initial.png', '02-api-key.png', '05-main-window.png']) {
    const file = join(dir, name)
    if (existsSync(file)) screenshots[name] = createHash('sha256').update(readFileSync(file)).digest('hex')
  }
  return {
    boot: boot ? { window: Number(boot[1]), document: Number(boot[2]), request: Number(boot[3]) } : null,
    skipClicks: lines.filter(line => /^emoon: dispatched click id=\d+ target=skip-key$/.test(line)).length,
    matchingNotifications: deliveries.filter(d => boot && d[1] === boot[1] && d[2] === boot[2]).length,
    bootFailureReported: lines.some(line => line.startsWith('emoon: ipc stage ') && line.includes('channel="dsh-desktop:boot-failed"')),
    missingDOMParser: stderr.includes('ReferenceError: DOMParser is not defined'),
    // Process-wide transport counters; not proof of a particular payload or UI state.
    sockets: {
      open: (stderr.match(/^emoon: transport ws-event open code=\d+ length=\d+\r?$/gm) || []).length,
      message: (stderr.match(/^emoon: transport ws-event message code=\d+ length=\d+\r?$/gm) || []).length,
      error: (stderr.match(/^emoon: transport ws-event error code=\d+ length=\d+\r?$/gm) || []).length,
      close: (stderr.match(/^emoon: transport ws-event close code=\d+ length=\d+\r?$/gm) || []).length,
      sendAttempts: (stderr.match(/^emoon: transport ws-start send\r?$/gm) || []).length,
      failures: (stderr.match(/^emoon: transport ws-failure (?:EMOON_WS_[A-Z_]+|unknown)\r?$/gm) || []).length,
    },
    screenshots,
  }
}

try {
  if (!process.argv[2]) throw Error()
  console.log(JSON.stringify(process.argv.slice(2).map(evidence), null, 2))
} catch {
  console.error('Expected readable run directories with stdout.log and stderr.log')
  process.exitCode = 1
}

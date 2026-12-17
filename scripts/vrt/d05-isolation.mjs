import { readlinkSync } from 'node:fs'
import { execFileSync } from 'node:child_process'
import { networkInterfaces } from 'node:os'

// Do not import the Desktop harness, bind a port or start an app outside isolation.
export function isolated(parent, current, pid, interfaces, routes) {
  return pid === 1 && parent !== current && Object.keys(interfaces).join() === 'lo' &&
    interfaces.lo.some(i => i.address === '127.0.0.1') && interfaces.lo.every(i => i.internal) &&
    routes.every(r => r.length === 0)
}

export function verifyIsolation() {
  const routes = ['-4','-6'].map(f => JSON.parse(execFileSync('ip', ['-j', f, 'route', 'show', 'table', 'main'])))
  const parent = process.argv[2]
  if (!parent || !isolated(parent, readlinkSync('/proc/self/ns/net'), process.pid, networkInterfaces(), routes)) {
    throw Error('D05 isolation not verified; refusing launch')
  }
}

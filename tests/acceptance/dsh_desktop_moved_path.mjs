#!/usr/bin/env node
// Verify that an unmodified DSH Desktop application directory copied to a
// different placement still reaches the same first screen and interaction.
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { cpSync, existsSync, lstatSync, mkdirSync, readFileSync, readdirSync, readlinkSync, rmSync, symlinkSync, writeFileSync } from 'node:fs'
import { dirname, join, relative, resolve, sep } from 'node:path'

const ROOT = resolve(import.meta.dirname, '../..')
const args = process.argv.slice(2)
function opt(name, fallback) {
  const i = args.indexOf(name)
  return i >= 0 && i + 1 < args.length ? args[i + 1] : fallback
}
const binary = resolve(opt('--binary', join(ROOT, '_build/native/release/build/cmd/emoon/emoon.exe')))
const appDir = resolve(opt('--app-dir', join(ROOT, '../../deepseek-harness/.worktrees/latest/apps/desktop')))
const dshRoot = resolve(opt('--dsh-root', dirname(appDir) + '/../..'))
const outDir = resolve(opt('--out', join(ROOT, '_work/dsh-desktop-moved-verify')))
const referenceOut = resolve(opt('--reference-out', join(ROOT, '_work/dsh-desktop-verify')))
assert.ok(existsSync(binary), `binary not found: ${binary}`)
assert.ok(existsSync(join(appDir, 'package.json')), `app dir missing package.json: ${appDir}`)
assert.ok(existsSync(join(referenceOut, 'results.json')), `reference results not found: ${referenceOut}`)
mkdirSync(outDir, { recursive: true })

function snapshotDir(dir) {
  const out = {}
  const visit = (current) => {
    for (const entry of readdirSync(current, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name))) {
      const path = join(current, entry.name)
      const rel = relative(dir, path).split(sep).join('/')
      const stat = lstatSync(path)
      if (stat.isSymbolicLink()) out[rel] = { type: 'symlink', target: readlinkSync(path) }
      else if (stat.isDirectory()) visit(path)
      else if (stat.isFile()) out[rel] = { type: 'file', bytes: stat.size, sha256: createHash('sha256').update(readFileSync(path)).digest('hex') }
    }
  }
  visit(dir)
  return out
}

const placementRoot = join(outDir, 'placement')
const placedApp = join(placementRoot, 'apps', 'desktop')
rmSync(placementRoot, { recursive: true, force: true })
mkdirSync(join(placementRoot, 'apps'), { recursive: true })
// Preserve the pnpm workspace relationships for the placement: the copied app
// keeps its relative symlinks, and the placement root links the read-only
// sibling workspace directories at the equivalent relative locations.
for (const entry of readdirSync(dshRoot, { withFileTypes: true })) {
  if (entry.name === 'apps') continue
  symlinkSync(join(dshRoot, entry.name), join(placementRoot, entry.name), entry.isDirectory() ? 'dir' : 'file')
}
for (const entry of readdirSync(join(dshRoot, 'apps'), { withFileTypes: true })) {
  if (entry.name === 'desktop') continue
  symlinkSync(join(dshRoot, 'apps', entry.name), join(placementRoot, 'apps', entry.name), entry.isDirectory() ? 'dir' : 'file')
}
cpSync(appDir, placedApp, { recursive: true, verbatimSymlinks: true, preserveTimestamps: true })

const originalSnapshot = snapshotDir(appDir)
const placedSnapshot = snapshotDir(placedApp)
assert.deepEqual(placedSnapshot, originalSnapshot, 'placed app files differ from original input')

const logPath = join(outDir, 'moved-run.log')
const child = spawnSync(process.execPath, [
  join(ROOT, 'tests/acceptance/dsh_desktop_startup.mjs'),
  '--binary', binary,
  '--app-dir', placedApp,
  '--dsh-root', dshRoot,
  '--out', outDir,
  '--runs', '1',
], { encoding: 'utf8', env: { ...process.env } })
writeFileSync(logPath, (child.stdout ?? '') + (child.stderr ?? ''))
assert.equal(child.status, 0, `moved placement startup failed: ${child.stderr || child.stdout}`)

const moved = JSON.parse(readFileSync(join(outDir, 'results.json'), 'utf8'))
const reference = JSON.parse(readFileSync(join(referenceOut, 'results.json'), 'utf8'))
assert.equal(snapshotDir(placedApp)['lib/main.js'].sha256, originalSnapshot['lib/main.js'].sha256)
const movedRun = moved.runs[0]
const refRun = reference.runs[0]
for (const key of ['initialRgbaSha256', 'apiKeyRgbaSha256', 'restoredRgbaSha256']) {
  assert.deepEqual(movedRun[key], refRun[key], `moved placement differs in ${key}`)
}
for (const key of ['title', 'width', 'height']) {
  assert.deepEqual(movedRun.window[key], refRun.window[key], `moved placement differs in window.${key}`)
}
assert.equal(movedRun.clickAddAttempts, refRun.clickAddAttempts)
assert.equal(movedRun.clickBackAttempts, refRun.clickBackAttempts)
assert.equal(movedRun.managedWindow2, true)
assert.equal(movedRun.preloadWelcome, true)
assert.equal(movedRun.rendererWelcome, true)
assert.equal(movedRun.clickAddTarget, true)
assert.equal(movedRun.clickBackTarget, true)
assert.equal(movedRun.restoredChangedPixels, 0)
assert.equal(movedRun.hostProcessesRemaining, 0)
assert.equal(movedRun.mainWindowRgbaSha256, refRun.mainWindowRgbaSha256)
assert.equal(moved.inputUnchanged, true)
assert.equal(movedRun.inputUnchanged, true)
assert.equal(movedRun.clickAddAttempts, 2)
assert.equal(movedRun.clickBackAttempts, 1)
assert.equal(movedRun.clickSkipAttempts, 1)
assert.equal(movedRun.takeNotice.verified, true)
assert.equal(movedRun.takeNotice.handlerType, 'undefined')
assert.equal(movedRun.takeNotice.preloadType, 'undefined')
assert.deepEqual(movedRun.takeNotice.modes, refRun.takeNotice.modes)
assert.equal(movedRun.analyticsEnabled.verified, true)
assert.equal(movedRun.analyticsEnabled.handlerType, 'boolean')
assert.equal(movedRun.analyticsEnabled.preloadType, 'boolean')
assert.deepEqual(movedRun.analyticsEnabled.modes, refRun.analyticsEnabled.modes)
assert.equal(movedRun.ipc.failures, 0)
assert.equal(movedRun.ipc.drops, 0)
assert.equal(movedRun.ipc.stageFailures, 0)
assert.equal(movedRun.skip.verified, true)
assert.equal(movedRun.skip.handlerType, 'undefined')
assert.equal(movedRun.skip.preloadType, null)
assert.equal(movedRun.skip.preloadSettled, false)
assert.equal(movedRun.skip.pendingReleased, true)
assert.deepEqual(movedRun.skip.mode, refRun.skip.mode)
assert.equal(movedRun.navigation.boundary, 'loadURL')
assert.equal(movedRun.navigation.aborted, true)
assert.equal(movedRun.navigation.errorCode, 'ERR_ABORTED')
assert.equal(movedRun.navigation.reused, true)
assert.equal(movedRun.navigation.loadReached, false)
assert.equal(movedRun.navigation.documentCommitted, false)
assert.equal(movedRun.navigation.workspaceReached, false)
assert.equal(movedRun.navigation.requests.length, 1)
assert.equal(movedRun.navigation.dones.length, 1)
assert.equal(movedRun.navigation.requests[0].kind, refRun.navigation.requests[0].kind)
assert.equal(movedRun.navigation.requests[0].origin, refRun.navigation.requests[0].origin)
assert.equal(movedRun.navigation.requests[0].path, refRun.navigation.requests[0].path)
assert.equal(movedRun.navigation.dones[0].ok, 'false')
assert.equal(movedRun.navigation.dones[0].code, 'ERR_ABORTED')
assert.equal(movedRun.enterWorkspace.sent, true)
assert.equal(movedRun.enterWorkspace.dropped, true)
assert.equal(movedRun.enterWorkspace.dropReason, 'not-sent')
assert.equal(movedRun.enterWorkspace.delivered, false)
assert.equal(movedRun.enterWorkspace.listeners, 0)
assert.equal(movedRun.workspaceReached, false)
assert.equal(movedRun.firstUnsupportedBoundary, 'loadURL')
assert.equal(movedRun.mainWindowVisible, true)
assert.equal(movedRun.welcomeClosed, true)
assert.equal(movedRun.loadReached, false)
assert.equal(movedRun.documentCommitted, false)
assert.equal(movedRun.mainWindow.width, refRun.mainWindow.width)
assert.equal(movedRun.mainWindow.height, refRun.mainWindow.height)
assert.equal(movedRun.visibleWindowsAfterSkip.length, 1)
assert.equal(movedRun.visibleWindowsAfterSkip[0].width, 1280)
assert.equal(movedRun.visibleWindowsAfterSkip[0].height, 820)
assert.equal(movedRun.dsNotifications.length, refRun.dsNotifications.length)
assert.deepEqual(movedRun.dsNotifications.map((n) => [n.window, n.channel, n.listeners]), refRun.dsNotifications.map((n) => [n.window, n.channel, n.listeners]))
assert.equal(movedRun.ipc.failures, 0)
assert.equal(movedRun.ipc.drops, 0)
assert.equal(movedRun.ipc.stageFailures, 0)
assert.equal(movedRun.ipc.stages, refRun.ipc.stages)
assert.equal(movedRun.ipc.takeNoticeCount, refRun.ipc.takeNoticeCount)
assert.equal(movedRun.ipc.analyticsEnabledCount, refRun.ipc.analyticsEnabledCount)
assert.equal(movedRun.ipc.skipCount, 1)
assert.equal(movedRun.ipc.expectedUnsettled, 1)
assert.equal(movedRun.ipc.expectedFailures, 0)
assert.equal(movedRun.ipc.sendDrops, refRun.ipc.sendDrops)
assert.equal(movedRun.termination.initiatedByTest, true)
assert.equal(movedRun.termination.forcedKill, false)
assert.equal(movedRun.inputSnapshotSha256, refRun.inputSnapshotSha256)
const originalAfter = snapshotDir(appDir)
assert.deepEqual(originalAfter, originalSnapshot, 'original app input changed during moved-path run')
assert.deepEqual(snapshotDir(placedApp), originalSnapshot, 'placed app input changed during moved-path run')
console.log(JSON.stringify({
  movedAppDir: placedApp,
  inputFiles: moved.inputFiles,
  mainSha256: moved.appMainSha256,
  identicalToOriginal: true,
  initialRgbaSha256: movedRun.initialRgbaSha256,
  apiKeyRgbaSha256: movedRun.apiKeyRgbaSha256,
  restoredRgbaSha256: movedRun.restoredRgbaSha256,
  hostProcessesRemaining: movedRun.hostProcessesRemaining,
  takeNotice: movedRun.takeNotice,
  analyticsEnabled: movedRun.analyticsEnabled,
  ipc: movedRun.ipc,
}, null, 2))

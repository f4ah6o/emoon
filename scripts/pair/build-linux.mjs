#!/usr/bin/env node
// Build only on explicit invocation. The test runner never downloads an SDK.
// Use emoon's own staging logic so revision, profile and producer evidence
// are checked in exactly the same way as for the upstream Linux builds.
import { parseArgs } from 'node:util'
import { execFileSync } from 'node:child_process'
import { existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { tmpdir } from 'node:os'

function build(args) {
  const { values } = parseArgs({
    args,
    options: { repo: { type: 'string' }, 'artifact-dir': { type: 'string' }, help: { type: 'boolean' } },
  })
  if (values.help) {
    console.log('node build-linux.mjs [--repo PATCHED_EMOON_DIR] [--artifact-dir EXTRACTED_PRODUCER_ARTIFACT]')
    return
  }
  if (process.platform !== 'linux' || process.arch !== 'x64') throw Error('Expected Linux x64')
  const repo = realpathSync(values.repo ?? resolve(import.meta.dirname, '../..'))
  if (!existsSync(join(repo, 'electron_v2/frame_trace.mbt')))
    throw Error('Expected an emoon checkout with the frame trace patch applied. Use --repo.')
  const lock = JSON.parse(readFileSync(join(repo, 'integration.lock.json')))
  const producer = lock.producers.nodecute,
    revision = lock.repositories.nodecute.sha
  if (
    !/^\d+$/.test(producer.runId) ||
    !producer.artifact ||
    !lock.profiles.nodecute ||
    !/^[a-f0-9]{40}$/.test(revision) ||
    !/^[a-f0-9]{64}$/.test(producer.evidenceSha256)
  )
    throw Error('Invalid producer lock')
  const run = (file, args, env = {}) =>
    execFileSync(file, args, { cwd: repo, env: { ...process.env, ...env }, stdio: 'inherit' })
  const supplied = values['artifact-dir']
  const dir = supplied ? realpathSync(supplied) : mkdtempSync(join(tmpdir(), 'pair-sdk-'))
  const stage = 'third_party/libnode-pair-' + revision.slice(0, 12)
  try {
    if (!supplied) {
      run('gh', [
        'run',
        'download',
        String(producer.runId),
        '--repo',
        'f4ah6o/nodecute',
        '--name',
        producer.artifact,
        '--dir',
        dir,
      ])
    }
    mkdirSync(join(repo, 'third_party'), { recursive: true })
    // Never clear a stage directory the caller may be using in another build.
    const unique = mkdtempSync(join(repo, stage + '-')).slice(repo.length + 1)
    run(process.execPath, [
      'scripts/stage_producer_sdk.mjs',
      '--artifact-dir',
      dir,
      '--stage-dir',
      unique,
      '--expected-profile',
      lock.profiles.nodecute,
      '--expected-revision',
      revision,
      '--expected-evidence-sha256',
      producer.evidenceSha256,
    ])
    run('moon', ['update'])
    run('moon', ['run', 'scripts/link_with_libnode.mbtx', '--target', 'native', '--', unique], {
      EMOON_LINK_ENABLE_GC_SECTIONS: '1',
    })
    const suffix = '_build/native/release/build/'
    const exe = [
      resolve(repo, suffix, 'cmd/emoon/emoon.exe'),
      resolve(repo, '..', suffix, 'f4ah6o/emoon/cmd/emoon/emoon.exe'),
    ].find(existsSync)
    if (!exe) throw Error('Build finished without an emoon executable')
    console.log('EMOON_BIN=' + exe)
  } finally {
    if (!supplied) rmSync(dir, { recursive: true, force: true })
  }
}
try {
  build(process.argv.slice(2))
} catch (e) {
  console.error(e.message)
  process.exitCode = 2
}

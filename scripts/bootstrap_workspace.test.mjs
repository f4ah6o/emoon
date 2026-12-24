import { test } from 'node:test'
import assert from 'node:assert/strict'
import { execFileSync, spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { copyFileSync, chmodSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'

const SCRIPT_SRC = resolve('scripts/bootstrap_workspace.sh')

function sha256(buf) {
  return createHash('sha256').update(buf).digest('hex')
}

function initRepo(dir, files = {}, branch = 'main') {
  mkdirSync(dir, { recursive: true })
  execFileSync('git', ['-C', dir, 'init', '-b', branch], { stdio: 'ignore' })
  execFileSync('git', ['-C', dir, 'config', 'user.email', 'test@example.com'])
  execFileSync('git', ['-C', dir, 'config', 'user.name', 'Test User'])
  for (const [rel, content] of Object.entries(files)) {
    const full = join(dir, rel)
    mkdirSync(join(full, '..'), { recursive: true })
    writeFileSync(full, content, 'utf8')
  }
  execFileSync('git', ['-C', dir, 'add', '.'])
  execFileSync('git', ['-C', dir, 'commit', '-m', 'init'], { stdio: 'ignore' })
  return execFileSync('git', ['-C', dir, 'rev-parse', 'HEAD'], { encoding: 'utf8' }).trim()
}

function makeFixture(parentName = 'ws テスト') {
  const root = mkdtempSync(join(tmpdir(), 'emoon-ws-test-'))
  const remotes = join(root, 'remotes')
  const ws = join(root, parentName)
  mkdirSync(remotes, { recursive: true })
  mkdirSync(join(ws, 'emoon', 'scripts'), { recursive: true })

  const gpuiSha = initRepo(join(remotes, 'gpui.mbt'), {
    'moon.mod': 'name = "f4ah6o/gpui"\n',
    'script/macos_text_prebuild.mbtx': '----\nimport {}\n----\nfn main { println("{}") }\n',
  })
  const nodecuteSha = initRepo(join(remotes, 'nodecute'), {
    'moon.mod': 'name = "f4ah6o/nodecute"\n',
  })
  const nodeMbtSha = initRepo(join(remotes, 'node.mbt'), {
    'moon.mod': 'name = "f4ah6o/node"\n',
  })

  const emoonDir = join(ws, 'emoon')
  const scriptDest = join(emoonDir, 'scripts', 'bootstrap_workspace.sh')
  copyFileSync(SCRIPT_SRC, scriptDest)
  chmodSync(scriptDest, 0o755)
  const lock = {
    schemaVersion: 1,
    status: 'candidate',
    workspaceMembers: ['./emoon', './gpui.mbt', './nodecute', './node.mbt'],
    repositories: {
      gpui: { name: 'gpui-mbt/gpui.mbt', module: 'f4ah6o/gpui', dir: 'gpui.mbt', url: join(remotes, 'gpui.mbt'), sha: gpuiSha },
      nodecute: { name: 'f4ah6o/nodecute', module: 'f4ah6o/nodecute', dir: 'nodecute', url: join(remotes, 'nodecute'), sha: nodecuteSha },
      nodeMbt: { name: 'f4ah6o/node.mbt', module: 'f4ah6o/node', dir: 'node.mbt', url: join(remotes, 'node.mbt'), sha: nodeMbtSha },
    },
    gpuiPrebuild: {
      source: 'gpui.mbt/script/macos_text_prebuild.mbtx',
      dest: 'script/macos_text_prebuild.mbtx',
    },
  }
  const lockPath = join(emoonDir, 'integration.lock.json')
  writeFileSync(lockPath, JSON.stringify(lock, null, 2) + '\n', 'utf8')
  initRepo(emoonDir, {
    'moon.mod': 'name = "f4ah6o/emoon"\n',
    'scripts/bootstrap_workspace.sh': readFileSync(scriptDest, 'utf8'),
    'integration.lock.json': readFileSync(lockPath, 'utf8'),
  })
  chmodSync(scriptDest, 0o755)

  return { root, remotes, ws, emoonDir, scriptDest, lockPath, lock, shas: { gpuiSha, nodecuteSha, nodeMbtSha } }
}

function runBootstrap(scriptPath, args, cwd = tmpdir()) {
  return spawnSync('bash', [scriptPath, ...args], { cwd, encoding: 'utf8' })
}

test('bootstrap_workspace: empty parent (spaces + Japanese path), idempotent 2nd run, and different cwd', () => {
  const fx = makeFixture('ws 日本語 space')
  try {
    const res1 = runBootstrap(fx.scriptDest, ['--mode', 'locked'], fx.root)
    assert.equal(res1.status, 0, res1.stderr)
    const out1 = JSON.parse(res1.stdout)
    assert.equal(out1.ok, true)
    assert.equal(out1.members.length, 4)

    const moonWork = readFileSync(join(fx.ws, 'moon.work'), 'utf8')
    assert.ok(moonWork.includes('"./emoon"'))
    assert.ok(moonWork.includes('"./gpui.mbt"'))
    assert.ok(moonWork.includes('"./nodecute"'))
    assert.ok(moonWork.includes('"./node.mbt"'))

    const prebuildDest = join(fx.ws, 'script', 'macos_text_prebuild.mbtx')
    const prebuildSrc = join(fx.ws, 'gpui.mbt', 'script', 'macos_text_prebuild.mbtx')
    assert.equal(sha256(readFileSync(prebuildDest)), sha256(readFileSync(prebuildSrc)))

    // 2nd run with same args from another cwd -> idempotent PASS
    const res2 = runBootstrap(fx.scriptDest, ['--mode', 'locked'], fx.remotes)
    assert.equal(res2.status, 0, res2.stderr)
    const out2 = JSON.parse(res2.stdout)
    assert.equal(out2.ok, true)
    assert.equal(out2.members.find(m => m.member === 'gpui.mbt').action, 'kept')
  } finally {
    rmSync(fx.root, { recursive: true, force: true })
  }
})

test('bootstrap_workspace: dev mode preserves uncommitted edits and branch; locked rejects dirty and wrong SHA', () => {
  const fx = makeFixture()
  try {
    const res1 = runBootstrap(fx.scriptDest, ['--mode', 'dev'], fx.root)
    assert.equal(res1.status, 0, res1.stderr)

    const gpuiDir = join(fx.ws, 'gpui.mbt')
    execFileSync('git', ['-C', gpuiDir, 'checkout', '-b', 'local-wip'], { stdio: 'ignore' })
    writeFileSync(join(gpuiDir, 'wip.txt'), 'keep me\n', 'utf8')

    // dev preserves local branch + dirty file
    const resDev = runBootstrap(fx.scriptDest, ['--mode', 'dev'], fx.root)
    assert.equal(resDev.status, 0, resDev.stderr)
    assert.equal(readFileSync(join(gpuiDir, 'wip.txt'), 'utf8'), 'keep me\n')
    assert.equal(
      execFileSync('git', ['-C', gpuiDir, 'rev-parse', '--abbrev-ref', 'HEAD'], { encoding: 'utf8' }).trim(),
      'local-wip',
    )

    // locked rejects dirty working tree
    const resLockedDirty = runBootstrap(fx.scriptDest, ['--mode', 'locked'], fx.root)
    assert.equal(resLockedDirty.status, 1)
    assert.ok(resLockedDirty.stderr.includes('dirty'), resLockedDirty.stderr)

    // clean tree with wrong SHA -> locked rejects
    rmSync(join(gpuiDir, 'wip.txt'))
    const wrongLock = structuredClone(fx.lock)
    wrongLock.repositories.gpui.sha = 'f'.repeat(40)
    const wrongLockPath = join(fx.root, 'wrong.lock.json')
    writeFileSync(wrongLockPath, JSON.stringify(wrongLock, null, 2))
    const resWrongSha = runBootstrap(fx.scriptDest, ['--mode', 'locked', '--lock', wrongLockPath], fx.root)
    assert.equal(resWrongSha.status, 1)
    assert.ok(resWrongSha.stderr.includes('locked sha'), resWrongSha.stderr)
  } finally {
    rmSync(fx.root, { recursive: true, force: true })
  }
})

test('bootstrap_workspace: rejects different remote, missing member, hand-edited moon.work, and unmanaged prebuild; updates stale managed prebuild', () => {
  const fx = makeFixture()
  try {
    assert.equal(runBootstrap(fx.scriptDest, ['--mode', 'locked'], fx.root).status, 0)

    // 1. Different remote in locked mode
    const gpuiDir = join(fx.ws, 'gpui.mbt')
    const origRemote = execFileSync('git', ['-C', gpuiDir, 'remote', 'get-url', 'origin'], { encoding: 'utf8' }).trim()
    execFileSync('git', ['-C', gpuiDir, 'remote', 'set-url', 'origin', 'https://example.com/other/gpui.git'])
    const resRemote = runBootstrap(fx.scriptDest, ['--mode', 'locked'], fx.root)
    assert.equal(resRemote.status, 1)
    assert.ok(resRemote.stderr.includes('remote origin mismatch'), resRemote.stderr)
    execFileSync('git', ['-C', gpuiDir, 'remote', 'set-url', 'origin', origRemote])

    // 2. Missing member declared in workspaceMembers
    const missingMemberLock = structuredClone(fx.lock)
    missingMemberLock.workspaceMembers.push('./missing-member')
    const missingLockPath = join(fx.root, 'missing.lock.json')
    writeFileSync(missingLockPath, JSON.stringify(missingMemberLock, null, 2))
    const resMissing = runBootstrap(fx.scriptDest, ['--mode', 'locked', '--lock', missingLockPath], fx.root)
    assert.equal(resMissing.status, 1)
    assert.ok(resMissing.stderr.includes('missing workspace member'), resMissing.stderr)

    // 3. Stale managed prebuild is updated when gpui source changes
    const newPrebuild = '----\nimport {}\n----\nfn main { println("{\"v\":2}") }\n'
    writeFileSync(join(gpuiDir, 'script', 'macos_text_prebuild.mbtx'), newPrebuild, 'utf8')
    const resStale = runBootstrap(fx.scriptDest, ['--mode', 'dev'], fx.root)
    assert.equal(resStale.status, 0, resStale.stderr)
    assert.equal(readFileSync(join(fx.ws, 'script', 'macos_text_prebuild.mbtx'), 'utf8'), newPrebuild)

    // 4. Hand-edited prebuild is NOT silently overwritten
    writeFileSync(join(fx.ws, 'script', 'macos_text_prebuild.mbtx'), '// hand edited\n', 'utf8')
    const resHandPrebuild = runBootstrap(fx.scriptDest, ['--mode', 'dev'], fx.root)
    assert.equal(resHandPrebuild.status, 1)
    assert.ok(resHandPrebuild.stderr.includes('refusing to overwrite'), resHandPrebuild.stderr)
    assert.equal(readFileSync(join(fx.ws, 'script', 'macos_text_prebuild.mbtx'), 'utf8'), '// hand edited\n')
    // restore managed prebuild for next check
    writeFileSync(join(fx.ws, 'script', 'macos_text_prebuild.mbtx'), newPrebuild, 'utf8')

    // 5. Hand-edited moon.work is NOT silently overwritten
    writeFileSync(join(fx.ws, 'moon.work'), 'members = ["./emoon"]\n', 'utf8')
    const resHandWork = runBootstrap(fx.scriptDest, ['--mode', 'dev'], fx.root)
    assert.equal(resHandWork.status, 1)
    assert.ok(resHandWork.stderr.includes('moon.work'), resHandWork.stderr)
    assert.equal(readFileSync(join(fx.ws, 'moon.work'), 'utf8'), 'members = ["./emoon"]\n')
  } finally {
    rmSync(fx.root, { recursive: true, force: true })
  }
})

test('no direct .mooncakes patch_gpui_mbtx.mbtx dependency remains', async () => {
  const { existsSync } = await import('node:fs')
  assert.equal(existsSync(resolve('scripts/patch_gpui_mbtx.mbtx')), false, 'scripts/patch_gpui_mbtx.mbtx must remain deleted')
  for (const rel of [
    'README.md',
    '.github/workflows/ci.yml',
    '.github/workflows/dsh-delivery-verify.yml',
    '.github/workflows/nodecute-libnode-verify.yml',
    'scripts/run_all_tests.mbtx',
  ]) {
    const content = readFileSync(resolve(rel), 'utf8')
    assert.equal(content.includes('patch_gpui_mbtx'), false, `${rel} must not reference patch_gpui_mbtx`)
  }
})

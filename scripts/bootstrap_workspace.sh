#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat << 'EOF'
Usage: scripts/bootstrap_workspace.sh --mode <dev|locked> [--lock <integration.lock.json>]

Creates/validates the 4-repo MoonBit workspace in the parent directory of this
emoon checkout (emoon/, gpui.mbt/, nodecute/, node.mbt/).

  --mode dev     Clone only missing siblings; preserve existing branches and dirty edits.
  --mode locked  Require exact lock URLs, SHAs, and clean trees; fail closed on mismatch.
  --lock <path>  Override lockfile path (default: <emoon>/integration.lock.json).
EOF
}

MODE=""
LOCK_PATH=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --mode)
      MODE="${2:-}"
      shift 2
      ;;
    --mode=*)
      MODE="${1#--mode=}"
      shift
      ;;
    --lock)
      LOCK_PATH="${2:-}"
      shift 2
      ;;
    --lock=*)
      LOCK_PATH="${1#--lock=}"
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "ERROR: unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [ "$MODE" != "dev" ] && [ "$MODE" != "locked" ]; then
  echo "ERROR: --mode must be 'dev' or 'locked' (got '$MODE')" >&2
  usage >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
EMOON_DIR="$(cd "$SCRIPT_DIR/.." && pwd -P)"
WORKSPACE_ROOT="$(cd "$EMOON_DIR/.." && pwd -P)"

if [ -z "$LOCK_PATH" ]; then
  LOCK_PATH="$EMOON_DIR/integration.lock.json"
fi

if [ ! -f "$LOCK_PATH" ]; then
  echo "ERROR: lock file not found: $LOCK_PATH" >&2
  exit 1
fi

if [ "$(basename "$EMOON_DIR")" != "emoon" ]; then
  echo "ERROR: emoon checkout directory must be named 'emoon' under workspace root (got '$(basename "$EMOON_DIR")')" >&2
  exit 1
fi

if ! command -v node >/dev/null 2>&1; then
  echo "ERROR: node is required to parse $LOCK_PATH" >&2
  exit 1
fi

node --input-type=module - "$MODE" "$LOCK_PATH" "$WORKSPACE_ROOT" "$EMOON_DIR" << 'NODE_EOF'
import { createHash } from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { copyFileSync, existsSync, lstatSync, mkdirSync, readFileSync, realpathSync, writeFileSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'

const [mode, lockPath, workspaceRoot, emoonDir] = process.argv.slice(2)
const HEX_40 = /^[0-9a-f]{40}$/

function fail(msg) {
  console.error(`ERROR: ${msg}`)
  process.exit(1)
}

function sha256File(path) {
  return createHash('sha256').update(readFileSync(path)).digest('hex')
}

function normalizeRemoteUrl(raw) {
  const s = String(raw ?? '').trim().replace(/\/+$/, '')
  return s.replace(/\.git$/, '')
}

function git(dir, args, opts = {}) {
  return execFileSync('git', ['-C', dir, ...args], {
    encoding: 'utf8',
    stdio: ['ignore', 'pipe', opts.keepStderr ? 'pipe' : 'pipe'],
  }).trim()
}

function tryGit(dir, args) {
  try {
    return { ok: true, out: git(dir, args) }
  } catch (err) {
    return { ok: false, out: String(err.stderr ?? err.message ?? '') }
  }
}

let lock
try {
  lock = JSON.parse(readFileSync(lockPath, 'utf8'))
} catch (err) {
  fail(`invalid JSON in lock file ${lockPath}: ${err.message}`)
}

if (lock?.schemaVersion !== 1) {
  fail(`unsupported lock schemaVersion: ${String(lock?.schemaVersion)}`)
}
if (!lock.repositories || typeof lock.repositories !== 'object') {
  fail('lock.repositories must be an object')
}

const repoEntries = Object.entries(lock.repositories)
if (repoEntries.length === 0) {
  fail('lock.repositories must not be empty')
}

for (const [key, spec] of repoEntries) {
  if (!spec || typeof spec.dir !== 'string' || !spec.dir || spec.dir.includes('/') || spec.dir.includes('\\') || spec.dir === '.' || spec.dir === '..') {
    fail(`invalid repositories.${key}.dir: ${String(spec?.dir)}`)
  }
  if (typeof spec.url !== 'string' || !spec.url.trim()) {
    fail(`invalid repositories.${key}.url: ${String(spec?.url)}`)
  }
  if (typeof spec.sha !== 'string' || !HEX_40.test(spec.sha)) {
    fail(`invalid repositories.${key}.sha (expected 40-char lowercase hex): ${String(spec?.sha)}`)
  }
}

// Validate emoon itself is a valid git checkout
const emoonTop = tryGit(emoonDir, ['rev-parse', '--show-toplevel'])
if (!emoonTop.ok || realpathSync(emoonTop.out) !== realpathSync(emoonDir)) {
  fail(`emoon directory is not its own git root: ${emoonDir}`)
}

const summary = []
const emoonHead = git(emoonDir, ['rev-parse', 'HEAD'])
const emoonDirty = git(emoonDir, ['status', '--porcelain']).length > 0
summary.push({ member: 'emoon', dir: emoonDir, sha: emoonHead, dirty: emoonDirty, action: 'present' })

// Process sibling repositories
for (const [key, spec] of repoEntries) {
  const dir = join(workspaceRoot, spec.dir)
  let action = 'present'
  if (!existsSync(dir)) {
    if (mode === 'locked') {
      console.error(`[locked] fetching ${spec.dir} @ ${spec.sha} from ${spec.url}`)
      mkdirSync(dir, { recursive: true })
      git(dir, ['init'])
      git(dir, ['remote', 'add', 'origin', spec.url])
      try {
        git(dir, ['fetch', '--depth', '1', 'origin', spec.sha])
      } catch (err) {
        fail(`failed to fetch locked SHA ${spec.sha} for ${spec.dir} from ${spec.url}: ${err.message}`)
      }
      git(dir, ['checkout', '--detach', 'FETCH_HEAD'])
      const head = git(dir, ['rev-parse', 'HEAD'])
      if (head !== spec.sha) {
        fail(`fetched HEAD (${head}) != locked sha (${spec.sha}) for ${spec.dir}`)
      }
      action = 'cloned-locked'
    } else {
      console.error(`[dev] cloning missing sibling ${spec.dir} from ${spec.url}`)
      execFileSync('git', ['clone', spec.url, dir], { stdio: ['ignore', 'ignore', 'inherit'] })
      action = 'cloned-dev'
    }
  } else {
    const stat = lstatSync(dir)
    if (!stat.isDirectory()) {
      fail(`sibling path exists but is not a directory: ${dir}`)
    }
    const top = tryGit(dir, ['rev-parse', '--show-toplevel'])
    if (!top.ok) {
      fail(`sibling path exists but is not a git repository: ${dir}`)
    }
    if (realpathSync(top.out) !== realpathSync(dir)) {
      fail(`sibling path is inside another git repository (${top.out}): ${dir}`)
    }

    const originRes = tryGit(dir, ['remote', 'get-url', 'origin'])
    if (!originRes.ok) {
      if (mode === 'locked') {
        fail(`sibling ${spec.dir} has no 'origin' remote`)
      }
      console.warn(`WARN: sibling ${spec.dir} has no 'origin' remote`)
    } else {
      const actualUrl = normalizeRemoteUrl(originRes.out)
      const expectedUrl = normalizeRemoteUrl(spec.url)
      if (actualUrl !== expectedUrl) {
        if (mode === 'locked') {
          fail(`remote origin mismatch for ${spec.dir}: got '${originRes.out}', expected '${spec.url}'`)
        }
        console.warn(`WARN: remote origin mismatch for ${spec.dir}: got '${originRes.out}', expected '${spec.url}'`)
      }
    }

    const head = git(dir, ['rev-parse', 'HEAD'])
    const dirty = git(dir, ['status', '--porcelain']).length > 0
    if (mode === 'locked') {
      if (dirty) {
        fail(`sibling ${spec.dir} has uncommitted changes (dirty working tree) in locked mode`)
      }
      if (head !== spec.sha) {
        fail(`sibling ${spec.dir} HEAD (${head}) != locked sha (${spec.sha}) in locked mode`)
      }
    }
    action = 'kept'
  }

  const finalHead = git(dir, ['rev-parse', 'HEAD'])
  const finalDirty = git(dir, ['status', '--porcelain']).length > 0
  summary.push({ member: spec.dir, dir, sha: finalHead, dirty: finalDirty, action })
}

// Verify all declared workspaceMembers exist
const members = Array.isArray(lock.workspaceMembers)
  ? lock.workspaceMembers
  : ['./emoon', ...repoEntries.map(([, spec]) => `./${spec.dir}`)]
for (const m of members) {
  const memberPath = resolve(workspaceRoot, m)
  if (!existsSync(memberPath)) {
    fail(`missing workspace member directory: ${m} (${memberPath})`)
  }
}

// Manage moon.work without silently overwriting hand-edited files
const moonWorkPath = join(workspaceRoot, 'moon.work')
const managedHeader = '# Managed by emoon/scripts/bootstrap_workspace.sh'
const expectedMoonWork = [
  managedHeader,
  'members = [',
  ...members.map(m => `  ${JSON.stringify(m)},`),
  ']',
  '',
].join('\n')

if (!existsSync(moonWorkPath)) {
  writeFileSync(moonWorkPath, expectedMoonWork, 'utf8')
} else {
  const existing = readFileSync(moonWorkPath, 'utf8')
  if (existing !== expectedMoonWork) {
    fail(`existing moon.work differs from managed workspace manifest; refusing to overwrite: ${moonWorkPath}`)
  }
}

// Sync gpui prebuild script with hash tracking so unmanaged edits are never overwritten
let prebuildSha = null
const prebuildSpec = lock.gpuiPrebuild
if (prebuildSpec && typeof prebuildSpec.source === 'string' && typeof prebuildSpec.dest === 'string') {
  const srcPath = resolve(workspaceRoot, prebuildSpec.source)
  const destPath = resolve(workspaceRoot, prebuildSpec.dest)
  const sidecarPath = join(dirname(destPath), `.${prebuildSpec.dest.split('/').pop()}.sha256`)

  if (!existsSync(srcPath)) {
    if (mode === 'locked') {
      fail(`missing gpui prebuild source: ${srcPath}`)
    }
    console.warn(`WARN: missing gpui prebuild source: ${srcPath}`)
  } else {
    const srcHash = sha256File(srcPath)
    mkdirSync(dirname(destPath), { recursive: true })
    if (!existsSync(destPath)) {
      copyFileSync(srcPath, destPath)
      writeFileSync(sidecarPath, `${srcHash}\n`, 'utf8')
      prebuildSha = srcHash
    } else {
      const destHash = sha256File(destPath)
      if (destHash === srcHash) {
        writeFileSync(sidecarPath, `${srcHash}\n`, 'utf8')
        prebuildSha = srcHash
      } else {
        const recordedHash = existsSync(sidecarPath) ? readFileSync(sidecarPath, 'utf8').trim() : ''
        if (recordedHash && recordedHash === destHash) {
          copyFileSync(srcPath, destPath)
          writeFileSync(sidecarPath, `${srcHash}\n`, 'utf8')
          prebuildSha = srcHash
        } else {
          fail(`existing prebuild script differs from source and is not managed (dest=${destHash}, src=${srcHash}); refusing to overwrite: ${destPath}`)
        }
      }
    }
  }
}

console.log(JSON.stringify({
  ok: true,
  mode,
  workspaceRoot,
  lockPath,
  lockStatus: lock.status ?? 'unknown',
  moonWork: moonWorkPath,
  prebuildSha256: prebuildSha,
  members: summary,
}, null, 2))
NODE_EOF

// Linux x86-64 real-runtime acceptance for the Pure MoonBit emoon-pack v2 CLI.
// Usage: node tests/acceptance/emoon_pack_v2_linux.mjs \
//   [path/to/emoon_pack.exe] [path/to/v1/emoon-pack] [path/to/elf-runtime] [app-dir]
//
// The v2 image is verified with the same independent Python parser used by the
// main acceptance suite. The native v1 packer is run on the same inputs and
// its independently parsed manifest is checked for the same file set, sizes,
// plaintext hashes, and executable bits. Compression formats differ by design,
// so packed bytes are never compared.
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import {
  existsSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync,
} from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { collectExpected } from './emoon_pack_fixture_helpers.mjs'

const here = dirname(fileURLToPath(import.meta.url))
const repo = resolve(here, '../..')
const packer = resolve(process.argv[2] ?? join(repo, '_build/native/release/build/cmd/emoon_pack/emoon_pack.exe'))
const v1Packer = resolve(process.argv[3] ?? join(repo, 'native/packed/build/emoon-pack'))
const runtime = resolve(process.argv[4] ?? join(repo, '_build/native/release/build/cmd/emoon/emoon.exe'))
const appDir = resolve(process.argv[5] ?? join(repo, 'tests/fixtures/app-dir-minimal'))

for (const [label, path] of [['v2 packer', packer], ['v1 packer', v1Packer], ['runtime', runtime]]) {
  assert.ok(existsSync(path), `${label} not found: ${path}`)
}
assert.ok(existsSync(appDir), `application directory not found: ${appDir}`)
const runtimeBytes = readFileSync(runtime)
assert.ok(runtimeBytes.length > 4 && runtimeBytes.subarray(0, 4).equals(Buffer.from([0x7f, 0x45, 0x4c, 0x46])),
  `runtime is not an Intel Linux ELF executable: ${runtime}`)

const verifyScript = join(here, 'emoon_pack_v2_verify.py')
const v1ManifestScript = join(here, 'emoon_pack_v1_manifest.py')
const root = mkdtempSync(join(tmpdir(), 'emoon-pack-v2-linux-'))
let verified

function parseSummary(stdout) {
  const match = stdout.trim().match(/^packed (\d+) files, (\d+) uncompressed bytes, payload (\d+) bytes, output (\d+) bytes$/)
  assert.ok(match, `unexpected summary: ${JSON.stringify(stdout)}`)
  return { files: Number(match[1]), uncompressed: Number(match[2]), payload: Number(match[3]), output: Number(match[4]) }
}

function verifyPacked(packed, expectedPath) {
  const result = spawnSync('python3', [verifyScript, packed, runtime, expectedPath], {
    encoding: 'utf8', timeout: 180000, maxBuffer: 32 * 1024 * 1024,
  })
  assert.ifError(result.error)
  return { result, expectedPath }
}

try {
  const expected = { files: collectExpected(appDir) }
  assert.ok(expected.files.length > 0, 'application directory contains no regular files')
  const expectedPath = join(root, 'expected.json')
  writeFileSync(expectedPath, JSON.stringify(expected))

  const v2Out = join(root, 'packed-v2')
  const v2Run = spawnSync(packer, ['--runtime', runtime, '--dir', appDir, '--out', v2Out], {
    encoding: 'utf8', timeout: 300000, maxBuffer: 32 * 1024 * 1024,
  })
  assert.ifError(v2Run.error)
  assert.equal(v2Run.status, 0, v2Run.stderr)
  assert.equal(v2Run.stderr, '')
  const summary = parseSummary(v2Run.stdout)
  const v2Verify = verifyPacked(v2Out, expectedPath)
  assert.equal(v2Verify.result.status, 0, `independent v2 verification failed: ${v2Verify.result.stderr}\n${v2Verify.result.stdout}`)
  const lines = v2Verify.result.stdout.trim().split('\n')
  verified = JSON.parse(lines[lines.length - 1])
  assert.equal(summary.files, verified.entry_count)
  assert.equal(summary.output, verified.output_size)
  assert.deepEqual(verified.entries, expected.files, 'v2 manifest entries differ from the application files')

  const v1Out = join(root, 'packed-v1')
  const v1Run = spawnSync(v1Packer, ['--runtime', runtime, '--dir', appDir, '--out', v1Out, '--level', '3'], {
    encoding: 'utf8', timeout: 300000, maxBuffer: 32 * 1024 * 1024,
  })
  assert.ifError(v1Run.error)
  assert.equal(v1Run.status, 0, v1Run.stderr)
  const v1Manifest = spawnSync('python3', [v1ManifestScript, v1Out], {
    encoding: 'utf8', timeout: 120000, maxBuffer: 32 * 1024 * 1024,
  })
  assert.ifError(v1Manifest.error)
  assert.equal(v1Manifest.status, 0, `v1 manifest parse failed: ${v1Manifest.stderr}`)
  const v1 = JSON.parse(v1Manifest.stdout.trim())
  assert.deepEqual(v1.entries, verified.entries, 'v1 and v2 manifest entries differ for the same inputs')

  const leftovers = readdirSync(root).filter(name => name.startsWith('.emoon-pack'))
  assert.deepEqual(leftovers, [], 'temporary pack siblings must not remain')
  console.log(`PASS emoon-pack v2 Linux real runtime: ${verified.entry_count} files, ${verified.output_size} bytes, v1 manifest differential matched`)
} finally {
  rmSync(root, { recursive: true, force: true, maxRetries: 5, retryDelay: 50 })
}

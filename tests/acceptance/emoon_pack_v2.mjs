// macOS native acceptance test for the Pure MoonBit emoon-pack v2 CLI.
// Usage: node tests/acceptance/emoon_pack_v2.mjs [path/to/emoon_pack.exe]
//
// The generated packed output is parsed independently with Python
// struct/hashlib/zlib: footer, manifest, payload, per-chunk decode and
// hashes, entry chunk ownership, offsets, and content hashes are all checked
// without using any MoonBit code.
import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import {
  chmodSync, closeSync, existsSync, fstatSync, linkSync, lstatSync, mkdirSync,
  mkdtempSync, openSync, readFileSync, readdirSync, readSync, renameSync, rmSync, statSync,
  symlinkSync, unlinkSync, writeFileSync,
} from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const here = dirname(fileURLToPath(import.meta.url))
const packer = resolve(process.argv[2] ?? join(here, '../../_build/native/release/build/cmd/emoon_pack/emoon_pack.exe'))
assert.ok(existsSync(packer), `emoon-pack binary not found: ${packer}`)
assert.equal(spawnSync('python3', ['--version']).status, 0, 'python3 is required for independent verification')

const PY_VERIFY = String.raw`
import sys, struct, hashlib, zlib, json

def require(cond, msg):
    if not cond:
        raise AssertionError(msg)

packed_path, runtime_path, expected_path = sys.argv[1:4]
data = open(packed_path, 'rb').read()
runtime = open(runtime_path, 'rb').read()
expected = json.load(open(expected_path, 'r', encoding='utf-8'))

require(len(runtime) > 0, 'runtime is empty')
require(data[:len(runtime)] == runtime, 'packed output does not begin with the exact runtime bytes')
image = data[len(runtime):]
require(len(image) >= 256, 'image shorter than footer')
footer = image[-256:]
require(footer[0:8] == b'EMOONPK2', 'footer magic_start mismatch')
footer_len, format_version = struct.unpack_from('<HH', footer, 8)
(flags, payload_offset, payload_size, manifest_offset, manifest_size,
 entry_count, chunk_count, image_size) = struct.unpack_from('<IQQQQQQQ', footer, 12)
require(footer_len == 256, 'footer_len is not 256')
require(format_version == 2, 'format_version is not 2')
require(flags == 0, 'footer flags nonzero')
require(payload_offset == 0, 'payload_offset must be zero')
require(manifest_offset == payload_offset + payload_size, 'manifest_offset inconsistent')
require(image_size == len(image), 'image_size does not match packed output minus runtime')
require(manifest_offset + manifest_size + 256 == len(image), 'manifest/footer do not end at EOF')
require(footer[136:216] == bytes(80), 'footer reserved bytes nonzero')
require(footer[248:256] == b'2KPNOOME', 'footer magic_end mismatch')
payload_sha256 = footer[72:104]
manifest_sha256 = footer[104:136]
footer_sha256 = footer[216:248]
require(footer_sha256 == hashlib.sha256(footer[:216]).digest(), 'footer_sha256 mismatch')

payload = image[payload_offset:payload_offset + payload_size]
manifest = image[manifest_offset:manifest_offset + manifest_size]
require(hashlib.sha256(payload).digest() == payload_sha256, 'payload_sha256 mismatch')
require(hashlib.sha256(manifest).digest() == manifest_sha256, 'manifest_sha256 mismatch')

require(manifest[0:8] == b'EMANIF02', 'manifest magic mismatch')
mver, mhdr, mflags, ecount, ccount = struct.unpack_from('<HHIQQ', manifest, 8)
require((mver, mhdr, mflags) == (2, 32, 0), 'manifest header invalid')
require(ecount == entry_count and ccount == chunk_count, 'manifest/footer counts differ')

pos = 32
entries = []
for _ in range(ecount):
    (path_len,) = struct.unpack_from('<I', manifest, pos)
    pos += 4
    require(1 <= path_len <= 4096, 'path_len out of range')
    path_bytes = manifest[pos:pos + path_len]
    pos += path_len
    path_text = path_bytes.decode('utf-8')
    typ, eflags, reserved = struct.unpack_from('<BBH', manifest, pos)
    pos += 4
    require(typ == 1, 'entry type is not regular=1')
    require((eflags & ~1) == 0 and reserved == 0, 'entry flags/reserved invalid')
    (size,) = struct.unpack_from('<Q', manifest, pos)
    pos += 8
    esha = manifest[pos:pos + 32]
    pos += 32
    first, cnt = struct.unpack_from('<QQ', manifest, pos)
    pos += 16
    entries.append({
        'path': path_text, 'executable': bool(eflags & 1), 'size': size,
        'sha256': esha.hex(), 'first_chunk': first, 'chunk_count': cnt,
    })

chunks = []
for _ in range(ccount):
    codec, cflags, reserved = struct.unpack_from('<BBH', manifest, pos)
    pos += 4
    stored_offset, stored_length, plaintext_length, reserved2 = struct.unpack_from('<QQII', manifest, pos)
    pos += 24
    psha = manifest[pos:pos + 32]
    pos += 32
    ssha = manifest[pos:pos + 32]
    pos += 32
    require(cflags == 0 and reserved == 0 and reserved2 == 0, 'chunk reserved fields nonzero')
    require(codec in (1, 2), 'unsupported codec %d in packed output' % codec)
    require(1 <= stored_length <= 8388608, 'stored_length out of range')
    require(1 <= plaintext_length <= 4194304, 'plaintext_length out of range')
    chunks.append({
        'codec': codec, 'stored_offset': stored_offset,
        'stored_length': stored_length, 'plaintext_length': plaintext_length,
        'plain_sha256': psha, 'stored_sha256': ssha,
    })
require(pos == len(manifest), 'manifest has trailing bytes')

paths = [e['path'].encode('utf-8') for e in entries]
require(paths == sorted(paths), 'paths are not sorted bytewise')
require(len(set(paths)) == len(paths), 'duplicate paths in manifest')

expected_offset = 0
decoded = []
for index, chunk in enumerate(chunks):
    require(chunk['stored_offset'] == expected_offset,
            'chunk offset gap/overlap at %d' % index)
    expected_offset += chunk['stored_length']
    stored = payload[chunk['stored_offset']:chunk['stored_offset'] + chunk['stored_length']]
    require(len(stored) == chunk['stored_length'], 'stored slice out of bounds at %d' % index)
    require(hashlib.sha256(stored).digest() == chunk['stored_sha256'],
            'stored hash mismatch at %d' % index)
    if chunk['codec'] == 1:
        require(chunk['stored_length'] == chunk['plaintext_length'], 'store length mismatch')
        require(chunk['stored_sha256'] == chunk['plain_sha256'], 'store hash mismatch')
        plain = stored
    else:
        inflater = zlib.decompressobj(-15)
        plain = inflater.decompress(stored) + inflater.flush()
        require(inflater.eof, 'deflate stream truncated at %d' % index)
        require(inflater.unused_data == b'' and inflater.unconsumed_tail == b'',
                'deflate trailing data at %d' % index)
    require(len(plain) == chunk['plaintext_length'], 'plaintext length mismatch at %d' % index)
    require(hashlib.sha256(plain).digest() == chunk['plain_sha256'],
            'plaintext hash mismatch at %d' % index)
    decoded.append(plain)
require(expected_offset == payload_size, 'chunks do not end at payload_size')

next_chunk = 0
for entry in entries:
    if entry['size'] == 0:
        require(entry['first_chunk'] == 0 and entry['chunk_count'] == 0,
                'empty file chunk mapping invalid for %s' % entry['path'])
        require(entry['sha256'] == hashlib.sha256(b'').hexdigest(),
                'empty file hash invalid for %s' % entry['path'])
        continue
    require(entry['chunk_count'] > 0, 'nonempty file has no chunks: %s' % entry['path'])
    require(entry['first_chunk'] == next_chunk,
            'entry chunk ranges are not contiguous at %s' % entry['path'])
    require(entry['first_chunk'] + entry['chunk_count'] <= len(chunks),
            'entry range out of bounds for %s' % entry['path'])
    entry_hash = hashlib.sha256()
    total = 0
    for ci in range(entry['first_chunk'], entry['first_chunk'] + entry['chunk_count']):
        entry_hash.update(decoded[ci])
        total += chunks[ci]['plaintext_length']
    require(total == entry['size'], 'entry size mismatch for %s' % entry['path'])
    require(entry_hash.hexdigest() == entry['sha256'],
            'entry plaintext hash mismatch for %s' % entry['path'])
    next_chunk = entry['first_chunk'] + entry['chunk_count']
require(next_chunk == len(chunks), 'chunks are not fully owned by entries')

expected_files = expected['files']
require(len(entries) == len(expected_files),
        'entry count mismatch: got %d expected %d' % (len(entries), len(expected_files)))
for parsed, wanted in zip(entries, expected_files):
    require(parsed['path'] == wanted['path'],
            'path mismatch: got %r expected %r' % (parsed['path'], wanted['path']))
    require(parsed['executable'] == bool(wanted['executable']),
            'executable flag mismatch for %s' % parsed['path'])
    require(parsed['size'] == wanted['size'] and parsed['sha256'] == wanted['sha256'],
            'content hash/size mismatch for %s' % parsed['path'])
    if 'chunks' in wanted:
        got_codecs = [chunks[ci]['codec'] for ci in range(parsed['first_chunk'], parsed['first_chunk'] + parsed['chunk_count'])]
        require(got_codecs == wanted['chunks'],
                'codec selection mismatch for %s: got %r expected %r' %
                (parsed['path'], got_codecs, wanted['chunks']))
    if 'chunk_count' in wanted:
        require(parsed['chunk_count'] == wanted['chunk_count'],
                'chunk count mismatch for %s' % parsed['path'])
if 'all_codec' in expected:
    require(all(c['codec'] == expected['all_codec'] for c in chunks),
            'not all chunks use the expected codec')
if 'min_chunks' in expected:
    require(len(chunks) >= expected['min_chunks'], 'too few chunks in packed output')

print(json.dumps({
    'entry_count': len(entries), 'chunk_count': len(chunks),
    'payload_size': payload_size, 'manifest_size': manifest_size,
    'image_size': len(image), 'output_size': len(data),
    'payload_sha256': payload_sha256.hex(),
}))
`

const root = mkdtempSync(join(tmpdir(), 'emoon-pack-v2-'))
const pythonVerify = join(root, 'verify_v2.py')
writeFileSync(pythonVerify, PY_VERIFY)
let passed = 0
const skipped = []
let expectedSerial = 0

function ok(name) {
  passed += 1
  console.log(`ok ${passed} - ${name}`)
}
function skip(name, reason) {
  skipped.push(`${name}: ${reason}`)
  console.log(`skip - ${name} (${reason})`)
}
function sha256(buf) {
  return createHash('sha256').update(buf).digest('hex')
}
function runPacker(args, options = {}) {
  const result = spawnSync(packer, args, {
    encoding: 'utf8', timeout: 180000, maxBuffer: 16 * 1024 * 1024, ...options,
  })
  assert.ifError(result.error)
  return result
}
function parseSummary(stdout) {
  const match = stdout.trim().match(/^packed (\d+) files, (\d+) uncompressed bytes, payload (\d+) bytes, output (\d+) bytes$/)
  assert.ok(match, `unexpected summary: ${JSON.stringify(stdout)}`)
  return {
    files: Number(match[1]), uncompressed: Number(match[2]),
    payload: Number(match[3]), output: Number(match[4]),
  }
}
function tempSiblings(dir) {
  return readdirSync(dir).filter(name => name.startsWith('.emoon-pack.tmp-'))
}
function collectExpected(dir) {
  const out = []
  function walk(absDir, prefix) {
    const names = readdirSync(absDir, { encoding: 'buffer' })
    for (const nameBytes of names) {
      const name = nameBytes.toString('utf8')
      const full = Buffer.concat([Buffer.from(absDir), Buffer.from('/'), nameBytes])
      const rel = prefix ? `${prefix}/${name}` : name
      const st = statSync(full)
      if (st.isDirectory()) {
        walk(full.toString(), rel)
      } else if (st.isFile()) {
        const content = readFileSync(full)
        out.push({
          path: rel, executable: (st.mode & 0o111) !== 0,
          size: content.length, sha256: sha256(content),
        })
      } else {
        throw new Error(`unexpected file type for ${rel}`)
      }
    }
  }
  walk(dir, '')
  out.sort((a, b) => Buffer.compare(Buffer.from(a.path, 'utf8'), Buffer.from(b.path, 'utf8')))
  return out
}
function verifyPacked(packed, runtime, expected, label) {
  expectedSerial += 1
  const expectedPath = join(root, `expected-${expectedSerial}.json`)
  writeFileSync(expectedPath, JSON.stringify(expected))
  const result = spawnSync('python3', [pythonVerify, packed, runtime, expectedPath], {
    encoding: 'utf8', timeout: 120000, maxBuffer: 16 * 1024 * 1024,
  })
  assert.ifError(result.error)
  assert.equal(result.status, 0, `independent Python verification failed for ${label}: ${result.stderr}\n${result.stdout}`)
  const lines = result.stdout.trim().split('\n')
  return JSON.parse(lines[lines.length - 1])
}
function makeRuntime(dir, name = 'runtime', content = '#!/bin/sh\necho emoon-runtime\n', mode = 0o755) {
  const runtime = join(dir, name)
  writeFileSync(runtime, content)
  chmodSync(runtime, mode)
  return runtime
}
function makeValidDist(dir) {
  mkdirSync(dir, { recursive: true })
  mkdirSync(join(dir, 'sub/deep'), { recursive: true })
  writeFileSync(join(dir, 'ok.txt'), 'ok\n')
  writeFileSync(join(dir, 'sub/keep.txt'), 'keep\n')
  return dir
}
function expectRejection(caseName, setup, extraArgs = [], pattern = null) {
  const caseDir = join(root, caseName)
  mkdirSync(caseDir, { recursive: true })
  const runtime = makeRuntime(caseDir)
  const dist = makeValidDist(join(caseDir, 'dist'))
  const out = join(caseDir, 'out')
  const context = { caseDir, runtime, dist, out, extraArgs, pattern }
  setup?.(context)
  const result = runPacker(['--runtime', context.runtime, '--dir', context.dist, '--out', context.out, ...context.extraArgs])
  assert.equal(result.status, 1, `${caseName}: expected packing exit 1, got ${result.status}; stderr=${result.stderr}`)
  assert.match(result.stderr, /^emoon-pack: /, `${caseName}: stderr must start with emoon-pack: `)
  if (pattern) assert.match(result.stderr, pattern, `${caseName}: unexpected error message: ${result.stderr}`)
  assert.ok(!existsSync(context.out), `${caseName}: output must not be created on failure`)
  assert.deepEqual(tempSiblings(context.caseDir), [], `${caseName}: temporary sibling leaked`)
  return { ...context, result }
}

try {
  // -------------------------------------------------------------------------
  // 1. Normal distribution: nested dirs, hidden, empty, executable, license,
  //    asset, in-root file and directory symlinks, deterministic output.
  // -------------------------------------------------------------------------
  const normalDir = join(root, 'normal')
  mkdirSync(normalDir)
  const runtime = makeRuntime(normalDir)
  const dist = join(normalDir, 'dist')
  mkdirSync(join(dist, 'assets'), { recursive: true })
  mkdirSync(join(dist, 'nested/deep'), { recursive: true })
  mkdirSync(join(dist, 'real-dir'), { recursive: true })
  writeFileSync(join(dist, '.hidden'), 'hidden file\n')
  writeFileSync(join(dist, 'LICENSE'), 'MIT License\n\nPermission is hereby granted.\n')
  writeFileSync(join(dist, 'empty.txt'), Buffer.alloc(0))
  writeFileSync(join(dist, 'caf\u00e9.txt'), 'unicode nfc\n')
  writeFileSync(join(dist, 'assets/logo.png'), Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 1, 2, 3, 0xff, 0xfe, 0x7f]))
  writeFileSync(join(dist, 'nested/deep/readme.txt'), 'deep readme\n'.repeat(8))
  writeFileSync(join(dist, 'nested/deep/script.sh'), '#!/bin/sh\necho script\n')
  chmodSync(join(dist, 'nested/deep/script.sh'), 0o755)
  writeFileSync(join(dist, 'file-symlink-target.txt'), 'target via file symlink\n')
  symlinkSync('file-symlink-target.txt', join(dist, 'file-symlink.txt'))
  symlinkSync('../assets/logo.png', join(dist, 'nested/up-to-logo.png'))
  writeFileSync(join(dist, 'real-dir/sub.txt'), 'real dir content\n')
  symlinkSync('real-dir', join(dist, 'dir-link'))
  const normalExpected = { files: collectExpected(dist) }
  const normalPaths = normalExpected.files.map(entry => entry.path)
  assert.ok(normalPaths.includes('.hidden'))
  assert.ok(normalPaths.includes('dir-link/sub.txt'))
  assert.ok(normalPaths.includes('nested/up-to-logo.png'))
  assert.equal(normalExpected.files.find(entry => entry.path === 'nested/deep/script.sh').executable, true)
  assert.equal(normalExpected.files.find(entry => entry.path === '.hidden').executable, false)
  const normalUncompressed = normalExpected.files.reduce((sum, entry) => sum + entry.size, 0)

  const normalOut = join(normalDir, 'out')
  const normalRun = runPacker(['--runtime', runtime, '--dir', dist, '--out', normalOut])
  assert.equal(normalRun.status, 0, normalRun.stderr)
  assert.equal(normalRun.stderr, '')
  const normalSummary = parseSummary(normalRun.stdout)
  const normalVerified = verifyPacked(normalOut, runtime, normalExpected, 'normal')
  assert.equal(normalSummary.files, normalExpected.files.length)
  assert.equal(normalSummary.uncompressed, normalUncompressed)
  assert.equal(normalSummary.payload, normalVerified.payload_size)
  assert.equal(normalSummary.output, normalVerified.output_size)
  assert.equal(normalVerified.entry_count, normalExpected.files.length)
  assert.equal(statSync(normalOut).mode & 0o7777, 0o755)
  assert.deepEqual(tempSiblings(normalDir), [])
  ok('normal pack: hidden/empty/executable/nested/license/asset + in-root file and dir symlinks; independent Python parse')

  const deterministicOut = join(normalDir, 'out-deterministic')
  const deterministicRun = runPacker(['--runtime', runtime, '--dir', dist, '--out', deterministicOut])
  assert.equal(deterministicRun.status, 0, deterministicRun.stderr)
  assert.deepEqual(readFileSync(deterministicOut), readFileSync(normalOut), 'same inputs must produce byte-identical output')
  assert.equal(deterministicRun.stdout, normalRun.stdout)
  ok('deterministic output: repacking same runtime/distribution is byte-identical')

  const storeOut = join(normalDir, 'out-store')
  const storeRun = runPacker(['--runtime', runtime, '--dir', dist, '--out', storeOut, '--compression', 'store', '--level', '99'])
  assert.equal(storeRun.status, 0, storeRun.stderr)
  const storeSummary = parseSummary(storeRun.stdout)
  const storeVerified = verifyPacked(storeOut, runtime, { ...normalExpected, all_codec: 1 }, 'store')
  assert.equal(storeSummary.payload, normalUncompressed, 'store payload must equal uncompressed bytes')
  assert.equal(storeSummary.output, storeVerified.output_size)
  ok('--compression store ignores --level 99 and uses store codec for every chunk')

  for (const level of ['0', '9']) {
    const out = join(normalDir, `out-deflate-${level}`)
    const result = runPacker(['--runtime', runtime, '--dir', dist, '--out', out, '--level', level])
    assert.equal(result.status, 0, `deflate level ${level}: ${result.stderr}`)
    verifyPacked(out, runtime, normalExpected, `deflate level ${level}`)
    assert.deepEqual(tempSiblings(normalDir), [])
  }
  ok('deflate levels 0 and 9 are accepted and produce independently verified output')

  // Overwriting an existing output is atomic: an already-open descriptor for
  // the old inode still sees the old bytes, while the path has the new file.
  const atomicOut = join(normalDir, 'atomic-out')
  writeFileSync(atomicOut, 'OLD-OUTPUT-SENTINEL\n')
  const oldIno = statSync(atomicOut).ino
  const oldFd = openSync(atomicOut, 'r')
  try {
    const atomicRun = runPacker(['--runtime', runtime, '--dir', dist, '--out', atomicOut])
    assert.equal(atomicRun.status, 0, atomicRun.stderr)
    const oldBuffer = Buffer.alloc(64)
    const oldRead = readSync(oldFd, oldBuffer, 0, oldBuffer.length, 0)
    assert.equal(oldBuffer.subarray(0, oldRead).toString('utf8'), 'OLD-OUTPUT-SENTINEL\n')
    assert.notEqual(fstatSync(oldFd).ino, statSync(atomicOut).ino)
    assert.notEqual(statSync(atomicOut).ino, oldIno)
    assert.notEqual(statSync(atomicOut).mode & 0o7777, 0o600)
    const overwrittenVerified = verifyPacked(atomicOut, runtime, normalExpected, 'atomic overwrite')
    assert.equal(parseSummary(atomicRun.stdout).output, overwrittenVerified.output_size)
    assert.deepEqual(tempSiblings(normalDir), [])
  } finally {
    closeSync(oldFd)
  }
  ok('existing output overwrite is atomic rename replacement and leaves no temporary sibling')

  // Runtime permission mode is reflected (low nine bits plus owner r/x);
  // setuid is never propagated.
  const runtime640 = makeRuntime(normalDir, 'runtime-640', 'MODE-RUNTIME-0640\n', 0o640)
  const out640 = join(normalDir, 'out-mode-640')
  const run640 = runPacker(['--runtime', runtime640, '--dir', dist, '--out', out640])
  assert.equal(run640.status, 0, run640.stderr)
  assert.equal(statSync(out640).mode & 0o7777, 0o740)
  verifyPacked(out640, runtime640, normalExpected, 'runtime mode 0640')

  const runtime4755 = makeRuntime(normalDir, 'runtime-4755', 'MODE-RUNTIME-4755\n', 0o4755)
  const out4755 = join(normalDir, 'out-mode-4755')
  const run4755 = runPacker(['--runtime', runtime4755, '--dir', dist, '--out', out4755])
  assert.equal(run4755.status, 0, run4755.stderr)
  assert.equal(statSync(out4755).mode & 0o7777, 0o755, 'setuid must not be propagated')
  assert.equal(statSync(out4755).mode & 0o4000, 0)
  verifyPacked(out4755, runtime4755, normalExpected, 'runtime mode 4755')
  ok('runtime mode reflection: 0640 -> 0740, 4755 -> 0755 with setuid stripped')

  // -------------------------------------------------------------------------
  // 2. Symlink, special-file, alias, and output-location rejections.
  // -------------------------------------------------------------------------
  const outsideFile = join(root, 'outside-file')
  writeFileSync(outsideFile, 'outside\n')

  expectRejection('symlink-escape-top', ({ dist: d }) => {
    symlinkSync('../outside-file', join(d, 'escape'))
  }, [], /escapes the distribution root/)
  ok('reject symlink escaping root via top-level ..')

  expectRejection('symlink-escape-deep', ({ dist: d }) => {
    symlinkSync('../../../outside-file', join(d, 'sub/deep/escape'))
  }, [], /escapes the distribution root/)
  ok('reject deeply nested symlink whose .. target escapes root')

  expectRejection('symlink-dangling', ({ dist: d }) => {
    symlinkSync('missing-target', join(d, 'dangling'))
  }, [], /dangling|missing/)
  ok('reject dangling symlink')

  expectRejection('symlink-absolute', ({ dist: d }) => {
    symlinkSync(outsideFile, join(d, 'absolute-link'))
  }, [], /absolute symbolic link target/)
  ok('reject absolute symlink target')

  if (process.platform === 'linux') {
    expectRejection('symlink-proc-magic', ({ dist: d }) => {
      symlinkSync('/proc/self/fd/0', join(d, 'proc-self-fd'))
    }, [], /absolute symbolic link target/)
    ok('reject Linux /proc/self/fd magic-link symlink')
  }

  expectRejection('symlink-file-loop', ({ dist: d }) => {
    symlinkSync('self-loop', join(d, 'self-loop'))
  }, [], /symbolic link depth exceeds 40/)
  ok('reject self-referential symlink (depth > 40)')

  {
    const caseDir = join(root, 'symlink-chain-41')
    mkdirSync(caseDir)
    const rt = makeRuntime(caseDir)
    const d = join(caseDir, 'dist')
    mkdirSync(d)
    writeFileSync(join(d, 'target.txt'), 'target\n')
    let previous = 'target.txt'
    for (let index = 1; index <= 41; index++) {
      symlinkSync(previous, join(d, `l${index}`))
      previous = `l${index}`
    }
    const out = join(caseDir, 'out')
    const result = runPacker(['--runtime', rt, '--dir', d, '--out', out])
    assert.equal(result.status, 1, result.stderr)
    assert.match(result.stderr, /symbolic link depth exceeds 40/)
    assert.ok(!existsSync(out))
    assert.deepEqual(tempSiblings(caseDir), [])
    ok('reject symlink chain depth 41')
  }
  {
    const caseDir = join(root, 'symlink-chain-40')
    mkdirSync(caseDir)
    const rt = makeRuntime(caseDir)
    const d = join(caseDir, 'dist')
    mkdirSync(d)
    writeFileSync(join(d, 'target.txt'), 'target\n')
    let previous = 'target.txt'
    for (let index = 1; index <= 40; index++) {
      symlinkSync(previous, join(d, `l${index}`))
      previous = `l${index}`
    }
    const out = join(caseDir, 'out')
    const result = runPacker(['--runtime', rt, '--dir', d, '--out', out])
    assert.equal(result.status, 0, result.stderr)
    // Node's own stat() stops at the host kernel's symlink limit, so build
    // the expected entry list directly: target.txt plus l1..l40 all resolve
    // to the same regular-file bytes and are emitted as regular entries.
    const targetBytes = Buffer.from('target\n')
    const expectedFiles = [{
      path: 'target.txt', executable: false, size: targetBytes.length, sha256: sha256(targetBytes),
    }]
    for (let index = 1; index <= 40; index++) {
      expectedFiles.push({
        path: `l${index}`, executable: false, size: targetBytes.length, sha256: sha256(targetBytes),
      })
    }
    expectedFiles.sort((a, b) => Buffer.compare(Buffer.from(a.path, 'utf8'), Buffer.from(b.path, 'utf8')))
    const verifiedChain = verifyPacked(out, rt, { files: expectedFiles }, 'symlink chain 40')
    assert.equal(verifiedChain.entry_count, 41)
    ok('accept symlink chain depth 40 and dereference every logical link as a regular entry')
  }

  expectRejection('dir-symlink-loop', ({ dist: d }) => {
    symlinkSync('..', join(d, 'sub/deep/up'))
  }, [], /directory traversal loop/)
  ok('reject directory symlink loop to an active ancestor')

  {
    const probe = spawnSync('mkfifo', [join(root, 'mkfifo-probe')], { encoding: 'utf8' })
    if (probe.error || probe.status !== 0) {
      skip('reject FIFO special file', 'mkfifo unavailable')
    } else {
      expectRejection('special-fifo', ({ dist: d }) => {
        const made = spawnSync('mkfifo', [join(d, 'pipe')], { encoding: 'utf8' })
        assert.equal(made.status, 0, made.stderr)
      }, [], /special file/)
      ok('reject FIFO special file')
    }
  }

  {
    const caseDir = join(root, 'symlink-root')
    mkdirSync(caseDir)
    const rt = makeRuntime(caseDir)
    const d = makeValidDist(join(caseDir, 'dist'))
    const link = join(caseDir, 'dist-link')
    symlinkSync(d, link)
    const out = join(caseDir, 'out')
    const result = runPacker(['--runtime', rt, '--dir', link, '--out', out])
    assert.equal(result.status, 1, result.stderr)
    assert.match(result.stderr, /distribution root must not be a symbolic link/)
    assert.ok(!existsSync(out))
    assert.deepEqual(tempSiblings(caseDir), [])
    ok('reject symlinked input root (final component)')
  }
  {
    const caseDir = join(root, 'symlink-runtime')
    mkdirSync(caseDir)
    const rt = makeRuntime(caseDir)
    const d = makeValidDist(join(caseDir, 'dist'))
    const link = join(caseDir, 'runtime-link')
    symlinkSync(rt, link)
    const out = join(caseDir, 'out')
    const result = runPacker(['--runtime', link, '--dir', d, '--out', out])
    assert.equal(result.status, 1, result.stderr)
    assert.match(result.stderr, /runtime path must not be a symbolic link/)
    assert.ok(!existsSync(out))
    assert.deepEqual(tempSiblings(caseDir), [])
    ok('reject symlinked runtime (final component)')
  }

  {
    const caseDir = join(root, 'output-inside-input')
    mkdirSync(caseDir)
    const rt = makeRuntime(caseDir)
    const d = makeValidDist(join(caseDir, 'dist'))
    for (const candidate of [join(d, 'new-output'), join(d, 'sub/deep/new-output')]) {
      const result = runPacker(['--runtime', rt, '--dir', d, '--out', candidate])
      assert.equal(result.status, 1, result.stderr)
      assert.match(result.stderr, /output path must not be inside the distribution root/)
      assert.ok(!existsSync(candidate), 'output must not be created inside input tree')
    }
    assert.deepEqual(tempSiblings(d), [])
    assert.deepEqual(tempSiblings(caseDir), [])
    // Existing file inside input tree must not be replaced.
    const existing = join(d, 'preexisting-output')
    writeFileSync(existing, 'INPUT-FILE-SENTINEL\n')
    const existingRun = runPacker(['--runtime', rt, '--dir', d, '--out', existing])
    assert.equal(existingRun.status, 1, existingRun.stderr)
    assert.match(existingRun.stderr, /output path must not be inside the distribution root/)
    assert.equal(readFileSync(existing, 'utf8'), 'INPUT-FILE-SENTINEL\n')
    assert.deepEqual(tempSiblings(d), [])
    // A symlinked parent that resolves inside the input tree is also rejected.
    const parentLink = join(caseDir, 'parent-link')
    symlinkSync(d, parentLink)
    const viaLink = join(parentLink, 'new-via-link')
    const linkRun = runPacker(['--runtime', rt, '--dir', d, '--out', viaLink])
    assert.equal(linkRun.status, 1, linkRun.stderr)
    assert.match(linkRun.stderr, /output path must not be inside the distribution root/)
    assert.ok(!existsSync(join(d, 'new-via-link')))
    assert.deepEqual(tempSiblings(caseDir), [])
    assert.deepEqual(tempSiblings(d), [])
    ok('reject output inside input tree (new, nested, existing file, symlinked parent) without creating anything there')
  }

  {
    const caseDir = join(root, 'output-aliases-runtime')
    mkdirSync(caseDir)
    const rt = makeRuntime(caseDir)
    const d = makeValidDist(join(caseDir, 'dist'))
    const runtimeBefore = readFileSync(rt)
    // Direct output == runtime.
    let result = runPacker(['--runtime', rt, '--dir', d, '--out', rt])
    assert.equal(result.status, 1, result.stderr)
    assert.match(result.stderr, /runtime executable/)
    assert.deepEqual(readFileSync(rt), runtimeBefore)
    // Hard link to runtime.
    const hard = join(caseDir, 'runtime-hardlink')
    linkSync(rt, hard)
    result = runPacker(['--runtime', rt, '--dir', d, '--out', hard])
    assert.equal(result.status, 1, result.stderr)
    assert.match(result.stderr, /runtime executable/)
    assert.deepEqual(readFileSync(rt), runtimeBefore)
    assert.deepEqual(readFileSync(hard), runtimeBefore)
    // Symlink to runtime as output.
    const symlinkOut = join(caseDir, 'runtime-symlink-out')
    symlinkSync(rt, symlinkOut)
    result = runPacker(['--runtime', rt, '--dir', d, '--out', symlinkOut])
    assert.equal(result.status, 1, result.stderr)
    assert.match(result.stderr, /alias the runtime executable|runtime executable/)
    assert.ok(lstatSync(symlinkOut).isSymbolicLink())
    assert.deepEqual(readFileSync(rt), runtimeBefore)
    assert.deepEqual(tempSiblings(caseDir), [])
    ok('reject output aliasing runtime by same path, hard link inode, and symlink')
  }

  {
    const caseDir = join(root, 'runtime-dir-empty')
    mkdirSync(caseDir)
    const d = makeValidDist(join(caseDir, 'dist'))
    const emptyRuntime = join(caseDir, 'empty-runtime')
    writeFileSync(emptyRuntime, Buffer.alloc(0))
    const out = join(caseDir, 'out')
    let result = runPacker(['--runtime', join(caseDir, 'dist'), '--dir', d, '--out', out])
    assert.equal(result.status, 1, result.stderr)
    assert.match(result.stderr, /not a regular file|directory/)
    assert.ok(!existsSync(out))
    result = runPacker(['--runtime', emptyRuntime, '--dir', d, '--out', out])
    assert.equal(result.status, 1, result.stderr)
    assert.match(result.stderr, /empty/)
    assert.ok(!existsSync(out))
    const outDir = join(caseDir, 'out-dir')
    mkdirSync(outDir)
    const rt = makeRuntime(caseDir)
    result = runPacker(['--runtime', rt, '--dir', d, '--out', outDir])
    assert.equal(result.status, 1, result.stderr)
    assert.match(result.stderr, /not a regular file/)
    assert.deepEqual(tempSiblings(caseDir), [])
    result = runPacker(['--runtime', rt, '--dir', d, '--out', join(caseDir, 'missing-parent', 'out')])
    assert.equal(result.status, 1, result.stderr)
    assert.match(result.stderr, /output parent directory/)
    assert.deepEqual(tempSiblings(caseDir), [])
    ok('reject directory/empty runtime, existing directory output, and missing output parent')
  }

  // -------------------------------------------------------------------------
  // 3. Invalid names: non-NFC, invalid UTF-8, control char, backslash,
  //    caseless collision (when the host filesystem can hold both names).
  // -------------------------------------------------------------------------
  {
    const caseDir = join(root, 'name-nfd')
    mkdirSync(caseDir)
    const rt = makeRuntime(caseDir)
    const d = join(caseDir, 'dist')
    mkdirSync(d)
    const nfdName = Buffer.from('cafe\u0301.txt', 'utf8')
    writeFileSync(Buffer.concat([Buffer.from(d + '/'), nfdName]), 'non-nfc\n')
    const out = join(caseDir, 'out')
    const result = runPacker(['--runtime', rt, '--dir', d, '--out', out])
    assert.equal(result.status, 1, result.stderr)
    assert.match(result.stderr, /invalid path/)
    assert.match(result.stderr, /PathNotNfc/)
    assert.ok(!existsSync(out))
    assert.deepEqual(tempSiblings(caseDir), [])
    unlinkSync(Buffer.concat([Buffer.from(d + '/'), nfdName]))
    ok('reject non-NFC filename (NFD cafe + combining acute) with PathNotNfc')
  }
  {
    const caseDir = join(root, 'name-invalid-utf8')
    mkdirSync(caseDir)
    const rt = makeRuntime(caseDir)
    const d = join(caseDir, 'dist')
    mkdirSync(d)
    const badName = Buffer.from([0x62, 0x61, 0x64, 0xff, 0x2e, 0x74, 0x78, 0x74])
    const badPath = Buffer.concat([Buffer.from(d + '/'), badName])
    let created = false
    try {
      writeFileSync(badPath, 'invalid utf8\n')
      created = existsSync(badPath)
    } catch (error) {
      if (error.code !== 'EILSEQ' && error.code !== 'ENILSEQ' && error.code !== 'EINVAL') throw error
    }
    if (created) {
      const out = join(caseDir, 'out')
      const result = runPacker(['--runtime', rt, '--dir', d, '--out', out])
      assert.equal(result.status, 1, result.stderr)
      assert.match(result.stderr, /invalid path/)
      assert.match(result.stderr, /PathInvalidUtf8/)
      assert.ok(!existsSync(out))
      assert.deepEqual(tempSiblings(caseDir), [])
      unlinkSync(badPath)
      ok('reject invalid UTF-8 filename bytes with PathInvalidUtf8')
    } else {
      skip('invalid UTF-8 filename e2e', 'host filesystem rejects invalid UTF-8 filename bytes at creation (EILSEQ); covered by pure builder unit test')
    }
  }
  {
    const caseDir = join(root, 'name-control-backslash')
    mkdirSync(caseDir)
    const rt = makeRuntime(caseDir)
    const d = join(caseDir, 'dist')
    mkdirSync(d)
    const controlName = Buffer.from('bad\nname.txt', 'utf8')
    const backslashName = Buffer.from('bad\\name.txt', 'utf8')
    writeFileSync(Buffer.concat([Buffer.from(d + '/'), controlName]), 'control\n')
    let out = join(caseDir, 'out-control')
    let result = runPacker(['--runtime', rt, '--dir', d, '--out', out])
    assert.equal(result.status, 1, result.stderr)
    assert.match(result.stderr, /PathAsciiControl/)
    assert.ok(!existsSync(out))
    unlinkSync(Buffer.concat([Buffer.from(d + '/'), controlName]))
    writeFileSync(Buffer.concat([Buffer.from(d + '/'), backslashName]), 'backslash\n')
    out = join(caseDir, 'out-backslash')
    result = runPacker(['--runtime', rt, '--dir', d, '--out', out])
    assert.equal(result.status, 1, result.stderr)
    assert.match(result.stderr, /PathBackslash/)
    assert.ok(!existsSync(out))
    assert.deepEqual(tempSiblings(caseDir), [])
    unlinkSync(Buffer.concat([Buffer.from(d + '/'), backslashName]))
    ok('reject control character and backslash filenames')
  }
  {
    const caseDir = join(root, 'name-caseless')
    mkdirSync(caseDir)
    const rt = makeRuntime(caseDir)
    const d = join(caseDir, 'dist')
    mkdirSync(d)
    writeFileSync(join(d, 'Readme.txt'), 'one\n')
    let distinct = true
    try {
      writeFileSync(join(d, 'readme.txt'), 'two\n')
    } catch (error) {
      distinct = false
    }
    const names = readdirSync(d, { encoding: 'buffer' }).map(b => b.toString('hex'))
    distinct = distinct && names.length === 2
    if (distinct) {
      const out = join(caseDir, 'out')
      const result = runPacker(['--runtime', rt, '--dir', d, '--out', out])
      assert.equal(result.status, 1, result.stderr)
      assert.match(result.stderr, /caseless path collision/)
      assert.ok(!existsSync(out))
      assert.deepEqual(tempSiblings(caseDir), [])
      ok('reject caseless collision Readme.txt vs readme.txt')
    } else {
      skip('caseless collision filename e2e', 'host filesystem folds Readme.txt/readme.txt to one name; covered by builder wasm-gc and native unit tests')
    }
  }

  // -------------------------------------------------------------------------
  // 4. >4 MiB multi-chunk inputs, independent Python parse, store fallback,
  //    deflate selection, level 0 store fallback.
  // -------------------------------------------------------------------------
  function prngBytes(length, seed) {
    const buffer = Buffer.allocUnsafe(length)
    let state = seed >>> 0
    for (let offset = 0; offset + 4 <= length; offset += 4) {
      state ^= state << 13; state >>>= 0
      state ^= state >>> 17
      state ^= state << 5; state >>>= 0
      buffer.writeUInt32LE(state, offset)
    }
    for (let offset = length - (length % 4); offset < length; offset++) buffer[offset] = (state >>> (8 * (offset % 4))) & 0xff
    return buffer
  }
  const bigDir = join(root, 'big')
  mkdirSync(bigDir)
  const bigRuntime = makeRuntime(bigDir)
  const bigDist = join(bigDir, 'dist')
  mkdirSync(bigDist)
  const MiB = 1024 * 1024
  const bigCompressible = Buffer.alloc(5 * MiB + 12345, 0x41)
  const bigRandom = prngBytes(4 * MiB + 512 * 1024, 0xc0ffee01)
  const bigMixed = Buffer.concat([Buffer.alloc(4 * MiB, 0x42), prngBytes(64, 0x12345678)])
  writeFileSync(join(bigDist, 'big-compressible.txt'), bigCompressible)
  writeFileSync(join(bigDist, 'big-mixed.bin'), bigMixed)
  writeFileSync(join(bigDist, 'big-random.bin'), bigRandom)
  writeFileSync(join(bigDist, 'empty-at-end.bin'), Buffer.alloc(0))
  writeFileSync(join(bigDist, 'tiny.txt'), 'tiny\n')
  const bigExpected = { files: collectExpected(bigDist) }
  for (const entry of bigExpected.files) {
    if (entry.path === 'big-compressible.txt') {
      entry.chunks = [2, 2]
      entry.chunk_count = 2
    } else if (entry.path === 'big-random.bin') {
      entry.chunks = [1, 1]
      entry.chunk_count = 2
    } else if (entry.path === 'big-mixed.bin') {
      entry.chunks = [2, 1]
      entry.chunk_count = 2
    } else if (entry.path === 'empty-at-end.bin') {
      entry.chunk_count = 0
    } else if (entry.path === 'tiny.txt') {
      entry.chunks = [1]
      entry.chunk_count = 1
    }
  }
  const bigOut = join(bigDir, 'out')
  const bigRun = runPacker(['--runtime', bigRuntime, '--dir', bigDist, '--out', bigOut])
  assert.equal(bigRun.status, 0, bigRun.stderr)
  const bigSummary = parseSummary(bigRun.stdout)
  const bigVerified = verifyPacked(bigOut, bigRuntime, { ...bigExpected, min_chunks: 7 }, 'big multi-chunk')
  assert.equal(bigSummary.files, bigExpected.files.length)
  assert.equal(bigSummary.uncompressed, bigCompressible.length + bigRandom.length + bigMixed.length + 5)
  assert.equal(bigSummary.payload, bigVerified.payload_size)
  assert.equal(bigSummary.output, bigVerified.output_size)
  assert.equal(bigVerified.chunk_count, 7)
  assert.deepEqual(tempSiblings(bigDir), [])
  ok('>4MiB compressible/incompressible/mixed inputs: chunk splitting, deflate/store per-chunk selection, empty file, independent Python decode')

  const bigLevel0Out = join(bigDir, 'out-level0')
  const bigLevel0Expected = { files: collectExpected(bigDist) }
  for (const entry of bigLevel0Expected.files) {
    if (entry.path === 'big-compressible.txt' || entry.path === 'big-random.bin' || entry.path === 'big-mixed.bin') {
      entry.chunks = [1, 1]
      entry.chunk_count = 2
    } else if (entry.path === 'empty-at-end.bin') {
      entry.chunk_count = 0
    } else if (entry.path === 'tiny.txt') {
      entry.chunks = [1]
      entry.chunk_count = 1
    }
  }
  const bigLevel0Run = runPacker(['--runtime', bigRuntime, '--dir', bigDist, '--out', bigLevel0Out, '--level', '0'])
  assert.equal(bigLevel0Run.status, 0, bigLevel0Run.stderr)
  verifyPacked(bigLevel0Out, bigRuntime, { ...bigLevel0Expected, all_codec: 1 }, 'big deflate level 0 fallback')
  ok('deflate level 0 falls back to store for every chunk (deflate candidate is not strictly smaller)')

  // -------------------------------------------------------------------------
  // 5. Failure after the temporary output has been created preserves the old
  //    output and removes the temporary sibling.
  // -------------------------------------------------------------------------
  {
    const caseDir = join(root, 'fail-after-stage')
    mkdirSync(caseDir)
    const rt = makeRuntime(caseDir)
    const d = join(caseDir, 'dist')
    mkdirSync(d)
    writeFileSync(join(d, 'a-big.bin'), Buffer.alloc(96 * MiB, 0x43))
    writeFileSync(join(d, 'z-target.txt'), 'will disappear during packing\n')
    const outDir = join(caseDir, 'outdir')
    mkdirSync(outDir)
    const out = join(outDir, 'out')
    writeFileSync(out, 'OLD OUTPUT BEFORE FAILURE\n')
    const child = spawn(packer, ['--runtime', rt, '--dir', d, '--out', out], {
      stdio: ['ignore', 'pipe', 'pipe'],
    })
    let stdout = ''
    let stderr = ''
    child.stdout.on('data', chunk => { stdout += chunk })
    child.stderr.on('data', chunk => { stderr += chunk })
    let seenTemp = false
    let killed = false
    const watcher = setInterval(() => {
      if (seenTemp) return
      const names = readdirSync(outDir)
      if (names.some(name => name.startsWith('.emoon-pack.tmp-'))) {
        seenTemp = true
        try { unlinkSync(join(d, 'z-target.txt')) } catch { /* already gone */ }
      }
    }, 1)
    const safety = setTimeout(() => { killed = true; child.kill('SIGKILL') }, 60000)
    const code = await new Promise(resolveCode => child.on('close', resolveCode))
    clearInterval(watcher)
    clearTimeout(safety)
    assert.equal(killed, false, 'packing timed out in failure-after-stage test')
    assert.equal(code, 1, `expected packing failure, stdout=${stdout} stderr=${stderr}`)
    assert.ok(seenTemp, 'test did not observe the staged temporary sibling before the process finished')
    assert.match(stderr, /^emoon-pack: /)
    assert.match(stderr, /z-target|dangling|missing/)
    assert.equal(readFileSync(out, 'utf8'), 'OLD OUTPUT BEFORE FAILURE\n', 'old output must be preserved on failure')
    assert.deepEqual(readdirSync(outDir), ['out'], 'temporary sibling must be removed on failure')
    ok('failure after staging (source removed mid-pack) preserves old output and removes temporary sibling')
  }

  // -------------------------------------------------------------------------
  // 5b. After scanning, replace a directory with a symlink to an outside
  //     directory. Source re-opening must still confine resolution to the
  //     original distribution root and must not publish a partial output.
  // -------------------------------------------------------------------------
  {
    const caseDir = join(root, 'post-scan-symlink-swap')
    mkdirSync(caseDir)
    const rt = makeRuntime(caseDir)
    const d = join(caseDir, 'dist')
    mkdirSync(join(d, 'zdir'), { recursive: true })
    writeFileSync(join(d, 'a-big.bin'), Buffer.alloc(96 * MiB, 0x44))
    writeFileSync(join(d, 'zdir', 'target.txt'), 'original target\n')
    const outside = join(caseDir, 'outside')
    mkdirSync(outside)
    writeFileSync(join(outside, 'target.txt'), 'outside secret\n')
    const outDir = join(caseDir, 'outdir')
    mkdirSync(outDir)
    const out = join(outDir, 'out')
    writeFileSync(out, 'OLD OUTPUT BEFORE SWAP\n')
    const child = spawn(packer, ['--runtime', rt, '--dir', d, '--out', out], {
      stdio: ['ignore', 'pipe', 'pipe'],
    })
    let stdout = ''
    let stderr = ''
    child.stdout.on('data', chunk => { stdout += chunk })
    child.stderr.on('data', chunk => { stderr += chunk })
    let swapped = false
    let killed = false
    const watcher = setInterval(() => {
      if (swapped) return
      const names = readdirSync(outDir)
      if (names.some(name => name.startsWith('.emoon-pack.tmp-'))) {
        try {
          renameSync(join(d, 'zdir'), join(caseDir, 'zdir-original'))
          symlinkSync(outside, join(d, 'zdir'))
          swapped = true
        } catch { /* the packer may have finished before the swap */ }
      }
    }, 1)
    const safety = setTimeout(() => { killed = true; child.kill('SIGKILL') }, 60000)
    const code = await new Promise(resolveCode => child.on('close', resolveCode))
    clearInterval(watcher)
    clearTimeout(safety)
    assert.equal(killed, false, 'packing timed out in post-scan symlink swap test')
    assert.equal(code, 1, `expected packing failure, stdout=${stdout} stderr=${stderr}`)
    assert.ok(swapped, 'test did not swap the directory after the temporary sibling appeared')
    assert.match(stderr, /^emoon-pack: /)
    assert.match(stderr, /escapes|symbolic link|changed|dangling|missing/)
    assert.equal(readFileSync(out, 'utf8'), 'OLD OUTPUT BEFORE SWAP\n', 'old output must be preserved on swap failure')
    assert.deepEqual(readdirSync(outDir), ['out'], 'temporary sibling must be removed on swap failure')
    ok('post-scan directory swap to an outside symlink is rejected without publishing')
  }

  // -------------------------------------------------------------------------
  // 6. CLI usage, help, invalid levels/codecs, and zstd unavailable.
  // -------------------------------------------------------------------------
  for (const flag of ['--help', '-h']) {
    const help = runPacker([flag])
    assert.equal(help.status, 0, help.stderr)
    assert.match(help.stdout, /^usage: emoon-pack /)
    assert.equal(help.stderr, '')
  }
  ok('--help and -h print usage on stdout and exit 0')

  const missingOut = join(root, 'must-not-exist-usage')
  const usageCases = [
    [[], /missing required argument --runtime/],
    [['--runtime'], /missing value for --runtime/],
    [['--runtime', '/nonexistent/runtime', '--dir', '/nonexistent/dist'], /missing required argument --out/],
    [['--bogus'], /unknown argument/],
    [['--runtime', '/nonexistent/r', '--dir', '/nonexistent/d', '--out', missingOut, '--compression', 'bogus'], /invalid --compression/],
    [['--runtime', '/nonexistent/r', '--dir', '/nonexistent/d', '--out', missingOut, '--compression', 'deflate', '--level', '10'], /invalid --level 10 for deflate/],
    [['--runtime', '/nonexistent/r', '--dir', '/nonexistent/d', '--out', missingOut, '--level', '-1'], /invalid --level -1 for deflate/],
    [['--runtime', '/nonexistent/r', '--dir', '/nonexistent/d', '--out', missingOut, '--level', 'abc'], /invalid --level/],
    [['--runtime', '/nonexistent/r', '--dir', '/nonexistent/d', '--out', missingOut, '--level'], /missing value for --level/],
    [['--runtime', '/nonexistent/r', '--dir', '/nonexistent/d', '--out', missingOut, '--compression', 'zstd', '--level', '20'], /invalid --level 20 for zstd/],
    [['--runtime', '/nonexistent/r', '--dir', '/nonexistent/d', '--out', missingOut, '--compression', 'zstd', '--level', '0'], /invalid --level 0 for zstd/],
    [['--runtime', '/nonexistent/r', '--dir', '/nonexistent/d', '--out', missingOut, '--compression', 'zstd', '--level', 'abc'], /invalid --level/],
    [['--runtime', '/nonexistent/r', '--dir', '/nonexistent/d', '--out', missingOut, '--compression', 'store', '--level', 'abc'], /invalid --level/],
  ]
  for (const [args, pattern] of usageCases) {
    const result = runPacker(args)
    assert.equal(result.status, 2, `args=${JSON.stringify(args)} stdout=${result.stdout} stderr=${result.stderr}`)
    assert.match(result.stderr, /^emoon-pack: /)
    assert.match(result.stderr, pattern)
    assert.equal(result.stdout, '')
  }
  assert.ok(!existsSync(missingOut), 'usage errors must not create an output')
  ok('argument errors (missing/unknown flags, invalid codec/levels) exit 2 before scanning and create no output')

  for (const extra of [[], ['--level', '1'], ['--level', '19']]) {
    const zstdOut = join(root, `zstd-out-${extra.length ? extra[1] : 'default'}`)
    const result = runPacker(['--runtime', runtime, '--dir', dist, '--out', zstdOut, '--compression', 'zstd', ...extra])
    assert.equal(result.status, 1, `zstd ${extra.join(' ')}: stdout=${result.stdout} stderr=${result.stderr}`)
    assert.match(result.stderr, /^emoon-pack: /)
    assert.match(result.stderr, /zstd/i)
    assert.match(result.stderr, /unavailable/i)
    assert.ok(!existsSync(zstdOut), 'zstd unavailable must not create output')
  }
  // zstd backend check happens before scanning: nonexistent inputs still
  // report the unavailable backend (valid level) with exit 1.
  const zstdMissing = runPacker(['--runtime', '/nonexistent/r', '--dir', '/nonexistent/d', '--out', join(root, 'zstd-none'), '--compression', 'zstd'])
  assert.equal(zstdMissing.status, 1, zstdMissing.stderr)
  assert.match(zstdMissing.stderr, /zstd/i)
  assert.match(zstdMissing.stderr, /unavailable/i)
  assert.deepEqual(tempSiblings(root), [])
  ok('zstd with valid level (default, 1, 19) exits 1 with explicit backend-unavailable error, never falls back, and creates no output')

  console.log(`PASS emoon-pack v2 acceptance: ${passed} passed, 0 failed, ${skipped.length} skipped`)
  for (const line of skipped) console.log(`  skipped: ${line}`)
} finally {
  rmSync(root, { recursive: true, force: true, maxRetries: 5, retryDelay: 50 })
}

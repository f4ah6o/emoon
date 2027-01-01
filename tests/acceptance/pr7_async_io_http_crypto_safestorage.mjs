#!/usr/bin/env node
/**
 * PR 7 Acceptance Suite:
 * Verifies real non-blocking child_process.spawn, native HTTP/fetch,
 * OpenSSL/CommonCrypto crypto primitives, Readable.fromWeb, globalShortcut,
 * and fail-closed safeStorage (zero plaintext fallback) on standalone emoon.exe.
 */

import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import http from 'node:http'
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'

const args = process.argv.slice(2)
let binaryPath = null
for (let i = 0; i < args.length; i++) {
  if (args[i] === '--binary' && args[i + 1]) {
    binaryPath = resolve(args[++i])
  } else if (!args[i].startsWith('-') && !binaryPath) {
    binaryPath = resolve(args[i])
  }
}
assert.ok(binaryPath, 'Usage: node pr7_async_io_http_crypto_safestorage.mjs --binary <path-to-emoon.exe>')

// 1. Start a real loopback HTTP server for fetch / http.request tests.
const server = http.createServer((req, res) => {
  if (req.url === '/chunked') {
    res.writeHead(200, { 'Content-Type': 'text/plain', 'X-Emoon-Test': 'ok' })
    res.write('hello-')
    setTimeout(() => {
      res.end('world')
    }, 20)
    return
  }
  if (req.url === '/redirect') {
    res.writeHead(302, { Location: '/target' })
    res.end()
    return
  }
  if (req.url === '/target') {
    res.writeHead(200, { 'Content-Type': 'application/json' })
    res.end(JSON.stringify({ redirected: true, ok: 1 }))
    return
  }
  if (req.url === '/echo' && req.method === 'POST') {
    const chunks = []
    req.on('data', (c) => chunks.push(c))
    req.on('end', () => {
      const body = Buffer.concat(chunks).toString('utf8')
      res.writeHead(201, {
        'Content-Type': 'application/json',
        'X-Custom-Hdr': String(req.headers['x-custom-hdr'] || ''),
      })
      res.end(JSON.stringify({ method: req.method, body, hdr: req.headers['x-custom-hdr'] || '' }))
    })
    return
  }
  res.writeHead(404)
  res.end('not found')
})

await new Promise((res) => server.listen(0, '127.0.0.1', res))
const { port } = server.address()
const baseUrl = `http://127.0.0.1:${port}`

const tempDir = mkdtempSync(join(tmpdir(), 'emoon-pr7-accept-'))
try {
  // 2. Run crypto + async spawn + fetch + http.request + Readable.fromWeb inside standalone emoon.exe (ELECTRON_RUN_AS_NODE=1)
  const testScript = join(tempDir, 'pr7_node_cli_test.mjs')
  writeFileSync(
    testScript,
    `
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import http from 'node:http';
import { spawn } from 'node:child_process';
import { Readable } from 'node:stream';

const BASE = ${JSON.stringify(baseUrl)};

// --- Crypto ---
assert.equal(crypto.createHash('md5').update('abc').digest('hex'), '900150983cd24fb0d6963f7d28e17f72');
assert.equal(crypto.createHash('sha1').update('abc').digest('hex'), 'a9993e364706816aba3e25717850c26c9cd0d89d');
assert.equal(
  crypto.createHash('sha256').update('hello').digest('hex'),
  '2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824'
);
assert.equal(
  crypto.createHash('sha512').update('abc').digest('hex').slice(0, 16),
  'ddaf35a193617aba'
);
assert.equal(
  crypto.createHmac('sha256', 'key').update('The quick brown fox jumps over the lazy dog').digest('hex'),
  'f7bc83f430538424b13298e6aa6fb143ef4d59a14946175997479dbc2d1a3cd8'
);
assert.equal(
  crypto.pbkdf2Sync('password', 'salt', 1, 32, 'sha256').toString('hex'),
  '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b'
);

// AES-256-GCM roundtrip + tamper rejection
const key = Buffer.alloc(32, 0x42);
const iv = Buffer.alloc(12, 0x11);
const aad = Buffer.from('emoon-aad');
const cipher = crypto.createCipheriv('aes-256-gcm', key, iv);
cipher.setAAD(aad);
const enc = Buffer.concat([cipher.update('secret-payload', 'utf8'), cipher.final()]);
const tag = cipher.getAuthTag();
assert.equal(tag.length, 16);

const decipher = crypto.createDecipheriv('aes-256-gcm', key, iv);
decipher.setAAD(aad);
decipher.setAuthTag(tag);
const dec = Buffer.concat([decipher.update(enc), decipher.final()]).toString('utf8');
assert.equal(dec, 'secret-payload');

const badTag = Buffer.from(tag);
badTag[0] ^= 0xff;
const badDecipher = crypto.createDecipheriv('aes-256-gcm', key, iv);
badDecipher.setAAD(aad);
badDecipher.setAuthTag(badTag);
assert.throws(() => { badDecipher.update(enc); badDecipher.final(); });

// AES-256-CBC roundtrip
const cbcIv = Buffer.alloc(16, 0x22);
const cbcEnc = crypto.createCipheriv('aes-256-cbc', key, cbcIv);
const cbcCt = Buffer.concat([cbcEnc.update('cbc-hello'), cbcEnc.final()]);
const cbcDec = crypto.createDecipheriv('aes-256-cbc', key, cbcIv);
const cbcPt = Buffer.concat([cbcDec.update(cbcCt), cbcDec.final()]).toString('utf8');
assert.equal(cbcPt, 'cbc-hello');

assert.equal(crypto.timingSafeEqual(Buffer.from('abcd'), Buffer.from('abcd')), true);
assert.equal(crypto.timingSafeEqual(Buffer.from('abcd'), Buffer.from('abce')), false);

// --- Non-blocking child_process.spawn (stdin/stdout/stderr, kill, ENOENT) ---
async function testSpawnEcho() {
  return await new Promise((resolve, reject) => {
    const child = spawn('/bin/cat', []);
    assert.ok(typeof child.pid === 'number' && child.pid > 0, 'expected real pid');
    const chunks = [];
    child.stdout.on('data', (d) => chunks.push(d));
    child.on('error', reject);
    child.on('close', (code) => {
      assert.equal(code, 0);
      assert.equal(Buffer.concat(chunks).toString('utf8'), 'ping-from-stdin\\n');
      resolve();
    });
    child.stdin.write('ping-from-stdin\\n');
    child.stdin.end();
  });
}

async function testSpawnKill() {
  return await new Promise((resolve, reject) => {
    const child = spawn('/bin/sleep', ['30']);
    assert.ok(child.pid > 0);
    child.on('error', reject);
    child.on('close', (_code, signal) => {
      assert.equal(signal, 'SIGTERM');
      resolve();
    });
    setTimeout(() => child.kill('SIGTERM'), 40);
  });
}

async function testSpawnEnoent() {
  return await new Promise((resolve) => {
    const child = spawn('/nonexistent/emoon-no-such-binary', []);
    let sawErr = false;
    child.on('error', (e) => { sawErr = true; assert.equal(e.code, 'ENOENT'); });
    child.on('close', () => { assert.ok(sawErr); resolve(); });
  });
}

// --- Native fetch + http.request + Readable.fromWeb ---
async function testHttpAndFetch() {
  const r1 = await fetch(BASE + '/chunked');
  assert.equal(r1.status, 200);
  assert.equal(r1.headers.get('x-emoon-test'), 'ok');
  assert.equal(await r1.text(), 'hello-world');

  const r2 = await fetch(BASE + '/redirect');
  assert.equal(r2.status, 200);
  assert.equal(r2.redirected, true);
  assert.deepEqual(await r2.json(), { redirected: true, ok: 1 });

  const r3 = await fetch(BASE + '/echo', {
    method: 'POST',
    headers: { 'X-Custom-Hdr': 'pr7-val' },
    body: 'payload-123',
  });
  assert.equal(r3.status, 201);
  assert.deepEqual(await r3.json(), { method: 'POST', body: 'payload-123', hdr: 'pr7-val' });

  // Readable.fromWeb
  const r4 = await fetch(BASE + '/chunked');
  const nodeStream = Readable.fromWeb(r4.body);
  const streamed = await new Promise((resolve, reject) => {
    const bufs = [];
    nodeStream.on('data', (c) => bufs.push(c));
    nodeStream.on('end', () => resolve(Buffer.concat(bufs).toString('utf8')));
    nodeStream.on('error', reject);
  });
  assert.equal(streamed, 'hello-world');

  // http.get (does NOT auto-follow redirects, returns 302)
  const h1 = await new Promise((resolve, reject) => {
    http.get(BASE + '/redirect', (res) => {
      const bufs = [];
      res.on('data', (c) => bufs.push(c));
      res.on('end', () => resolve({ statusCode: res.statusCode, location: res.headers.location }));
    }).on('error', reject);
  });
  assert.equal(h1.statusCode, 302);
  assert.equal(h1.location, '/target');
}

await testSpawnEcho();
await testSpawnKill();
await testSpawnEnoent();
await testHttpAndFetch();
console.log('PR7_NODE_CLI_ALL_PASS');
`,
  )

  const runRes = await new Promise((resolveRun, rejectRun) => {
    const child = spawn(binaryPath, [testScript], {
      env: {
        ...process.env,
        ELECTRON_RUN_AS_NODE: '1',
      },
    })
    let stdout = ''
    let stderr = ''
    child.stdout.on('data', (d) => { stdout += d.toString('utf8') })
    child.stderr.on('data', (d) => { stderr += d.toString('utf8') })
    const timer = setTimeout(() => {
      child.kill('SIGKILL')
      resolveRun({ status: null, stdout, stderr: stderr + '\n[timed out after 20000ms]' })
    }, 20000)
    child.on('error', (err) => {
      clearTimeout(timer)
      rejectRun(err)
    })
    child.on('close', (code) => {
      clearTimeout(timer)
      resolveRun({ status: code, stdout, stderr })
    })
  })
  assert.equal(runRes.status, 0, `emoon CLI PR7 test failed:\nstdout:\n${runRes.stdout}\nstderr:\n${runRes.stderr}`)
  assert.match(runRes.stdout, /PR7_NODE_CLI_ALL_PASS/)

  // 3. Verify fail-closed safeStorage (zero plaintext fallback) and globalShortcut in virtual electron module.
  const mbtPath = resolve(import.meta.dirname, '../../electron_v2/electron_module_js.mbt')
  const mbtSrc = readFileSync(mbtPath, 'utf8')
  const factoryJs = mbtSrc
    .split('\n')
    .filter((line) => line.trimStart().startsWith('#|'))
    .map((line) => line.replace(/^\s*#\|/, ''))
    .join('\n')
  const factoryMod = await import(`data:text/javascript;base64,${Buffer.from(factoryJs).toString('base64')}`)
  const electronNoKeyring = factoryMod.createElectronModule({ appName: 'pr7-test' })
  assert.equal(electronNoKeyring.safeStorage.isEncryptionAvailable(), false)
  assert.equal(electronNoKeyring.safeStorage.getSelectedStorageBackend(), 'unknown')
  assert.throws(() => electronNoKeyring.safeStorage.encryptString('top-secret'), {
    code: 'EMOON_SAFE_STORAGE_UNAVAILABLE',
  })
  assert.throws(() => electronNoKeyring.safeStorage.decryptString(Buffer.from('abc')), {
    code: 'EMOON_SAFE_STORAGE_UNAVAILABLE',
  })

  assert.equal(electronNoKeyring.globalShortcut.register('CommandOrControl+Shift+X', () => {}), true)
  assert.equal(electronNoKeyring.globalShortcut.isRegistered('CommandOrControl+Shift+X'), true)
  electronNoKeyring.globalShortcut.unregister('CommandOrControl+Shift+X')
  assert.equal(electronNoKeyring.globalShortcut.isRegistered('CommandOrControl+Shift+X'), false)

  console.log('PR 7 acceptance suite PASS (crypto, async spawn, native HTTP/fetch, Readable.fromWeb, fail-closed safeStorage, globalShortcut)')
} finally {
  server.close()
  rmSync(tempDir, { recursive: true, force: true })
}

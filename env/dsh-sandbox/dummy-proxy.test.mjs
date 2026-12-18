import { test } from 'node:test'
import assert from 'node:assert/strict'
import { request as httpRequest } from 'node:http'
import { connect as netConnect } from 'node:net'
import { mkdtempSync, readFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { startDummyProxy } from './dummy-proxy.mjs'

function rawHttp({ port, method = 'GET', path = '/', headers = {}, body = null }) {
  return new Promise((resolve, reject) => {
    const req = httpRequest(
      { host: '127.0.0.1', port, method, path, headers, agent: false },
      (res) => {
        const chunks = []
        res.on('data', (c) => chunks.push(c))
        res.on('end', () => {
          resolve({
            status: res.statusCode,
            headers: res.headers,
            body: Buffer.concat(chunks).toString('utf8'),
          })
        })
      },
    )
    req.on('error', reject)
    if (body !== null) req.write(typeof body === 'string' ? body : JSON.stringify(body))
    req.end()
  })
}

test('emulates Anthropic /v1/messages SSE & JSON, OpenAI /v1/chat/completions, /v1/models, and OTLP sink', async () => {
  const tmp = mkdtempSync(join(tmpdir(), 'dsh-proxy-test-'))
  const traceFile = join(tmp, 'trace.ndjson')
  const readyFile = join(tmp, 'ready.json')
  const proxy = await startDummyProxy({
    port: 0,
    delayMs: 0,
    marker: 'test-marker',
    traceFile,
    readyFile,
  })
  try {
    const ready = JSON.parse(readFileSync(readyFile, 'utf8'))
    assert.equal(ready.port, proxy.port)
    assert.equal(ready.url, proxy.url)

    const health = await rawHttp({ port: proxy.port, path: '/healthz' })
    assert.equal(health.status, 200)
    assert.equal(JSON.parse(health.body).ok, true)

    const models = await rawHttp({ port: proxy.port, path: '/v1/models' })
    assert.equal(models.status, 200)
    assert.ok(JSON.parse(models.body).data.some((m) => m.id === 'deepseek-chat'))

    const sse = await rawHttp({
      port: proxy.port,
      method: 'POST',
      path: '/v1/messages',
      headers: { 'Content-Type': 'application/json', 'x-api-key': 'secret-dummy-key' },
      body: {
        model: 'deepseek-chat',
        stream: true,
        tools: [{ name: 'bash' }],
        messages: [{ role: 'user', content: 'ping from emoon' }],
      },
    })
    assert.equal(sse.status, 200)
    assert.match(sse.headers['content-type'], /text\/event-stream/)
    assert.ok(sse.body.includes('message_start'))
    assert.ok(sse.body.includes('test-marker'))
    assert.ok(sse.body.includes('ping from emoon'))
    assert.ok(sse.body.includes('message_stop'))

    const jsonMsg = await rawHttp({
      port: proxy.port,
      method: 'POST',
      path: '/messages',
      headers: { 'Content-Type': 'application/json' },
      body: {
        stream: false,
        messages: [{ role: 'user', content: [{ type: 'text', text: 'hello block' }] }],
      },
    })
    assert.equal(jsonMsg.status, 200)
    const parsedMsg = JSON.parse(jsonMsg.body)
    assert.equal(parsedMsg.role, 'assistant')
    assert.ok(parsedMsg.content[0].text.includes('hello block'))

    const openaiSse = await rawHttp({
      port: proxy.port,
      method: 'POST',
      path: '/v1/chat/completions',
      headers: { 'Content-Type': 'application/json', Authorization: 'Bearer sk-secret' },
      body: {
        model: 'deepseek-chat',
        stream: true,
        messages: [{ role: 'user', content: 'hello openai' }],
      },
    })
    assert.equal(openaiSse.status, 200)
    assert.ok(openaiSse.body.includes('chat.completion.chunk'))
    assert.ok(openaiSse.body.includes('hello openai'))
    assert.ok(openaiSse.body.includes('data: [DONE]'))

    const otlp = await rawHttp({
      port: proxy.port,
      method: 'POST',
      path: '/v1/logs',
      body: '{"resourceLogs":[]}',
    })
    assert.equal(otlp.status, 200)

    const logRes = await rawHttp({ port: proxy.port, path: '/_sandbox/requests' })
    const logData = JSON.parse(logRes.body)
    assert.ok(logData.total >= 5)
    assert.ok(!logRes.body.includes('secret-dummy-key'))
    assert.ok(!logRes.body.includes('sk-secret'))
    assert.ok(readFileSync(traceFile, 'utf8').trim().split('\n').length >= 5)
  } finally {
    await proxy.close()
    rmSync(tmp, { recursive: true, force: true })
  }
})

test('blocks external HTTP & CONNECT egress while rewriting configured API hostnames locally', async () => {
  const proxy = await startDummyProxy({ port: 0, delayMs: 0 })
  try {
    const blocked = await rawHttp({
      port: proxy.port,
      method: 'GET',
      path: 'http://example.com/leak',
    })
    assert.equal(blocked.status, 403)
    assert.equal(JSON.parse(blocked.body).error, 'blocked_by_dsh_sandbox')

    const rewritten = await rawHttp({
      port: proxy.port,
      method: 'POST',
      path: 'http://api.deepseek.com/v1/messages',
      headers: { 'Content-Type': 'application/json' },
      body: { stream: false, messages: [{ role: 'user', content: 'via proxy' }] },
    })
    assert.equal(rewritten.status, 200)
    assert.ok(JSON.parse(rewritten.body).content[0].text.includes('via proxy'))

    const connectResp = await new Promise((resolve, reject) => {
      const sock = netConnect(proxy.port, '127.0.0.1', () => {
        sock.write('CONNECT example.com:443 HTTP/1.1\r\nHost: example.com:443\r\n\r\n')
      })
      let data = ''
      sock.on('data', (c) => {
        data += c.toString('utf8')
      })
      sock.on('end', () => resolve(data))
      sock.on('error', reject)
    })
    assert.match(connectResp, /^HTTP\/1\.1 403 Forbidden/)

    const health = JSON.parse((await rawHttp({ port: proxy.port, path: '/healthz' })).body)
    assert.equal(health.blocked, 2)
  } finally {
    await proxy.close()
  }
})

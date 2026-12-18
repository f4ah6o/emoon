#!/usr/bin/env node
/**
 * Cross-platform sandbox smoke verifier for env/dsh-sandbox.
 * Confirms dummy-proxy API emulation, OTLP sink, external egress blocking,
 * optional read-only mount enforcement, and optional emoon --self-test.
 */

import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { existsSync, writeFileSync } from 'node:fs'
import { request as httpRequest } from 'node:http'
import { join } from 'node:path'

function httpCall(urlStr, { method = 'GET', headers = {}, body = null, proxyUrl = null } = {}) {
  return new Promise((resolve, reject) => {
    const target = new URL(urlStr)
    const conn = proxyUrl ? new URL(proxyUrl) : target
    const path = proxyUrl ? urlStr : `${target.pathname}${target.search}`
    const req = httpRequest(
      {
        host: conn.hostname,
        port: conn.port || 80,
        method,
        path,
        agent: false,
        headers: {
          Host: target.host,
          Connection: 'close',
          ...headers,
        },
      },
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

async function main() {
  const args = process.argv.slice(2)
  const roPaths = []
  for (let i = 0; i < args.length; i++) {
    if (args[i] === '--expect-ro-path' && args[i + 1]) roPaths.push(args[++i])
  }

  const baseUrl = process.env.DEEPSEEK_BASE_URL
  const proxyUrl = process.env.HTTP_PROXY || process.env.http_proxy || baseUrl
  const otlpUrl = process.env.DSH_PRODUCT_ANALYTICS_OTLP_URL || `${baseUrl}/v1/logs`
  assert.ok(baseUrl, 'DEEPSEEK_BASE_URL must be set')

  const health = await httpCall(`${baseUrl}/healthz`)
  assert.equal(health.status, 200, `healthz failed: ${health.status}`)
  assert.equal(JSON.parse(health.body).ok, true)
  console.log('[smoke] dummy-proxy /healthz OK')

  const msg = await httpCall(`${baseUrl}/v1/messages`, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      'x-api-key': process.env.DEEPSEEK_API_KEY || 'dsh-sandbox-dummy-key',
    },
    body: {
      model: 'deepseek-chat',
      stream: true,
      tools: [{ name: 'smoke_tool' }],
      messages: [{ role: 'user', content: 'dsh sandbox connectivity probe' }],
    },
  })
  assert.equal(msg.status, 200, `/v1/messages failed: ${msg.status}`)
  assert.ok(msg.body.includes('message_start') && msg.body.includes('message_stop'))
  assert.ok(msg.body.includes('dsh-sandbox-ok'))
  console.log('[smoke] dummy-proxy POST /v1/messages (SSE) OK')

  const chat = await httpCall(`${baseUrl}/v1/chat/completions`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: {
      model: 'deepseek-chat',
      stream: false,
      messages: [{ role: 'user', content: 'openai compat probe' }],
    },
  })
  assert.equal(chat.status, 200, `/v1/chat/completions failed: ${chat.status}`)
  assert.ok(JSON.parse(chat.body).choices[0].message.content.includes('dsh-sandbox-ok'))
  console.log('[smoke] dummy-proxy POST /v1/chat/completions OK')

  const otlp = await httpCall(otlpUrl, { method: 'POST', body: '{}' })
  assert.equal(otlp.status, 200, `OTLP sink failed: ${otlp.status}`)
  console.log('[smoke] dummy-proxy OTLP sink OK')

  const blocked = await httpCall('http://example.com/egress-check', { proxyUrl })
  assert.equal(blocked.status, 403, `expected external egress 403, got ${blocked.status}`)
  assert.equal(JSON.parse(blocked.body).error, 'blocked_by_dsh_sandbox')
  console.log('[smoke] external egress blocked (403) OK')

  for (const roPath of roPaths) {
    const probeFile = join(roPath, `.dsh-sandbox-ro-probe-${process.pid}`)
    let blockedWrite = false
    try {
      writeFileSync(probeFile, 'should-fail')
    } catch (err) {
      if (['EROFS', 'EACCES', 'EPERM'].includes(err?.code)) {
        blockedWrite = true
      } else {
        throw err
      }
    }
    assert.ok(blockedWrite, `Expected write denial in read-only path: ${roPath}`)
    console.log(`[smoke] read-only isolation verified for ${roPath}`)
  }

  const emoonBin = process.env.EMOON_BIN
  if (emoonBin && existsSync(emoonBin)) {
    execFileSync(emoonBin, ['--self-test'], { stdio: 'inherit', timeout: 30000 })
    console.log(`[smoke] emoon --self-test OK (${emoonBin})`)
  } else {
    console.log('[smoke] EMOON_BIN not provided; skipped binary self-test')
  }

  console.log('[smoke] ALL SANDBOX CHECKS PASSED')
}

main().catch((err) => {
  console.error('[smoke] FAILED:', err?.stack || err)
  process.exit(1)
})

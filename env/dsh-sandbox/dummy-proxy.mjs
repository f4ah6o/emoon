#!/usr/bin/env node
/**
 * Zero-dependency cross-platform Dummy API & Egress-Blocking Proxy for
 * isolated DeepSeek Harness Desktop (dsh) verification on emoon.
 *
 * Works identically on Intel Linux, arm64 macOS, and Intel Windows (Node 18+).
 *
 * Capabilities:
 * - Emulates Anthropic/DeepSeek Messages API (`POST /v1/messages`, `/messages`)
 *   with SSE streaming and non-streaming JSON responses.
 * - Emulates OpenAI-compatible Chat Completions (`POST /v1/chat/completions`,
 *   `/chat/completions`) and Models (`GET /v1/models`).
 * - Absorbs OTLP telemetry (`POST /v1/logs`, `/v1/traces`, `/v1/metrics`).
 * - Acts as a strict HTTP/CONNECT egress-blocking proxy: blocks all external
 *   hosts with 403 Forbidden (optionally rewriting configured API hostnames
 *   over HTTP to the local dummy handler).
 * - Exposes `/healthz`, `/_sandbox/requests`, and `/_sandbox/reset` for
 *   automated smoke tests and trace inspection (with auth headers redacted).
 */

import { createServer } from 'node:http'
import { appendFileSync, mkdirSync, writeFileSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const SENSITIVE_HEADERS = new Set([
  'authorization',
  'x-api-key',
  'proxy-authorization',
  'cookie',
  'set-cookie',
])

const LOOPBACK_HOSTS = new Set(['127.0.0.1', 'localhost', '::1', '[::1]'])

function redactHeaders(headers) {
  const out = {}
  for (const [k, v] of Object.entries(headers || {})) {
    out[k] = SENSITIVE_HEADERS.has(k.toLowerCase()) ? '***' : v
  }
  return out
}

function extractLastUserText(messages) {
  if (!Array.isArray(messages)) return ''
  for (let i = messages.length - 1; i >= 0; i--) {
    const msg = messages[i]
    if (!msg || msg.role !== 'user') continue
    if (typeof msg.content === 'string') return msg.content.trim()
    if (Array.isArray(msg.content)) {
      const parts = []
      for (const block of msg.content) {
        if (typeof block === 'string') parts.push(block)
        else if (block && typeof block.text === 'string') parts.push(block.text)
      }
      const joined = parts.join(' ').trim()
      if (joined) return joined
    }
  }
  return ''
}

function readJsonBody(req, maxBytes) {
  return new Promise((resolveBody, rejectBody) => {
    let size = 0
    const chunks = []
    req.on('data', (chunk) => {
      size += chunk.length
      if (size > maxBytes) {
        rejectBody(Object.assign(new Error('request body too large'), { statusCode: 413 }))
        req.destroy()
        return
      }
      chunks.push(chunk)
    })
    req.on('end', () => {
      const raw = Buffer.concat(chunks).toString('utf8')
      if (!raw.trim()) {
        resolveBody({})
        return
      }
      try {
        resolveBody(JSON.parse(raw))
      } catch {
        rejectBody(Object.assign(new Error('invalid JSON body'), { statusCode: 400 }))
      }
    })
    req.on('error', rejectBody)
  })
}

function sseFrame(data) {
  return `data: ${typeof data === 'string' ? data : JSON.stringify(data)}\n\n`
}

function sleep(ms) {
  return new Promise((r) => setTimeout(r, ms))
}

export function createDummyProxyServer(options = {}) {
  const marker = options.marker ?? 'dsh-sandbox-ok'
  const delayMs = Number.isFinite(options.delayMs) ? Math.max(0, options.delayMs) : 15
  const maxBodyBytes = Number.isFinite(options.maxBodyBytes) ? options.maxBodyBytes : 8 << 20
  const traceFile = options.traceFile ? resolve(options.traceFile) : null
  const rewriteHosts = new Set(
    (options.rewriteHosts ?? ['api.deepseek.com', 'deepseek.com'])
      .map((h) => String(h).trim().toLowerCase())
      .filter(Boolean),
  )

  if (traceFile) {
    mkdirSync(dirname(traceFile), { recursive: true })
  }

  const records = []
  let seq = 0
  let blockedCount = 0

  function recordEvent(entry) {
    const item = {
      seq: ++seq,
      ts: new Date().toISOString(),
      ...entry,
    }
    records.push(item)
    if (records.length > 500) records.shift()
    if (traceFile) {
      try {
        appendFileSync(traceFile, JSON.stringify(item) + '\n')
      } catch {
        // Ignore trace write failures on read-only paths
      }
    }
    return item
  }

  function sendJson(res, status, payload) {
    const body = JSON.stringify(payload)
    res.writeHead(status, {
      'Content-Type': 'application/json; charset=utf-8',
      'Cache-Control': 'no-store',
      'Content-Length': Buffer.byteLength(body),
    })
    res.end(body)
  }

  async function handleAnthropicMessages(req, res, pathname) {
    const body = await readJsonBody(req, maxBodyBytes)
    const model = typeof body.model === 'string' && body.model ? body.model : 'dsh-sandbox-mock'
    const userText = extractLastUserText(body.messages)
    const snippet = userText.slice(0, 80)
    const isTitleTurn = !Array.isArray(body.tools) || body.tools.length === 0
    const replyText = isTitleTurn
      ? `[${marker}] ${snippet || 'Sandbox session'}`
      : `[${marker}] Echo from dsh-sandbox dummy proxy: ${snippet || '(empty prompt)'}`

    recordEvent({
      kind: 'api_messages',
      method: req.method,
      path: pathname,
      model,
      stream: body.stream !== false,
      hasTools: !isTitleTurn,
      promptPreview: snippet,
      headers: redactHeaders(req.headers),
    })

    const msgId = `msg_sandbox_${seq}`
    if (body.stream === false) {
      sendJson(res, 200, {
        id: msgId,
        type: 'message',
        role: 'assistant',
        model,
        content: [{ type: 'text', text: replyText }],
        stop_reason: 'end_turn',
        stop_sequence: null,
        usage: { input_tokens: Math.max(1, snippet.length), output_tokens: replyText.length },
      })
      return
    }

    let closed = false
    res.once('close', () => {
      closed = true
    })

    res.writeHead(200, {
      'Content-Type': 'text/event-stream; charset=utf-8',
      'Cache-Control': 'no-store',
      Connection: 'keep-alive',
    })
    res.write(
      sseFrame({
        type: 'message_start',
        message: {
          id: msgId,
          type: 'message',
          role: 'assistant',
          model,
          content: [],
          usage: { input_tokens: Math.max(1, snippet.length), output_tokens: 0 },
        },
      }),
    )

    const splitAt = Math.max(1, Math.floor(replyText.length / 2))
    const firstPart = replyText.slice(0, splitAt)
    const secondPart = replyText.slice(splitAt)

    res.write(
      sseFrame({
        type: 'content_block_start',
        index: 0,
        content_block: { type: 'text', text: firstPart },
      }),
    )

    if (delayMs > 0) await sleep(delayMs)
    if (closed || res.writableEnded) return

    if (secondPart) {
      res.write(
        sseFrame({
          type: 'content_block_delta',
          index: 0,
          delta: { type: 'text_delta', text: secondPart },
        }),
      )
    }
    res.write(sseFrame({ type: 'content_block_stop', index: 0 }))
    res.write(
      sseFrame({
        type: 'message_delta',
        delta: { stop_reason: 'end_turn', stop_sequence: null },
        usage: { output_tokens: replyText.length },
      }),
    )
    res.end(sseFrame({ type: 'message_stop' }))
  }

  async function handleOpenAIChatCompletions(req, res, pathname) {
    const body = await readJsonBody(req, maxBodyBytes)
    const model = typeof body.model === 'string' && body.model ? body.model : 'deepseek-chat'
    const userText = extractLastUserText(body.messages)
    const snippet = userText.slice(0, 80)
    const replyText = `[${marker}] Echo from dsh-sandbox dummy proxy: ${snippet || '(empty prompt)'}`
    const created = Math.floor(Date.now() / 1000)
    const chatId = `chatcmpl_sandbox_${seq}`

    recordEvent({
      kind: 'api_chat_completions',
      method: req.method,
      path: pathname,
      model,
      stream: Boolean(body.stream),
      promptPreview: snippet,
      headers: redactHeaders(req.headers),
    })

    if (!body.stream) {
      sendJson(res, 200, {
        id: chatId,
        object: 'chat.completion',
        created,
        model,
        choices: [
          {
            index: 0,
            message: { role: 'assistant', content: replyText },
            finish_reason: 'stop',
          },
        ],
        usage: {
          prompt_tokens: Math.max(1, snippet.length),
          completion_tokens: replyText.length,
          total_tokens: Math.max(1, snippet.length) + replyText.length,
        },
      })
      return
    }

    let closed = false
    res.once('close', () => {
      closed = true
    })

    res.writeHead(200, {
      'Content-Type': 'text/event-stream; charset=utf-8',
      'Cache-Control': 'no-store',
      Connection: 'keep-alive',
    })
    const splitAt = Math.max(1, Math.floor(replyText.length / 2))
    res.write(
      sseFrame({
        id: chatId,
        object: 'chat.completion.chunk',
        created,
        model,
        choices: [
          {
            index: 0,
            delta: { role: 'assistant', content: replyText.slice(0, splitAt) },
            finish_reason: null,
          },
        ],
      }),
    )
    if (delayMs > 0) await sleep(delayMs)
    if (closed || res.writableEnded) return

    res.write(
      sseFrame({
        id: chatId,
        object: 'chat.completion.chunk',
        created,
        model,
        choices: [{ index: 0, delta: { content: replyText.slice(splitAt) }, finish_reason: null }],
      }),
    )
    res.write(
      sseFrame({
        id: chatId,
        object: 'chat.completion.chunk',
        created,
        model,
        choices: [{ index: 0, delta: {}, finish_reason: 'stop' }],
      }),
    )
    res.end(sseFrame('[DONE]'))
  }

  const server = createServer(async (req, res) => {
    try {
      const rawUrl = req.url || '/'
      let pathname = rawUrl.split('?')[0]

      // Forward-proxy absolute URI handling (e.g. HTTP_PROXY=http://127.0.0.1:<port>)
      if (/^https?:\/\//i.test(rawUrl)) {
        const parsed = new URL(rawUrl)
        const host = parsed.hostname.toLowerCase()
        if (!LOOPBACK_HOSTS.has(host) && !rewriteHosts.has(host)) {
          blockedCount++
          recordEvent({
            kind: 'egress_blocked',
            method: req.method,
            target: rawUrl,
            host,
            headers: redactHeaders(req.headers),
          })
          sendJson(res, 403, {
            error: 'blocked_by_dsh_sandbox',
            message: `External egress to ${host} is blocked by dsh-sandbox dummy proxy`,
          })
          return
        }
        pathname = parsed.pathname
      }

      if (req.method === 'GET' && pathname === '/healthz') {
        sendJson(res, 200, {
          ok: true,
          service: 'dsh-sandbox-dummy-proxy',
          marker,
          requests: seq,
          blocked: blockedCount,
        })
        return
      }

      if (req.method === 'GET' && pathname === '/_sandbox/requests') {
        sendJson(res, 200, { requests: records, total: seq, blocked: blockedCount })
        return
      }

      if (req.method === 'POST' && pathname === '/_sandbox/reset') {
        records.length = 0
        seq = 0
        blockedCount = 0
        sendJson(res, 200, { ok: true })
        return
      }

      if (req.method === 'GET' && (pathname === '/v1/models' || pathname === '/models')) {
        recordEvent({ kind: 'api_models', method: req.method, path: pathname })
        sendJson(res, 200, {
          object: 'list',
          data: [
            { id: 'deepseek-chat', object: 'model', owned_by: 'dsh-sandbox' },
            { id: 'deepseek-reasoner', object: 'model', owned_by: 'dsh-sandbox' },
            { id: 'dsh-sandbox-mock', object: 'model', owned_by: 'dsh-sandbox' },
          ],
        })
        return
      }

      if (req.method === 'POST' && (pathname === '/v1/messages' || pathname === '/messages')) {
        await handleAnthropicMessages(req, res, pathname)
        return
      }

      if (req.method === 'POST' && (pathname === '/v1/chat/completions' || pathname === '/chat/completions')) {
        await handleOpenAIChatCompletions(req, res, pathname)
        return
      }

      if (
        req.method === 'POST' &&
        (pathname === '/v1/logs' || pathname === '/v1/traces' || pathname === '/v1/metrics')
      ) {
        req.resume()
        recordEvent({ kind: 'otlp_sink', method: req.method, path: pathname })
        sendJson(res, 200, {})
        return
      }

      recordEvent({
        kind: 'unhandled',
        method: req.method,
        path: pathname,
        headers: redactHeaders(req.headers),
      })
      sendJson(res, 404, {
        error: 'not_found',
        path: pathname,
        hint: 'Supported endpoints: /healthz, /v1/models, /v1/messages, /v1/chat/completions, /v1/logs, /_sandbox/requests',
      })
    } catch (err) {
      const status = err?.statusCode || 500
      if (!res.headersSent) {
        sendJson(res, status, { error: err?.message || 'internal error' })
      } else if (!res.writableEnded) {
        res.end()
      }
    }
  })

  // Block HTTPS CONNECT tunneling to prevent any external egress via HTTPS_PROXY
  server.on('connect', (req, clientSocket) => {
    blockedCount++
    recordEvent({
      kind: 'connect_blocked',
      method: 'CONNECT',
      target: req.url || '',
    })
    clientSocket.write(
      'HTTP/1.1 403 Forbidden\r\n' +
        'Content-Type: text/plain; charset=utf-8\r\n' +
        'Connection: close\r\n\r\n' +
        'CONNECT tunnel blocked by dsh-sandbox dummy proxy\n',
    )
    clientSocket.destroy()
  })

  return {
    server,
    getRecords: () => records.slice(),
    getStats: () => ({ total: seq, blocked: blockedCount }),
  }
}

export async function startDummyProxy(options = {}) {
  const host = options.host ?? '127.0.0.1'
  const port = Number.isFinite(options.port) ? options.port : 18765
  const instance = createDummyProxyServer(options)
  await new Promise((resolveListen, rejectListen) => {
    instance.server.once('error', rejectListen)
    instance.server.listen(port, host, resolveListen)
  })
  const addr = instance.server.address()
  const actualPort = typeof addr === 'object' && addr ? addr.port : port
  const url = `http://${host}:${actualPort}`

  if (options.readyFile) {
    const readyPath = resolve(options.readyFile)
    mkdirSync(dirname(readyPath), { recursive: true })
    writeFileSync(
      readyPath,
      JSON.stringify({ host, port: actualPort, url, pid: process.pid }, null, 2) + '\n',
    )
  }

  return {
    ...instance,
    host,
    port: actualPort,
    url,
    close() {
      return new Promise((resolveClose) => {
        if (typeof instance.server.closeAllConnections === 'function') {
          instance.server.closeAllConnections()
        }
        instance.server.close(() => resolveClose())
      })
    },
  }
}

function parseCliArgs(argv) {
  const opts = {
    host: '127.0.0.1',
    port: 18765,
    traceFile: null,
    readyFile: null,
    marker: 'dsh-sandbox-ok',
    delayMs: 15,
    rewriteHosts: ['api.deepseek.com', 'deepseek.com'],
  }
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i]
    if (a === '--host' && argv[i + 1]) opts.host = argv[++i]
    else if (a === '--port' && argv[i + 1]) opts.port = Number(argv[++i])
    else if (a === '--trace' && argv[i + 1]) opts.traceFile = argv[++i]
    else if (a === '--ready-file' && argv[i + 1]) opts.readyFile = argv[++i]
    else if (a === '--marker' && argv[i + 1]) opts.marker = argv[++i]
    else if (a === '--delay-ms' && argv[i + 1]) opts.delayMs = Number(argv[++i])
    else if (a === '--rewrite-hosts' && argv[i + 1]) {
      opts.rewriteHosts = argv[++i].split(',').map((s) => s.trim()).filter(Boolean)
    } else if (a === '--help' || a === '-h') {
      console.log(
        [
          'Usage: node dummy-proxy.mjs [options]',
          '  --host <addr>           Bind address (default: 127.0.0.1)',
          '  --port <num>            Bind port, 0 for ephemeral (default: 18765)',
          '  --ready-file <path>     Write JSON {host, port, url, pid} once ready',
          '  --trace <path>          Append NDJSON request/block trace to file',
          '  --marker <str>          Marker token in mock replies (default: dsh-sandbox-ok)',
          '  --delay-ms <num>        Delay between SSE chunks in ms (default: 15)',
          '  --rewrite-hosts <csv>   HTTP proxy hosts rewritten locally (default: api.deepseek.com,deepseek.com)',
        ].join('\n'),
      )
      process.exit(0)
    }
  }
  return opts
}

const isMain = process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)
if (isMain) {
  const opts = parseCliArgs(process.argv.slice(2))
  const proxy = await startDummyProxy(opts)
  console.log(`dsh-sandbox dummy-proxy listening on ${proxy.url}`)
  const shutdown = async () => {
    setTimeout(() => process.exit(0), 250).unref()
    await proxy.close()
    process.exit(0)
  }
  process.on('SIGINT', shutdown)
  process.on('SIGTERM', shutdown)
}

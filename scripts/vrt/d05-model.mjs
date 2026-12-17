import { createServer } from 'node:http'

const event = data => `data: ${JSON.stringify(data)}\n\n`
function begin(res, text) {
  res.writeHead(200, { 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-store' })
  res.write(event({ type: 'message_start', message: { id: 'd05', model: 'mock-model', usage: { input_tokens: 3, output_tokens: 0 } } }))
  res.write(event({ type: 'content_block_start', index: 0, content_block: { type: 'text', text } }))
}
function finish(res) {
  res.write(event({ type: 'content_block_stop', index: 0 }))
  res.write(event({ type: 'message_delta', delta: { stop_reason: 'end_turn' }, usage: { output_tokens: 2 } }))
  res.end(event({ type: 'message_stop' }))
}

// Only tool-bearing turns count. Title generation also uses the provider.
export function fixture(id) {
  const state = { first: `hello${id}`, second: `pause${id}`, folder: `folder${id}`,
    partial: `partial${id}`, final: `finished${id}`, held: `holding${id}`,
    turns: 0, requests: 0, disconnected: false, stopping: false, failed: false }
  state.respond = (body, res) => {
    state.requests++
    if (!body.tools?.length) { begin(res, `title${id}`); finish(res); return }
    const users = JSON.stringify(body.messages.filter(m => m.role === 'user'))
    const n = ++state.turns
    if (n > 2 || !users.includes(n === 1 ? state.first : state.second) ||
        (n === 2 && !body.messages.some(m => m.role === 'assistant' && JSON.stringify(m.content).includes(state.final))) ||
        (n === 1 && (!users.includes(state.folder) || users.includes(state.second)))) {
      state.failed = true; res.writeHead(400); res.end(); return
    }
    if (n === 1) {
      begin(res, state.partial)
      res.once('close', () => { if (!res.writableEnded) state.failed = true })
      // No final delta until the GUI has actually shown the prefix.
      state.release = () => {
        res.write(event({ type: 'content_block_delta', index: 0, delta: { type: 'text_delta', text: ' ' + state.final } }))
        finish(res)
      }
    } else {
      begin(res, state.held)
      res.once('close', () => {
        state.disconnected = state.stopping && !res.writableEnded
        if (!state.disconnected) state.failed = true
      })
    }
  }
  return state
}

export async function listen(state) {
  const server = createServer(async (req, res) => {
    try {
      if (req.method !== 'POST' || !req.url.split('?')[0].endsWith('/messages')) throw Error()
      let body = ''
      req.setEncoding('utf8')
      for await (const chunk of req) {
        body += chunk
        if (body.length > 8 << 20) throw Error()
      }
      state.respond(JSON.parse(body), res)
    } catch { state.failed = true; res.destroy() }
  })
  await new Promise((resolve, reject) => {
    server.once('error', reject).listen(0, '127.0.0.1', resolve)
  })
  return { url: `http://127.0.0.1:${server.address().port}`,
    close() { server.close(); server.closeAllConnections() } }
}

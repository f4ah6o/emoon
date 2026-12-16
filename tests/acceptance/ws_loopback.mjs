import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import { createHash } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { once } from 'node:events'
const src = readFileSync(new URL('../../electron_v2/ws_wire.mbt', import.meta.url), 'utf8')
  .split('\n').filter(l => l.startsWith('    #|')).map(l => l.slice(6)).join('\n')
const code = src + '\nexport { emoonOpenSocket }'
const { emoonOpenSocket } = await import('data:text/javascript;base64,' + Buffer.from(code).toString('base64'))
const server = createServer()
let peer, client
server.on('upgrade', (req, socket) => {
  peer = socket
  assert.equal(req.headers.cookie, 'synthetic-only')
  const accept = createHash('sha1').update(req.headers['sec-websocket-key'] + '258EAFA5-E914-47DA-95CA-C5AB0DC85B11').digest('base64')
  socket.write(`HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\nUpgrade: websocket\r\nSec-WebSocket-Accept: ${accept}\r\n\r\n`)
  let buf = Buffer.alloc(0)
  socket.on('data', chunk => {
    buf = Buffer.concat([buf, chunk])
    while (buf.length >= 6) {
      const n = buf[1] & 127
      assert.ok(n < 126 && (buf[1] & 128))
      if (buf.length < n + 6) return
      const frame = Buffer.from(buf.subarray(6, n + 6))
      for (let i = 0; i < n; i++) frame[i] ^= buf[2 + i % 4]
      const reply = Buffer.concat([Buffer.from([buf[0], n]), frame])
      if (buf[0] === 0x88) return socket.end(reply)
      assert.equal(buf[0], 0x81)
      socket.write(reply)
      buf = buf.subarray(n + 6)
    }
  })
})
server.listen(0, '127.0.0.1')
await once(server, 'listening')
const timeout = setTimeout(() => assert.fail('loopback timeout'), 5000)
try {
  const events = []
  await new Promise(resolve => {
    client = emoonOpenSocket(`ws://127.0.0.1:${server.address().port}/echo`, [], {cookie:'synthetic-only'}, event => {
      events.push(event.type)
      assert.ok(!JSON.stringify(event).includes('synthetic-only'))
      if (event.type === 'open') client.send('実測')
      if (event.type === 'message') {
        assert.equal(event.data, '実測')
        client.close(1000, 'done')
      }
      if (event.type === 'close') {
        assert.equal(event.code, 1000)
        assert.equal(event.wasClean, true)
        resolve()
      }
    })
  })
  assert.deepEqual(events, ['open','message','close'])
  console.log('WebSocket loopback PASS')
} finally {
  clearTimeout(timeout)
  client?.destroy()
  peer?.destroy()
  server.close()
}

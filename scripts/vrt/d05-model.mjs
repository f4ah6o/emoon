import { createServer } from 'node:http'
import { performance } from 'node:perf_hooks'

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
export function fixture(id, opts = {}) {
  const maxAbortAttempts = opts.maxAbortAttempts ?? 2
  const t0 = performance.now()
  const mark = (name, extra = {}) => {
    const tMs = Number((performance.now() - t0).toFixed(1))
    state.trace.push({ tMs, event: name, ...extra })
    return tMs
  }
  const state = {
    first: `hello${id}`,
    second: `pause${id}`,
    third: `resume${id}`,
    folder: `folder${id}`,
    partial: `partial${id}`,
    final: `finished${id}`,
    held: `holding${id}`,
    resumed: `resumed${id}`,
    turns: 0,
    requests: 0,
    turnReceivedAtMs: {},
    turn3Finished: false,
    heldWritten: false,
    turn2Closed: false,
    turn2ClosedDuringEsc2Send: false,
    turn2WritableEnded: false,
    disconnected: false,
    stopping: false,
    failed: false,
    abortKeys: [],
    abortDeliveredKeys: [],
    abortAttempt: null,
    abortPendingSeq: null,
    abortDeliveredSeq: 0,
    abortSequenceInvalid: false,
    abortStartAt: null,
    abortRequestedAt: null,
    trace: [],
    mark,
  }

  function rejectEscape(seq, attempt, reason) {
    const tMs = mark('abort_key_rejected', { seq, attempt, reason })
    state.abortSequenceInvalid = true
    return tMs
  }

  state.recordEscapeStart = (seq, opts = {}) => {
    const attempt = opts.attempt ?? 1
    if (!state.heldWritten) {
      return rejectEscape(seq, attempt, 'before_held_response')
    }
    if (state.turn2Closed) {
      return rejectEscape(seq, attempt, 'after_turn2_close')
    }
    if (state.abortSequenceInvalid) {
      return rejectEscape(seq, attempt, 'sequence_already_invalid')
    }
    if (!Number.isInteger(attempt) || attempt < 1 || attempt > maxAbortAttempts) {
      return rejectEscape(seq, attempt, 'attempt_limit_exceeded')
    }
    if (seq !== 1 && seq !== 2) {
      return rejectEscape(seq, attempt, 'invalid_seq')
    }
    if (state.abortPendingSeq !== null) {
      return rejectEscape(seq, attempt, 'overlapping_send')
    }
    if (seq === 1) {
      if (attempt === 1) {
        if (state.abortAttempt !== null || state.abortDeliveredSeq !== 0) {
          return rejectEscape(seq, attempt, 'duplicate_seq_1')
        }
      } else {
        if (state.abortAttempt !== attempt - 1 || state.abortDeliveredSeq !== 2 || state.abortRequestedAt === null) {
          return rejectEscape(seq, attempt, state.abortAttempt === null ? 'skipped_prior_attempt' : 'mixed_attempt')
        }
        // Reset active-attempt state so a bounded retry must deliver both Esc 1 and Esc 2 in order.
        state.abortDeliveredSeq = 0
        state.stopping = false
        state.abortRequestedAt = null
      }
      state.abortAttempt = attempt
      state.abortPendingSeq = 1
      const tMs = mark('abort_key_1', { seq: 1, attempt, phase: 'start' })
      state.abortStartAt = tMs
      state.abortKeys.push({ seq: 1, attempt, startMs: tMs, deliveredMs: null })
      return tMs
    }
    // seq === 2
    if (state.abortDeliveredSeq !== 1 || state.abortAttempt !== attempt) {
      return rejectEscape(seq, attempt, 'out_of_order_seq_2')
    }
    state.abortPendingSeq = 2
    const tMs = mark('abort_key_2', { seq: 2, attempt, phase: 'start' })
    state.abortKeys.push({ seq: 2, attempt, startMs: tMs, deliveredMs: null })
    return tMs
  }

  state.recordEscapeDelivered = (seq, opts = {}) => {
    const attempt = opts.attempt ?? 1
    const ok = opts.ok ?? true
    if (!ok) {
      state.abortPendingSeq = null
      return rejectEscape(seq, attempt, 'delivery_failed')
    }
    if (state.abortSequenceInvalid || state.abortAttempt !== attempt || state.abortPendingSeq !== seq) {
      return rejectEscape(seq, attempt, 'unexpected_delivery')
    }
    const tMs = mark(`abort_key_${seq}_delivered`, { seq, attempt, phase: 'delivered' })
    state.abortPendingSeq = null
    state.abortDeliveredSeq = seq
    const entry = state.abortKeys.at(-1)
    if (entry && entry.seq === seq && entry.deliveredMs === null) {
      entry.deliveredMs = tMs
    }
    state.abortDeliveredKeys.push({ seq, attempt, tMs })
    if (seq === 2) {
      state.stopping = true
      if (state.abortRequestedAt === null) {
        state.abortRequestedAt = mark('abort_requested', {
          attempt,
          abortKeyCount: state.abortDeliveredKeys.length,
        })
      }
      // If the unfinished turn-2 SSE closed while Esc 2 was actively in flight,
      // confirm disconnect only now that Esc 2 delivery itself succeeded.
      if (state.turn2ClosedDuringEsc2Send && !state.turn2WritableEnded && !state.abortSequenceInvalid) {
        state.disconnected = true
        state.failed = false
        mark('sse_turn2_disconnect_confirmed_after_send', {
          turn: 2,
          abortRequestedAt: state.abortRequestedAt,
        })
      }
    }
    return tMs
  }

  // Convenience helper for single-step recording (equivalent to start + delivered).
  state.recordEscape = (seq, opts = {}) => {
    state.recordEscapeStart(seq, opts)
    return state.recordEscapeDelivered(seq, opts)
  }

  state.respond = (body, res) => {
    state.requests++
    if (!body.tools?.length) {
      mark('sse_title_write', { request: state.requests })
      begin(res, `title${id}`); finish(res); return
    }
    const users = JSON.stringify(body.messages.filter(m => m.role === 'user'))
    const n = ++state.turns
    state.turnReceivedAtMs[n] = mark('sse_turn_received', { turn: n, request: state.requests })
    const expectedPrompt = n === 1 ? state.first : (n === 2 ? state.second : state.third)
    const hasFinalAssistant = body.messages.some(m => m.role === 'assistant' && JSON.stringify(m.content).includes(state.final))
    const badTurn3 = n === 3 && (!state.disconnected || !hasFinalAssistant)
    if (n > 3 || !users.includes(expectedPrompt) ||
        (n === 2 && !hasFinalAssistant) ||
        badTurn3 ||
        (n === 1 && (!users.includes(state.folder) || users.includes(state.second)))) {
      state.failed = true
      mark('sse_rejected', { turn: n, request: state.requests })
      res.writeHead(400); res.end(); return
    }
    if (n === 1) {
      begin(res, state.partial)
      mark('sse_turn1_partial_written', { turn: 1 })
      res.once('finish', () => mark('sse_turn1_finish', { turn: 1, writableEnded: Boolean(res.writableEnded) }))
      res.once('close', () => {
        mark('sse_turn1_close', { turn: 1, writableEnded: Boolean(res.writableEnded) })
        if (!res.writableEnded) state.failed = true
      })
      // No final delta until the GUI has actually shown the prefix.
      state.release = () => {
        mark('sse_turn1_release_called', { turn: 1 })
        res.write(event({ type: 'content_block_delta', index: 0, delta: { type: 'text_delta', text: ' ' + state.final } }))
        finish(res)
        mark('sse_turn1_final_written', { turn: 1, writableEnded: Boolean(res.writableEnded) })
      }
    } else if (n === 2) {
      begin(res, state.held)
      state.heldWritten = true
      mark('sse_turn2_held_written', { turn: 2 })
      res.once('close', () => {
        state.turn2Closed = true
        state.turn2WritableEnded = Boolean(res.writableEnded)
        const deliveredOrdered =
          state.heldWritten &&
          state.stopping &&
          !state.abortSequenceInvalid &&
          state.abortDeliveredSeq === 2 &&
          state.abortAttempt !== null &&
          state.abortAttempt >= 1 &&
          state.abortAttempt <= maxAbortAttempts &&
          state.abortRequestedAt !== null
        const inFlightEsc2 =
          state.heldWritten &&
          !state.abortSequenceInvalid &&
          state.abortAttempt !== null &&
          state.abortAttempt >= 1 &&
          state.abortAttempt <= maxAbortAttempts &&
          state.abortDeliveredSeq === 1 &&
          state.abortPendingSeq === 2
        if (inFlightEsc2 && !res.writableEnded) {
          state.turn2ClosedDuringEsc2Send = true
        }
        state.disconnected = deliveredOrdered && !res.writableEnded
        mark('sse_turn2_close', {
          turn: 2,
          stopping: state.stopping,
          abortAttempt: state.abortAttempt,
          abortDeliveredSeq: state.abortDeliveredSeq,
          abortPendingSeq: state.abortPendingSeq,
          abortSequenceInvalid: state.abortSequenceInvalid,
          abortKeyCount: state.abortDeliveredKeys.length,
          abortRequestedAt: state.abortRequestedAt,
          writableEnded: Boolean(res.writableEnded),
          disconnected: state.disconnected,
          closedDuringEsc2Send: state.turn2ClosedDuringEsc2Send,
        })
        if (!state.disconnected) state.failed = true
      })
    } else if (n === 3) {
      begin(res, state.resumed)
      mark('sse_turn3_written', { turn: 3 })
      res.once('finish', () => {
        state.turn3Finished = true
        mark('sse_turn3_finish', { turn: 3, writableEnded: Boolean(res.writableEnded) })
      })
      res.once('close', () => {
        mark('sse_turn3_close', { turn: 3, writableEnded: Boolean(res.writableEnded) })
        if (!res.writableEnded) state.failed = true
      })
      finish(res)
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
  return {
    url: `http://127.0.0.1:${server.address().port}`,
    close() { server.close(); server.closeAllConnections() },
  }
}

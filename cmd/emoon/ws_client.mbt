///|
/// Browser-like text WebSocket client for bare renderer realms.
///
/// The embedded JavaScript is dependency-free: the host supplies Event,
/// EventTarget, and the asynchronous command request function.
fn ws_client_js() -> String {
  let s =
    #|function installSocketClient(g, request) {
    #|  'use strict';
    #|  if (!g || (typeof g !== 'object' && typeof g !== 'function')) return false;
    #|  if (typeof request !== 'function') return false;
    #|  if (typeof g.EventTarget !== 'function' || typeof g.Event !== 'function') return false;
    #|  if (typeof g.WebSocket === 'function') {
    #|    return g.WebSocket.__socketClientSynthetic === true;
    #|  }
    #|
    #|  const MAX_COMMAND_JSON_BYTES = 24000;
    #|  const MAX_PENDING_SENDS = 64;
    #|  const MAX_PENDING_SEND_BYTES = 1048576;
    #|  const MAX_CLOSE_REASON_BYTES = 123;
    #|
    #|  function reportException(error) {
    #|    if (g.console && typeof g.console.error === 'function') {
    #|      try { g.console.error(error); } catch (_) {}
    #|    }
    #|  }
    #|
    #|  function namedError(name, message) {
    #|    if (typeof g.DOMException === 'function') {
    #|      try { return new g.DOMException(String(message), String(name)); } catch (_) {}
    #|    }
    #|    const error = new Error(String(message));
    #|    error.name = String(name);
    #|    return error;
    #|  }
    #|
    #|  function toUSVString(value) {
    #|    const input = String(value);
    #|    let output = '';
    #|    for (let index = 0; index < input.length; index++) {
    #|      const unit = input.charCodeAt(index);
    #|      if (unit >= 0xd800 && unit <= 0xdbff) {
    #|        if (index + 1 < input.length) {
    #|          const next = input.charCodeAt(index + 1);
    #|          if (next >= 0xdc00 && next <= 0xdfff) {
    #|            output += input.charAt(index) + input.charAt(index + 1);
    #|            index++;
    #|            continue;
    #|          }
    #|        }
    #|        output += '\ufffd';
    #|      } else if (unit >= 0xdc00 && unit <= 0xdfff) {
    #|        output += '\ufffd';
    #|      } else {
    #|        output += input.charAt(index);
    #|      }
    #|    }
    #|    return output;
    #|  }
    #|
    #|  function utf8ByteLength(text) {
    #|    let bytes = 0;
    #|    for (let index = 0; index < text.length; index++) {
    #|      const unit = text.charCodeAt(index);
    #|      if (unit < 0x80) {
    #|        bytes += 1;
    #|      } else if (unit < 0x800) {
    #|        bytes += 2;
    #|      } else if (unit >= 0xd800 && unit <= 0xdbff &&
    #|        index + 1 < text.length) {
    #|        const next = text.charCodeAt(index + 1);
    #|        if (next >= 0xdc00 && next <= 0xdfff) {
    #|          bytes += 4;
    #|          index++;
    #|        } else {
    #|          bytes += 3;
    #|        }
    #|      } else {
    #|        bytes += 3;
    #|      }
    #|    }
    #|    return bytes;
    #|  }
    #|
    #|  function commandJsonBytes(command) {
    #|    let json;
    #|    try {
    #|      json = JSON.stringify(command);
    #|    } catch (_) {
    #|      return MAX_COMMAND_JSON_BYTES + 1;
    #|    }
    #|    if (typeof json !== 'string') return MAX_COMMAND_JSON_BYTES + 1;
    #|    return utf8ByteLength(json);
    #|  }
    #|
    #|  function commandWithinLimit(command) {
    #|    return commandJsonBytes(command) <= MAX_COMMAND_JSON_BYTES;
    #|  }
    #|
    #|  function validWebSocketUrl(url) {
    #|    if (!/^wss?:\/\//i.test(url)) return false;
    #|    if (/[\u0000-\u0020\u007f]/.test(url)) return false;
    #|    if (url.indexOf('#') !== -1) return false;
    #|    const rest = url.slice(url.indexOf('://') + 3);
    #|    if (!rest) return false;
    #|    let end = rest.length;
    #|    const slash = rest.indexOf('/');
    #|    const query = rest.indexOf('?');
    #|    if (slash >= 0 && slash < end) end = slash;
    #|    if (query >= 0 && query < end) end = query;
    #|    return end > 0;
    #|  }
    #|
    #|  function normalizeWebSocketUrl(value) {
    #|    const url = toUSVString(value);
    #|    if (!validWebSocketUrl(url)) {
    #|      throw namedError('SyntaxError', 'Invalid WebSocket URL');
    #|    }
    #|    return url;
    #|  }
    #|
    #|  function validProtocolToken(protocol) {
    #|    if (protocol.length === 0) return false;
    #|    const punctuation = "!#$%&'*+-.^_`|~";
    #|    for (let index = 0; index < protocol.length; index++) {
    #|      const character = protocol.charAt(index);
    #|      const unit = protocol.charCodeAt(index);
    #|      const alpha = unit >= 0x61 && unit <= 0x7a;
    #|      const upper = unit >= 0x41 && unit <= 0x5a;
    #|      const digit = unit >= 0x30 && unit <= 0x39;
    #|      if (!alpha && !upper && !digit && punctuation.indexOf(character) === -1) {
    #|        return false;
    #|      }
    #|    }
    #|    return true;
    #|  }
    #|
    #|  function normalizeProtocols(value) {
    #|    if (value === undefined) return [];
    #|    let input = value;
    #|    if (typeof value === 'string') input = [value];
    #|    if (!input || typeof input[Symbol.iterator] !== 'function') {
    #|      throw new TypeError('WebSocket protocols must be a string or iterable');
    #|    }
    #|    const protocols = [];
    #|    for (const item of input) {
    #|      const protocol = toUSVString(item);
    #|      if (!validProtocolToken(protocol)) {
    #|        throw namedError('SyntaxError', 'Invalid WebSocket subprotocol');
    #|      }
    #|      if (protocols.indexOf(protocol) !== -1) {
    #|        throw namedError('SyntaxError', 'Duplicate WebSocket subprotocol');
    #|      }
    #|      protocols.push(protocol);
    #|    }
    #|    return protocols;
    #|  }
    #|
    #|  function isBinaryValue(value) {
    #|    if (!value || (typeof value !== 'object' && typeof value !== 'function')) return false;
    #|    const ArrayBufferCtor = g.ArrayBuffer;
    #|    if (typeof ArrayBufferCtor === 'function') {
    #|      try {
    #|        if (value instanceof ArrayBufferCtor) return true;
    #|      } catch (_) {}
    #|      if (typeof ArrayBufferCtor.isView === 'function') {
    #|        try {
    #|          if (ArrayBufferCtor.isView(value)) return true;
    #|        } catch (_) {}
    #|      }
    #|    }
    #|    if (typeof g.Blob === 'function') {
    #|      try {
    #|        if (value instanceof g.Blob) return true;
    #|      } catch (_) {}
    #|    }
    #|    return false;
    #|  }
    #|
    #|  function makeSocketEvent(type, fields) {
    #|    let event;
    #|    try {
    #|      event = new g.Event(type, { bubbles: false, cancelable: false });
    #|    } catch (_) {
    #|      event = { type: String(type) };
    #|    }
    #|    if (fields) {
    #|      for (const key of Object.keys(fields)) {
    #|        try { event[key] = fields[key]; } catch (_) {}
    #|      }
    #|    }
    #|    return event;
    #|  }
    #|
    #|  function fireSocketEvent(state, type, fields) {
    #|    const socket = state.socket;
    #|    const event = makeSocketEvent(type, fields);
    #|    try {
    #|      if (event.target === null || event.target === undefined) event.target = socket;
    #|    } catch (_) {}
    #|    try {
    #|      socket.dispatchEvent(event);
    #|    } catch (error) {
    #|      reportException(error);
    #|    }
    #|  }
    #|
    #|  const BaseEventTarget = g.EventTarget;
    #|  const states = new WeakMap();
    #|  const wsDiag = g.__emoonInputDiagEnabled === true ? {
    #|    openCount: 0,
    #|    openedCount: 0,
    #|    sendCount: 0,
    #|    sendErrorCount: 0,
    #|    messageCount: 0,
    #|    closeCount: 0,
    #|    lastReadyState: -1,
    #|  } : null;
    #|  if (wsDiag) g.__emoonWsDiag = wsDiag;
    #|  let nextSocketId = 1;
    #|
    #|  function allocateSocketId() {
    #|    if (!Number.isSafeInteger(nextSocketId) || nextSocketId <= 0) {
    #|      throw new Error('WebSocket identifier space exhausted');
    #|    }
    #|    const id = nextSocketId;
    #|    nextSocketId += 1;
    #|    return id;
    #|  }
    #|
    #|  function stateOf(socket) {
    #|    const state = states.get(socket);
    #|    if (!state) throw new TypeError('Illegal invocation');
    #|    return state;
    #|  }
    #|
    #|  function defer(task) {
    #|    Promise.resolve().then(task);
    #|  }
    #|
    #|  function addBufferedBytes(state, bytes) {
    #|    state.bufferedAmount = Math.min(Number.MAX_SAFE_INTEGER, state.bufferedAmount + bytes);
    #|  }
    #|
    #|  function releasePendingSend(state, operation) {
    #|    if (!operation.pendingAccounted) return;
    #|    operation.pendingAccounted = false;
    #|    state.pendingSendCount = Math.max(0, state.pendingSendCount - 1);
    #|    state.pendingSendBytes = Math.max(0, state.pendingSendBytes - operation.payloadBytes);
    #|  }
    #|
    #|  function clearQueuedOperations(state) {
    #|    for (const operation of state.operations) {
    #|      if (operation.kind === 'send') releasePendingSend(state, operation);
    #|    }
    #|    state.operations.length = 0;
    #|  }
    #|
    #|  function emitError(state) {
    #|    state.errorDispatched = true;
    #|    fireSocketEvent(state, 'error');
    #|  }
    #|
    #|  function failSocket(state) {
    #|    if (state.terminal) return;
    #|    state.terminal = true;
    #|    clearQueuedOperations(state);
    #|    state.readyState = 2;
    #|    if (!state.errorDispatched) emitError(state);
    #|    state.readyState = 3;
    #|    if (wsDiag) {
    #|      wsDiag.closeCount += 1;
    #|      wsDiag.lastReadyState = 3;
    #|    }
    #|    fireSocketEvent(state, 'close', { code: 1006, reason: '', wasClean: false });
    #|  }
    #|
    #|  function finishClose(state, code, reason, wasClean) {
    #|    if (state.terminal) return;
    #|    state.terminal = true;
    #|    clearQueuedOperations(state);
    #|    state.readyState = 3;
    #|    if (wsDiag) {
    #|      wsDiag.closeCount += 1;
    #|      wsDiag.lastReadyState = 3;
    #|    }
    #|    fireSocketEvent(state, 'close', { code, reason, wasClean });
    #|  }
    #|
    #|  function validAckReply(reply) {
    #|    return !!reply && typeof reply === 'object' &&
    #|      Array.isArray(reply.events) && reply.events.length === 0;
    #|  }
    #|
    #|  function pumpOperations(state) {
    #|    if (state.operationInFlight || state.terminal) return;
    #|    const operation = state.operations.shift();
    #|    if (!operation) return;
    #|    state.operationInFlight = true;
    #|    let outcome;
    #|    try {
    #|      outcome = request(operation.command);
    #|    } catch (error) {
    #|      defer(() => settleOperation(state, operation, { success: false, error }));
    #|      return;
    #|    }
    #|    Promise.resolve(outcome).then(
    #|      (reply) => settleOperation(state, operation, { success: true, reply }),
    #|      (error) => settleOperation(state, operation, { success: false, error }),
    #|    );
    #|  }
    #|
    #|  function settleOperation(state, operation, completion) {
    #|    state.operationInFlight = false;
    #|    if (operation.kind === 'send') {
    #|      releasePendingSend(state, operation);
    #|      if (completion.success) {
    #|        state.bufferedAmount = Math.max(0, state.bufferedAmount - operation.payloadBytes);
    #|      } else if (wsDiag) {
    #|        wsDiag.sendErrorCount += 1;
    #|      }
    #|    }
    #|
    #|    let openSucceeded = false;
    #|    if (!state.terminal) {
    #|      if (!completion.success || !validAckReply(completion.reply)) {
    #|        failSocket(state);
    #|      } else if (operation.kind === 'open') {
    #|        state.openAcknowledged = true;
    #|        openSucceeded = true;
    #|      }
    #|    }
    #|
    #|    pumpOperations(state);
    #|    if ((openSucceeded || operation.kind === 'close') && !state.operationInFlight) {
    #|      startPolling(state);
    #|    }
    #|  }
    #|
    #|  function enqueueOperation(state, operation) {
    #|    state.operations.push(operation);
    #|    pumpOperations(state);
    #|  }
    #|
    #|  function validateCloseEvent(raw) {
    #|    let code = 1006;
    #|    let reason = '';
    #|    let wasClean = false;
    #|    if ('code' in raw) {
    #|      if (!Number.isInteger(raw.code) || raw.code < 0 || raw.code > 65535) {
    #|        throw new Error('Invalid WebSocket close event');
    #|      }
    #|      code = raw.code;
    #|    }
    #|    if ('reason' in raw) {
    #|      if (typeof raw.reason !== 'string') throw new Error('Invalid WebSocket close event');
    #|      reason = raw.reason;
    #|    }
    #|    if ('wasClean' in raw) {
    #|      if (typeof raw.wasClean !== 'boolean') throw new Error('Invalid WebSocket close event');
    #|      wasClean = raw.wasClean;
    #|    }
    #|    return { code, reason, wasClean };
    #|  }
    #|
    #|  function processSocketEvent(state, raw) {
    #|    if (!raw || typeof raw !== 'object') throw new Error('Invalid WebSocket event');
    #|    if (state.terminal) return;
    #|    const type = raw.type;
    #|    if (type === 'open') {
    #|      if ('protocol' in raw && typeof raw.protocol !== 'string') {
    #|        throw new Error('Invalid WebSocket open event');
    #|      }
    #|      state.hostOpened = true;
    #|      if (state.readyState !== 0) return;
    #|      state.protocol = typeof raw.protocol === 'string' ? raw.protocol : '';
    #|      state.readyState = 1;
    #|      state.localOpened = true;
    #|      if (wsDiag) {
    #|        wsDiag.openedCount += 1;
    #|        wsDiag.lastReadyState = 1;
    #|      }
    #|      fireSocketEvent(state, 'open');
    #|      return;
    #|    }
    #|    if (type === 'message') {
    #|      if (typeof raw.data !== 'string') throw new Error('Invalid WebSocket message event');
    #|      if (!state.hostOpened) throw new Error('WebSocket message before open');
    #|      if (!state.localOpened) return;
    #|      if (state.readyState !== 1 && state.readyState !== 2) return;
    #|      if (wsDiag) wsDiag.messageCount += 1;
    #|      fireSocketEvent(state, 'message', { data: raw.data });
    #|      return;
    #|    }
    #|    if (type === 'error') {
    #|      emitError(state);
    #|      return;
    #|    }
    #|    if (type === 'close') {
    #|      const close = validateCloseEvent(raw);
    #|      finishClose(state, close.code, close.reason, close.wasClean);
    #|      return;
    #|    }
    #|    throw new Error('Unknown WebSocket event');
    #|  }
    #|
    #|  function settlePoll(state, completion) {
    #|    state.pollInFlight = false;
    #|    if (state.terminal) return;
    #|    if (!completion.success) {
    #|      failSocket(state);
    #|      return;
    #|    }
    #|    const reply = completion.reply;
    #|    if (!reply || typeof reply !== 'object' || !Array.isArray(reply.events)) {
    #|      failSocket(state);
    #|      return;
    #|    }
    #|    let protocolError = null;
    #|    for (const event of reply.events) {
    #|      try {
    #|        processSocketEvent(state, event);
    #|      } catch (error) {
    #|        protocolError = error;
    #|        break;
    #|      }
    #|      if (state.terminal) break;
    #|    }
    #|    if (protocolError) {
    #|      failSocket(state);
    #|      return;
    #|    }
    #|    if (!state.terminal) startPolling(state);
    #|  }
    #|
    #|  function startPolling(state) {
    #|    if (!state.openAcknowledged || state.terminal || state.pollInFlight) return;
    #|    const command = { op: 'poll', id: state.id };
    #|    if (!commandWithinLimit(command)) {
    #|      defer(() => failSocket(state));
    #|      return;
    #|    }
    #|    state.pollInFlight = true;
    #|    let outcome;
    #|    try {
    #|      outcome = request(command);
    #|    } catch (error) {
    #|      defer(() => settlePoll(state, { success: false, error }));
    #|      return;
    #|    }
    #|    Promise.resolve(outcome).then(
    #|      (reply) => settlePoll(state, { success: true, reply }),
    #|      (error) => settlePoll(state, { success: false, error }),
    #|    );
    #|  }
    #|
    #|  class WebSocket extends BaseEventTarget {
    #|    constructor(url, protocols = undefined) {
    #|      super();
    #|      if (url === undefined) throw new TypeError('WebSocket requires a URL');
    #|      const normalizedUrl = normalizeWebSocketUrl(url);
    #|      const normalizedProtocols = normalizeProtocols(protocols);
    #|      const id = allocateSocketId();
    #|      const openCommand = {
    #|        op: 'open',
    #|        id,
    #|        url: normalizedUrl,
    #|        protocols: normalizedProtocols,
    #|      };
    #|      if (!commandWithinLimit(openCommand)) {
    #|        throw namedError('QuotaExceededError', 'WebSocket open command is too large');
    #|      }
    #|      const state = {
    #|        socket: this,
    #|        id,
    #|        url: normalizedUrl,
    #|        readyState: 0,
    #|        bufferedAmount: 0,
    #|        protocol: '',
    #|        extensions: '',
    #|        binaryType: 'blob',
    #|        handlers: { open: null, message: null, error: null, close: null },
    #|        operations: [],
    #|        operationInFlight: false,
    #|        openAcknowledged: false,
    #|        hostOpened: false,
    #|        localOpened: false,
    #|        closeRequested: false,
    #|        terminal: false,
    #|        pollInFlight: false,
    #|        errorDispatched: false,
    #|        pendingSendCount: 0,
    #|        pendingSendBytes: 0,
    #|      };
    #|      states.set(this, state);
    #|      for (const type of ['open', 'message', 'error', 'close']) {
    #|        this.addEventListener(type, (event) => {
    #|          const handler = state.handlers[type];
    #|          if (typeof handler !== 'function') return;
    #|          try {
    #|            handler.call(state.socket, event);
    #|          } catch (error) {
    #|            reportException(error);
    #|          }
    #|        });
    #|      }
    #|      if (wsDiag) {
    #|        wsDiag.openCount += 1;
    #|        wsDiag.lastReadyState = 0;
    #|      }
    #|      enqueueOperation(state, { kind: 'open', command: openCommand });
    #|    }
    #|
    #|    get url() { return stateOf(this).url; }
    #|    get readyState() { return stateOf(this).readyState; }
    #|    get bufferedAmount() { return stateOf(this).bufferedAmount; }
    #|    get extensions() { return stateOf(this).extensions; }
    #|    get protocol() { return stateOf(this).protocol; }
    #|
    #|    get binaryType() { return stateOf(this).binaryType; }
    #|    set binaryType(value) {
    #|      const state = stateOf(this);
    #|      if (value === 'blob' || value === 'arraybuffer') state.binaryType = value;
    #|    }
    #|
    #|    get onopen() { return stateOf(this).handlers.open; }
    #|    set onopen(value) {
    #|      stateOf(this).handlers.open = typeof value === 'function' ? value : null;
    #|    }
    #|    get onmessage() { return stateOf(this).handlers.message; }
    #|    set onmessage(value) {
    #|      stateOf(this).handlers.message = typeof value === 'function' ? value : null;
    #|    }
    #|    get onerror() { return stateOf(this).handlers.error; }
    #|    set onerror(value) {
    #|      stateOf(this).handlers.error = typeof value === 'function' ? value : null;
    #|    }
    #|    get onclose() { return stateOf(this).handlers.close; }
    #|    set onclose(value) {
    #|      stateOf(this).handlers.close = typeof value === 'function' ? value : null;
    #|    }
    #|
    #|    send(data) {
    #|      const state = stateOf(this);
    #|      if (state.readyState === 0) {
    #|        throw namedError('InvalidStateError', 'WebSocket is still connecting');
    #|      }
    #|      if (typeof data !== 'string') throw new TypeError('Only text WebSocket messages are supported');
    #|      const text = toUSVString(data);
    #|      const payloadBytes = utf8ByteLength(text);
    #|      if (state.readyState !== 1) {
    #|        addBufferedBytes(state, payloadBytes);
    #|        return;
    #|      }
    #|      const command = { op: 'send', id: state.id, data: text };
    #|      if (!commandWithinLimit(command)) {
    #|        throw namedError('QuotaExceededError', 'WebSocket send command is too large');
    #|      }
    #|      if (state.pendingSendCount >= MAX_PENDING_SENDS ||
    #|        state.pendingSendBytes + payloadBytes > MAX_PENDING_SEND_BYTES) {
    #|        throw namedError('QuotaExceededError', 'WebSocket send queue is full');
    #|      }
    #|      state.pendingSendCount += 1;
    #|      state.pendingSendBytes += payloadBytes;
    #|      addBufferedBytes(state, payloadBytes);
    #|      if (wsDiag) wsDiag.sendCount += 1;
    #|      enqueueOperation(state, {
    #|        kind: 'send',
    #|        command,
    #|        payloadBytes,
    #|        pendingAccounted: true,
    #|      });
    #|    }
    #|
    #|    close(code = undefined, reason = undefined) {
    #|      const state = stateOf(this);
    #|      let closeCode = 1000;
    #|      if (code !== undefined) {
    #|        const numeric = Number(code);
    #|        if (!Number.isInteger(numeric) ||
    #|          (numeric !== 1000 && (numeric < 3000 || numeric > 4999))) {
    #|          throw namedError('InvalidAccessError', 'Invalid WebSocket close code');
    #|        }
    #|        closeCode = numeric;
    #|      }
    #|      const closeReason = reason === undefined ? '' : toUSVString(reason);
    #|      if (utf8ByteLength(closeReason) > MAX_CLOSE_REASON_BYTES) {
    #|        throw namedError('SyntaxError', 'WebSocket close reason is too long');
    #|      }
    #|      if (state.readyState === 2 || state.readyState === 3) return;
    #|      const command = { op: 'close', id: state.id, code: closeCode, reason: closeReason };
    #|      if (!commandWithinLimit(command)) {
    #|        throw namedError('QuotaExceededError', 'WebSocket close command is too large');
    #|      }
    #|      state.readyState = 2;
    #|      state.closeRequested = true;
    #|      enqueueOperation(state, { kind: 'close', command });
    #|    }
    #|  }
    #|
    #|  function defineConstant(name, value) {
    #|    Object.defineProperty(WebSocket, name, { value });
    #|    Object.defineProperty(WebSocket.prototype, name, { value });
    #|  }
    #|  defineConstant('CONNECTING', 0);
    #|  defineConstant('OPEN', 1);
    #|  defineConstant('CLOSING', 2);
    #|  defineConstant('CLOSED', 3);
    #|  Object.defineProperty(WebSocket, '__socketClientSynthetic', { value: true });
    #|
    #|  try {
    #|    g.WebSocket = WebSocket;
    #|  } catch (_) {
    #|    return false;
    #|  }
    #|  return true;
    #|}
    #|
  s
}

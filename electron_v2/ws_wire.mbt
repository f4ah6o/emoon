///|
/// Main-process RFC6455 WebSocket wire client source.
///
/// The embedded JavaScript is module-local and side-effect free until the
/// lexical `emoonOpenSocket` function is called. It is intentionally limited to
/// plaintext `ws:` URLs whose parsed host is exactly the `127.0.0.1` or `::1`
/// loopback IP address. The caller remains responsible for origin, session,
/// and webRequest authorization; this layer never injects credentials and
/// never includes caller header values in errors.
///
/// Events use `{ type: 'open', protocol }`, `{ type: 'message', data }`,
/// `{ type: 'error', data }`, and `{ type: 'close', code, reason, wasClean }`.
/// The wire API is text-only: binary application frames receive a 1003 close
/// rather than being lossily converted to strings. Text messages are bounded
/// to 256 KiB of UTF-8 payload across all fragments. `destroy()` is
/// idempotent, forcibly releases transport resources, and produces one final
/// abnormal close event unless the socket already reached a terminal state.
pub fn ws_wire_js() -> String {
  let s =
    #|import http from 'node:http';
    #|import crypto from 'node:crypto';
    #|
    #|const EMOON_WS_GUID = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';
    #|const EMOON_WS_MAX_TEXT_BYTES = 262144;
    #|const EMOON_WS_MAX_HEADERS = 64;
    #|const EMOON_WS_MAX_HEADER_VALUE_BYTES = 4096;
    #|const EMOON_WS_MAX_HEADER_TOTAL_BYTES = 16384;
    #|const EMOON_WS_MAX_PROTOCOLS = 16;
    #|const EMOON_WS_MAX_PROTOCOL_BYTES = 128;
    #|const EMOON_WS_CLOSE_TIMEOUT_MS = 1000;
    #|const EMOON_WS_HANDSHAKE_TIMEOUT_MS = 10000;
    #|
    #|const EMOON_WS_FORBIDDEN_REQUEST_HEADERS = new Set([
    #|  'host',
    #|  'connection',
    #|  'upgrade',
    #|  'sec-websocket-key',
    #|  'sec-websocket-version',
    #|  'sec-websocket-protocol',
    #|  'sec-websocket-extensions',
    #|  'sec-websocket-accept',
    #|  'content-length',
    #|  'transfer-encoding',
    #|  'expect',
    #|  'keep-alive',
    #|  'proxy-connection',
    #|  'te',
    #|  'trailer',
    #|  'http2-settings',
    #|]);
    #|
    #|function emoonWsRejection(kind) {
    #|  const error = new Error(kind);
    #|  error.emoonWsKind = kind;
    #|  return error;
    #|}
    #|
    #|function emoonWsKind(error, fallback) {
    #|  return error && typeof error.emoonWsKind === 'string' ? error.emoonWsKind : fallback;
    #|}
    #|
    #|function emoonWsIsHeaderName(value) {
    #|  if (typeof value !== 'string' || value.length === 0 || value.length > 128) return false;
    #|  for (let i = 0; i < value.length; i++) {
    #|    const code = value.charCodeAt(i);
    #|    const alpha = (code >= 0x41 && code <= 0x5a) || (code >= 0x61 && code <= 0x7a);
    #|    const digit = code >= 0x30 && code <= 0x39;
    #|    const mark = code === 0x21 || code === 0x23 || code === 0x24 || code === 0x25 ||
    #|      code === 0x26 || code === 0x27 || code === 0x2a || code === 0x2b ||
    #|      code === 0x2d || code === 0x2e || code === 0x5e || code === 0x5f ||
    #|      code === 0x60 || code === 0x7c || code === 0x7e;
    #|    if (!alpha && !digit && !mark) return false;
    #|  }
    #|  return true;
    #|}
    #|
    #|function emoonWsIsHeaderValue(value) {
    #|  if (typeof value !== 'string' || value.length > EMOON_WS_MAX_HEADER_VALUE_BYTES) return false;
    #|  for (let i = 0; i < value.length; i++) {
    #|    const code = value.charCodeAt(i);
    #|    if (code === 0x09) continue;
    #|    if (code < 0x20 || code === 0x7f || code > 0xff) return false;
    #|  }
    #|  return true;
    #|}
    #|
    #|function emoonWsNormalizeHeaders(input) {
    #|  if (input === undefined || input === null) return [];
    #|  let pairs;
    #|  if (Array.isArray(input)) {
    #|    pairs = input;
    #|  } else if (input instanceof Map) {
    #|    try {
    #|      pairs = Array.from(input.entries());
    #|    } catch (_) {
    #|      throw emoonWsRejection('invalid-headers');
    #|    }
    #|  } else if (typeof input === 'object') {
    #|    try {
    #|      pairs = Object.entries(input);
    #|    } catch (_) {
    #|      throw emoonWsRejection('invalid-headers');
    #|    }
    #|  } else {
    #|    throw emoonWsRejection('invalid-headers');
    #|  }
    #|  if (pairs.length > EMOON_WS_MAX_HEADERS) throw emoonWsRejection('invalid-headers');
    #|
    #|  const result = [];
    #|  const seen = new Set();
    #|  let totalValueBytes = 0;
    #|  for (const pair of pairs) {
    #|    if (!Array.isArray(pair) || pair.length !== 2) throw emoonWsRejection('invalid-headers');
    #|    const name = pair[0];
    #|    if (!emoonWsIsHeaderName(name)) throw emoonWsRejection('invalid-headers');
    #|    const lowerName = name.toLowerCase();
    #|    if (EMOON_WS_FORBIDDEN_REQUEST_HEADERS.has(lowerName) || seen.has(lowerName)) {
    #|      throw emoonWsRejection('invalid-headers');
    #|    }
    #|    seen.add(lowerName);
    #|
    #|    const rawValues = Array.isArray(pair[1]) ? pair[1] : [pair[1]];
    #|    if (rawValues.length === 0 || rawValues.length > 8) throw emoonWsRejection('invalid-headers');
    #|    const values = [];
    #|    for (const rawValue of rawValues) {
    #|      if (!emoonWsIsHeaderValue(rawValue)) throw emoonWsRejection('invalid-headers');
    #|      totalValueBytes += rawValue.length;
    #|      if (totalValueBytes > EMOON_WS_MAX_HEADER_TOTAL_BYTES) {
    #|        throw emoonWsRejection('invalid-headers');
    #|      }
    #|      values.push(rawValue);
    #|    }
    #|    result.push([name, values.length === 1 ? values[0] : values]);
    #|  }
    #|  return result;
    #|}
    #|
    #|function emoonWsNormalizeProtocols(input) {
    #|  if (input === undefined || input === null) return [];
    #|  let values;
    #|  if (typeof input === 'string') {
    #|    values = [input];
    #|  } else if (input && typeof input[Symbol.iterator] === 'function') {
    #|    try {
    #|      values = Array.from(input);
    #|    } catch (_) {
    #|      throw emoonWsRejection('invalid-protocols');
    #|    }
    #|  } else {
    #|    throw emoonWsRejection('invalid-protocols');
    #|  }
    #|  if (values.length > EMOON_WS_MAX_PROTOCOLS) throw emoonWsRejection('invalid-protocols');
    #|
    #|  const result = [];
    #|  const seen = new Set();
    #|  for (const value of values) {
    #|    if (!emoonWsIsHeaderName(value) || value.length > EMOON_WS_MAX_PROTOCOL_BYTES || seen.has(value)) {
    #|      throw emoonWsRejection('invalid-protocols');
    #|    }
    #|    seen.add(value);
    #|    result.push(value);
    #|  }
    #|  return result;
    #|}
    #|
    #|function emoonWsParseUrl(input) {
    #|  let source;
    #|  let parsed;
    #|  try {
    #|    source = String(input);
    #|    parsed = new URL(source);
    #|  } catch (_) {
    #|    throw emoonWsRejection('invalid-url');
    #|  }
    #|  if (parsed.protocol !== 'ws:' || parsed.username !== '' || parsed.password !== '') {
    #|    throw emoonWsRejection('invalid-url');
    #|  }
    #|
    #|  let connectHost;
    #|  if (parsed.hostname === '127.0.0.1') {
    #|    connectHost = '127.0.0.1';
    #|  } else if (parsed.hostname === '[::1]' || parsed.hostname === '::1') {
    #|    connectHost = '::1';
    #|  } else {
    #|    throw emoonWsRejection('invalid-url');
    #|  }
    #|
    #|  const port = parsed.port === '' ? 80 : Number(parsed.port);
    #|  if (!Number.isInteger(port) || port < 1 || port > 65535) {
    #|    throw emoonWsRejection('invalid-url');
    #|  }
    #|  return {
    #|    connectHost,
    #|    port,
    #|    hostHeader: parsed.host,
    #|    path: `${parsed.pathname || '/'}${parsed.search}`,
    #|  };
    #|}
    #|
    #|function emoonWsValidUtf8(bytes) {
    #|  let index = 0;
    #|  while (index < bytes.length) {
    #|    const first = bytes[index];
    #|    if (first <= 0x7f) {
    #|      index++;
    #|      continue;
    #|    }
    #|    if (first >= 0xc2 && first <= 0xdf) {
    #|      if (index + 1 >= bytes.length) return false;
    #|      const second = bytes[index + 1];
    #|      if (second < 0x80 || second > 0xbf) return false;
    #|      index += 2;
    #|      continue;
    #|    }
    #|    if (first >= 0xe0 && first <= 0xef) {
    #|      if (index + 2 >= bytes.length) return false;
    #|      const second = bytes[index + 1];
    #|      const third = bytes[index + 2];
    #|      if (third < 0x80 || third > 0xbf) return false;
    #|      if (first === 0xe0) {
    #|        if (second < 0xa0 || second > 0xbf) return false;
    #|      } else if (first === 0xed) {
    #|        if (second < 0x80 || second > 0x9f) return false;
    #|      } else if (second < 0x80 || second > 0xbf) {
    #|        return false;
    #|      }
    #|      index += 3;
    #|      continue;
    #|    }
    #|    if (first >= 0xf0 && first <= 0xf4) {
    #|      if (index + 3 >= bytes.length) return false;
    #|      const second = bytes[index + 1];
    #|      const third = bytes[index + 2];
    #|      const fourth = bytes[index + 3];
    #|      if (third < 0x80 || third > 0xbf || fourth < 0x80 || fourth > 0xbf) return false;
    #|      if (first === 0xf0) {
    #|        if (second < 0x90 || second > 0xbf) return false;
    #|      } else if (first === 0xf4) {
    #|        if (second < 0x80 || second > 0x8f) return false;
    #|      } else if (second < 0x80 || second > 0xbf) {
    #|        return false;
    #|      }
    #|      index += 4;
    #|      continue;
    #|    }
    #|    return false;
    #|  }
    #|  return true;
    #|}
    #|
    #|function emoonWsDecodeValidUtf8(bytes) {
    #|  return Buffer.from(bytes).toString('utf8');
    #|}
    #|
    #|function emoonWsValidCloseCode(code) {
    #|  return Number.isInteger(code) && code >= 1000 && code <= 4999 &&
    #|    code !== 1004 && code !== 1005 && code !== 1006 && code !== 1015;
    #|}
    #|
    #|function emoonWsClosePayload(code, reason) {
    #|  if (code === undefined) return Buffer.alloc(0);
    #|  const reasonBytes = Buffer.from(reason, 'utf8');
    #|  const payload = Buffer.allocUnsafe(2 + reasonBytes.length);
    #|  payload.writeUInt16BE(code, 0);
    #|  reasonBytes.copy(payload, 2);
    #|  return payload;
    #|}
    #|
    #|function emoonWsEncodeFrame(opcode, payload) {
    #|  const length = payload.length;
    #|  let headerLength = 2;
    #|  if (length >= 126 && length <= 0xffff) headerLength += 2;
    #|  else if (length > 0xffff) headerLength += 8;
    #|
    #|  const frame = Buffer.allocUnsafe(headerLength + 4 + length);
    #|  frame[0] = 0x80 | opcode;
    #|  let offset = 2;
    #|  if (length < 126) {
    #|    frame[1] = 0x80 | length;
    #|  } else if (length <= 0xffff) {
    #|    frame[1] = 0x80 | 126;
    #|    frame.writeUInt16BE(length, offset);
    #|    offset += 2;
    #|  } else {
    #|    frame[1] = 0x80 | 127;
    #|    frame.writeBigUInt64BE(BigInt(length), offset);
    #|    offset += 8;
    #|  }
    #|  const mask = crypto.randomBytes(4);
    #|  mask.copy(frame, offset);
    #|  offset += 4;
    #|  for (let i = 0; i < length; i++) {
    #|    frame[offset + i] = payload[i] ^ mask[i & 3];
    #|  }
    #|  return frame;
    #|}
    #|
    #|function emoonWsTokenListHas(value, wanted) {
    #|  if (typeof value !== 'string') return false;
    #|  const lowerWanted = wanted.toLowerCase();
    #|  for (const part of value.split(',')) {
    #|    if (part.trim().toLowerCase() === lowerWanted) return true;
    #|  }
    #|  return false;
    #|}
    #|
    #|function emoonWsResponseHeader(headers, wanted) {
    #|  const absent = { present: false, multiple: false, value: undefined };
    #|  if (!headers || typeof headers !== 'object') return absent;
    #|  const lowerWanted = wanted.toLowerCase();
    #|  let count = 0;
    #|  let value;
    #|  let multiple = false;
    #|  for (const name of Object.keys(headers)) {
    #|    if (name.toLowerCase() !== lowerWanted) continue;
    #|    count++;
    #|    const candidate = headers[name];
    #|    if (Array.isArray(candidate)) {
    #|      if (candidate.length !== 1) multiple = true;
    #|      else value = candidate[0];
    #|    } else {
    #|      value = candidate;
    #|    }
    #|  }
    #|  if (count === 0) return absent;
    #|  return { present: true, multiple: multiple || count > 1, value };
    #|}
    #|
    #|function emoonWsSingleResponseHeader(field) {
    #|  return field.present && !field.multiple && typeof field.value === 'string'
    #|    ? field.value
    #|    : undefined;
    #|}
    #|
    #|function emoonWsSetRequestHeader(headers, name, value) {
    #|  Object.defineProperty(headers, name, {
    #|    value,
    #|    writable: true,
    #|    enumerable: true,
    #|    configurable: true,
    #|  });
    #|}
    #|
    #|function emoonWsValidateHandshake(response, key, offeredProtocols) {
    #|  if (!response || response.statusCode !== 101) throw emoonWsRejection('handshake-rejected');
    #|  const headers = response.headers || {};
    #|  const upgrade = emoonWsSingleResponseHeader(emoonWsResponseHeader(headers, 'upgrade'));
    #|  const connection = emoonWsSingleResponseHeader(emoonWsResponseHeader(headers, 'connection'));
    #|  const accept = emoonWsSingleResponseHeader(emoonWsResponseHeader(headers, 'sec-websocket-accept'));
    #|  const extensionsField = emoonWsResponseHeader(headers, 'sec-websocket-extensions');
    #|  const extensions = emoonWsSingleResponseHeader(extensionsField);
    #|  const protocolField = emoonWsResponseHeader(headers, 'sec-websocket-protocol');
    #|  const protocol = emoonWsSingleResponseHeader(protocolField);
    #|
    #|  if (!emoonWsTokenListHas(typeof upgrade === 'string' ? upgrade : '', 'websocket') ||
    #|      !emoonWsTokenListHas(typeof connection === 'string' ? connection : '', 'upgrade')) {
    #|    throw emoonWsRejection('handshake-rejected');
    #|  }
    #|  const expectedAccept = crypto.createHash('sha1')
    #|    .update(key + EMOON_WS_GUID, 'latin1')
    #|    .digest('base64');
    #|  if (typeof accept !== 'string' || accept.trim() !== expectedAccept) {
    #|    throw emoonWsRejection('handshake-rejected');
    #|  }
    #|  if (extensionsField.present && (extensions === undefined || extensions.trim() !== '')) {
    #|    throw emoonWsRejection('handshake-rejected');
    #|  }
    #|  if (!protocolField.present) return '';
    #|  if (typeof protocol !== 'string' || protocol.includes(',') || !offeredProtocols.includes(protocol.trim())) {
    #|    throw emoonWsRejection('handshake-rejected');
    #|  }
    #|  return protocol.trim();
    #|}
    #|
    #|function emoonOpenSocket(url, protocols, headers, emit) {
    #|  if (typeof emit !== 'function') throw new TypeError('emoon websocket event sink must be a function');
    #|
    #|  const state = {
    #|    open: false,
    #|    terminal: false,
    #|    errorEmitted: false,
    #|    closeSent: false,
    #|    request: null,
    #|    socket: null,
    #|    handshakeTimer: null,
    #|    closeTimer: null,
    #|    receiveBuffer: Buffer.alloc(0),
    #|    fragmented: false,
    #|    fragmentParts: [],
    #|    fragmentBytes: 0,
    #|  };
    #|
    #|  function deliver(event) {
    #|    emit(event);
    #|  }
    #|
    #|  function emitError(kind) {
    #|    if (state.terminal || state.errorEmitted) return;
    #|    state.errorEmitted = true;
    #|    deliver({ type: 'error', data: kind });
    #|  }
    #|
    #|  function clearHandshakeTimer() {
    #|    if (state.handshakeTimer !== null) {
    #|      clearTimeout(state.handshakeTimer);
    #|      state.handshakeTimer = null;
    #|    }
    #|  }
    #|
    #|  function clearCloseTimer() {
    #|    if (state.closeTimer !== null) {
    #|      clearTimeout(state.closeTimer);
    #|      state.closeTimer = null;
    #|    }
    #|  }
    #|
    #|  function armCloseTimer() {
    #|    clearCloseTimer();
    #|    state.closeTimer = setTimeout(() => {
    #|      state.closeTimer = null;
    #|      if (state.terminal) return;
    #|      emitError('close-timeout');
    #|      finishClose(1006, '', false, false);
    #|    }, EMOON_WS_CLOSE_TIMEOUT_MS);
    #|    if (typeof state.closeTimer.unref === 'function') state.closeTimer.unref();
    #|  }
    #|
    #|  function releaseCompletedRequest() {
    #|    const request = state.request;
    #|    state.request = null;
    #|    if (request && typeof request.removeListener === 'function') {
    #|      request.removeListener('upgrade', handleUpgrade);
    #|      request.removeListener('response', handleResponse);
    #|      request.removeListener('error', handleRequestError);
    #|    }
    #|  }
    #|
    #|  function endSocketAfterFlush(socket) {
    #|    if (typeof socket.end !== 'function') {
    #|      try {
    #|        if (typeof socket.destroy === 'function') socket.destroy();
    #|      } catch (_) {}
    #|      return;
    #|    }
    #|    let finished = false;
    #|    let timer = null;
    #|    const destroy = () => {
    #|      if (finished) return;
    #|      finished = true;
    #|      if (timer !== null) clearTimeout(timer);
    #|      try {
    #|        if (typeof socket.destroy === 'function') socket.destroy();
    #|      } catch (_) {}
    #|    };
    #|    timer = setTimeout(destroy, EMOON_WS_CLOSE_TIMEOUT_MS);
    #|    if (typeof timer.unref === 'function') timer.unref();
    #|    try {
    #|      socket.end(() => destroy());
    #|    } catch (_) {
    #|      destroy();
    #|    }
    #|  }
    #|
    #|  function cleanupTransport(graceful) {
    #|    const request = state.request;
    #|    state.request = null;
    #|    if (request) {
    #|      try {
    #|        if (typeof request.destroy === 'function') request.destroy();
    #|      } catch (_) {}
    #|      if (typeof request.removeListener === 'function') {
    #|        request.removeListener('upgrade', handleUpgrade);
    #|        request.removeListener('response', handleResponse);
    #|        request.removeListener('error', handleRequestError);
    #|      }
    #|    }
    #|
    #|    const socket = state.socket;
    #|    state.socket = null;
    #|    if (socket) {
    #|      if (graceful) {
    #|        endSocketAfterFlush(socket);
    #|      } else {
    #|        try {
    #|          if (typeof socket.destroy === 'function') socket.destroy();
    #|        } catch (_) {}
    #|      }
    #|      if (typeof socket.removeListener === 'function') {
    #|        socket.removeListener('data', handleSocketData);
    #|        socket.removeListener('error', handleSocketError);
    #|        socket.removeListener('end', handleSocketEnd);
    #|        socket.removeListener('close', handleSocketClose);
    #|      }
    #|    }
    #|  }
    #|
    #|  function finishClose(code, reason, wasClean, graceful) {
    #|    if (state.terminal) return;
    #|    state.terminal = true;
    #|    state.open = false;
    #|    clearHandshakeTimer();
    #|    clearCloseTimer();
    #|    cleanupTransport(graceful === true);
    #|    state.receiveBuffer = Buffer.alloc(0);
    #|    state.fragmented = false;
    #|    state.fragmentParts = [];
    #|    state.fragmentBytes = 0;
    #|    deliver({ type: 'close', code, reason, wasClean });
    #|  }
    #|
    #|  function transportFailed() {
    #|    if (state.terminal) return;
    #|    emitError('connection-failed');
    #|    finishClose(1006, '', false, false);
    #|  }
    #|
    #|  function writeFrame(opcode, payload) {
    #|    const socket = state.socket;
    #|    if (state.terminal || !socket) return false;
    #|    let frame;
    #|    try {
    #|      frame = emoonWsEncodeFrame(opcode, payload);
    #|    } catch (_) {
    #|      transportFailed();
    #|      return false;
    #|    }
    #|    try {
    #|      const __wr = socket.write(frame);
    #|      emoonWsDiag('writeFrame opcode=' + String(opcode) + ' bytes=' + frame.length + ' result=' + String(__wr));
    #|      return __wr !== false;
    #|    } catch (__e) {
    #|      emoonWsDiag('writeFrame threw ' + String(__e && __e.message || __e));
    #|      transportFailed();
    #|      return false;
    #|    }
    #|  }
    #|
    #|  function failWire(kind, closeCode) {
    #|    if (state.terminal) return;
    #|    emitError(kind);
    #|    if (state.open && state.socket && !state.closeSent) {
    #|      state.closeSent = true;
    #|      writeFrame(0x8, emoonWsClosePayload(closeCode, ''));
    #|    }
    #|    finishClose(1006, '', false, true);
    #|  }
    #|
    #|  function validateClosePayload(payload) {
    #|    if (payload.length === 0) return { code: 1005, reason: '' };
    #|    if (payload.length === 1) throw emoonWsRejection('protocol-error');
    #|    const code = payload.readUInt16BE(0);
    #|    if (!emoonWsValidCloseCode(code)) throw emoonWsRejection('protocol-error');
    #|    const reasonBytes = payload.subarray(2);
    #|    if (!emoonWsValidUtf8(reasonBytes)) throw emoonWsRejection('protocol-error');
    #|    return { code, reason: emoonWsDecodeValidUtf8(reasonBytes) };
    #|  }
    #|
    #|  function validateCompleteText(payload) {
    #|    if (!emoonWsValidUtf8(payload)) throw emoonWsRejection('invalid-text');
    #|    return emoonWsDecodeValidUtf8(payload);
    #|  }
    #|
    #|  function handleTextFrame(fin, payload) {
    #|    if (state.fragmented) {
    #|      failWire('protocol-error', 1002);
    #|      return;
    #|    }
    #|    if (payload.length > EMOON_WS_MAX_TEXT_BYTES) {
    #|      failWire('message-too-large', 1009);
    #|      return;
    #|    }
    #|    if (!fin) {
    #|      state.fragmented = true;
    #|      state.fragmentParts = [Buffer.from(payload)];
    #|      state.fragmentBytes = payload.length;
    #|      return;
    #|    }
    #|    let text;
    #|    try {
    #|      text = validateCompleteText(payload);
    #|    } catch (_) {
    #|      failWire('invalid-text', 1007);
    #|      return;
    #|    }
    #|    if (!state.terminal) deliver({ type: 'message', data: text });
    #|  }
    #|
    #|  function handleContinuationFrame(fin, payload) {
    #|    if (!state.fragmented) {
    #|      failWire('protocol-error', 1002);
    #|      return;
    #|    }
    #|    if (state.fragmentBytes + payload.length > EMOON_WS_MAX_TEXT_BYTES) {
    #|      failWire('message-too-large', 1009);
    #|      return;
    #|    }
    #|    state.fragmentParts.push(Buffer.from(payload));
    #|    state.fragmentBytes += payload.length;
    #|    if (!fin) return;
    #|
    #|    const complete = Buffer.concat(state.fragmentParts, state.fragmentBytes);
    #|    state.fragmented = false;
    #|    state.fragmentParts = [];
    #|    state.fragmentBytes = 0;
    #|    let text;
    #|    try {
    #|      text = validateCompleteText(complete);
    #|    } catch (_) {
    #|      failWire('invalid-text', 1007);
    #|      return;
    #|    }
    #|    if (!state.terminal) deliver({ type: 'message', data: text });
    #|  }
    #|
    #|  function handleCloseFrame(payload) {
    #|    let close;
    #|    try {
    #|      close = validateClosePayload(payload);
    #|    } catch (_) {
    #|      failWire('protocol-error', 1002);
    #|      return;
    #|    }
    #|    if (!state.closeSent) {
    #|      state.closeSent = true;
    #|      writeFrame(0x8, Buffer.from(payload));
    #|    }
    #|    finishClose(close.code, close.reason, true, true);
    #|  }
    #|
    #|  function handleFrame(opcode, fin, payload) {
    #|    if (state.terminal) return;
    #|    if (opcode === 0x0) {
    #|      handleContinuationFrame(fin, payload);
    #|    } else if (opcode === 0x1) {
    #|      handleTextFrame(fin, payload);
    #|    } else if (opcode === 0x8) {
    #|      handleCloseFrame(payload);
    #|    } else if (opcode === 0x9) {
    #|      emoonWsDiag('ping received len=' + payload.length);
    #|      const __ok = writeFrame(0xA, payload);
    #|      emoonWsDiag('pong writeFrame=' + String(__ok));
    #|    }
    #|  }
    #|
    #|  function protocolFailure() {
    #|    failWire('protocol-error', 1002);
    #|  }
    #|
    #|  function processFrames() {
    #|    while (!state.terminal) {
    #|      const input = state.receiveBuffer;
    #|      if (input.length < 2) return;
    #|      const first = input[0];
    #|      const second = input[1];
    #|      const fin = (first & 0x80) !== 0;
    #|      const rsv = first & 0x70;
    #|      const opcode = first & 0x0f;
    #|      const masked = (second & 0x80) !== 0;
    #|      const shortLength = second & 0x7f;
    #|      const control = opcode >= 0x8;
    #|
    #|      if (rsv !== 0 || masked) return protocolFailure();
    #|      if (![0x0, 0x1, 0x2, 0x8, 0x9, 0xA].includes(opcode)) return protocolFailure();
    #|      if (control && (!fin || shortLength > 125)) return protocolFailure();
    #|      if (opcode === 0x0 && !state.fragmented) return protocolFailure();
    #|      if ((opcode === 0x1 || opcode === 0x2) && state.fragmented) return protocolFailure();
    #|      if (opcode === 0x2) {
    #|        failWire('unsupported-data', 1003);
    #|        return;
    #|      }
    #|
    #|      let headerLength = 2;
    #|      let payloadLength = shortLength;
    #|      if (shortLength === 126) {
    #|        if (input.length < 4) return;
    #|        payloadLength = input.readUInt16BE(2);
    #|        if (payloadLength < 126) return protocolFailure();
    #|        headerLength += 2;
    #|      } else if (shortLength === 127) {
    #|        if (input.length < 10) return;
    #|        const longLength = input.readBigUInt64BE(2);
    #|        if ((longLength & 0x8000000000000000n) !== 0n) return protocolFailure();
    #|        if (longLength > BigInt(EMOON_WS_MAX_TEXT_BYTES)) {
    #|          failWire('message-too-large', 1009);
    #|          return;
    #|        }
    #|        payloadLength = Number(longLength);
    #|        if (payloadLength <= 0xffff) return protocolFailure();
    #|        headerLength += 8;
    #|      }
    #|
    #|      if (!control) {
    #|        const projectedBytes = opcode === 0x0
    #|          ? state.fragmentBytes + payloadLength
    #|          : payloadLength;
    #|        if (projectedBytes > EMOON_WS_MAX_TEXT_BYTES) {
    #|          failWire('message-too-large', 1009);
    #|          return;
    #|        }
    #|      }
    #|
    #|      const frameLength = headerLength + payloadLength;
    #|      if (input.length < frameLength) return;
    #|      const payload = Buffer.from(input.subarray(headerLength, frameLength));
    #|      state.receiveBuffer = input.length === frameLength
    #|        ? Buffer.alloc(0)
    #|        : Buffer.from(input.subarray(frameLength));
    #|      handleFrame(opcode, fin, payload);
    #|    }
    #|  }
    #|
    #|  function emoonWsDiag(msg) { if (globalThis.__emoonWsDiagEnabled === true) console.error('emoon-ws-client: ' + msg); }
    #|  function handleSocketData(chunk) {
    #|    if (state.terminal || !state.open) { if (globalThis.__emoonWsDiagEnabled === true) emoonWsDiag('data ignored terminal=' + String(state.terminal) + ' open=' + String(state.open)); return; }
    #|    if (globalThis.__emoonWsDiagEnabled === true) emoonWsDiag('recv bytes=' + chunk.length);
    #|    const bytes = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk);
    #|    state.receiveBuffer = state.receiveBuffer.length === 0
    #|      ? bytes
    #|      : Buffer.concat([state.receiveBuffer, bytes]);
    #|    processFrames();
    #|  }
    #|
    #|  function handleSocketError(e) {
    #|    emoonWsDiag('socket error ' + String(e && e.message || e));
    #|    transportFailed();
    #|  }
    #|
    #|  function handleSocketEnd() {
    #|    emoonWsDiag('socket end');
    #|    if (state.terminal) return;
    #|    emitError('connection-failed');
    #|    finishClose(1006, '', false, false);
    #|  }
    #|
    #|  function handleSocketClose() {
    #|    emoonWsDiag('socket close');
    #|    if (state.terminal) return;
    #|    emitError('connection-failed');
    #|    finishClose(1006, '', false, false);
    #|  }
    #|
    #|  function handleUpgrade(response, socket, head) {
    #|    if (state.terminal) return;
    #|    clearHandshakeTimer();
    #|    state.socket = socket;
    #|    let selectedProtocol;
    #|    try {
    #|      selectedProtocol = emoonWsValidateHandshake(response, state.key, state.offeredProtocols);
    #|    } catch (error) {
    #|      emitError(emoonWsKind(error, 'handshake-rejected'));
    #|      finishClose(1006, '', false, false);
    #|      return;
    #|    }
    #|    releaseCompletedRequest();
    #|
    #|    if (socket && typeof socket.on === 'function') {
    #|      socket.on('data', handleSocketData);
    #|      socket.on('error', handleSocketError);
    #|      socket.on('end', handleSocketEnd);
    #|      socket.on('close', handleSocketClose);
    #|      if (typeof socket.setNoDelay === 'function') {
    #|        try { socket.setNoDelay(true); } catch (_) {}
    #|      }
    #|    } else {
    #|      emitError('connection-failed');
    #|      finishClose(1006, '', false, false);
    #|      return;
    #|    }
    #|
    #|    state.open = true;
    #|    emoonWsDiag('upgrade attached socket readable=' + String(socket && socket.readable) + ' writable=' + String(socket && socket.writable));
    #|    deliver({ type: 'open', protocol: selectedProtocol });
    #|    if (!state.terminal && head && head.length > 0) handleSocketData(head);
    #|  }
    #|
    #|  function handleResponse(response) {
    #|    if (state.terminal) return;
    #|    clearHandshakeTimer();
    #|    try {
    #|      if (response && typeof response.destroy === 'function') response.destroy();
    #|      else if (response && typeof response.resume === 'function') response.resume();
    #|    } catch (_) {}
    #|    emitError('handshake-rejected');
    #|    finishClose(1006, '', false, false);
    #|  }
    #|
    #|  function handleRequestError() {
    #|    transportFailed();
    #|  }
    #|
    #|  function normalizeCloseArguments(code, reason) {
    #|    let normalizedCode;
    #|    if (code !== undefined) {
    #|      normalizedCode = Number(code);
    #|      if (!emoonWsValidCloseCode(normalizedCode)) {
    #|        throw new RangeError('emoon websocket close code is invalid');
    #|      }
    #|    }
    #|    const normalizedReason = reason === undefined ? '' : String(reason);
    #|    if (Buffer.byteLength(normalizedReason, 'utf8') > 123) {
    #|      throw new RangeError('emoon websocket close reason is too long');
    #|    }
    #|    return { code: normalizedCode, reason: normalizedReason };
    #|  }
    #|
    #|  function sendText(text) {
    #|    if (typeof text !== 'string') throw new TypeError('emoon websocket send requires a string');
    #|    if (!state.open || state.closeSent || state.terminal) return false;
    #|    if (Buffer.byteLength(text, 'utf8') > EMOON_WS_MAX_TEXT_BYTES) {
    #|      throw new RangeError('emoon websocket text message is too large');
    #|    }
    #|    const payload = Buffer.from(text, 'utf8');
    #|    return writeFrame(0x1, payload);
    #|  }
    #|
    #|  function closeSocket(code, reason) {
    #|    const normalized = normalizeCloseArguments(code, reason);
    #|    if (state.terminal || state.closeSent) return;
    #|    state.closeSent = true;
    #|    if (!state.open || !state.socket) {
    #|      finishClose(1006, '', false, false);
    #|      return;
    #|    }
    #|    writeFrame(0x8, emoonWsClosePayload(normalized.code, normalized.reason));
    #|    if (!state.terminal) armCloseTimer();
    #|  }
    #|
    #|  function destroySocket() {
    #|    if (!state.terminal) finishClose(1006, '', false, false);
    #|  }
    #|
    #|  const api = {
    #|    send(text) { return sendText(text); },
    #|    close(code, reason) { closeSocket(code, reason); },
    #|    destroy() { destroySocket(); },
    #|  };
    #|
    #|  let target;
    #|  let offeredProtocols;
    #|  let extraHeaders;
    #|  try {
    #|    target = emoonWsParseUrl(url);
    #|    offeredProtocols = emoonWsNormalizeProtocols(protocols);
    #|    extraHeaders = emoonWsNormalizeHeaders(headers);
    #|  } catch (error) {
    #|    const kind = emoonWsKind(error, 'invalid-options');
    #|    queueMicrotask(() => {
    #|      if (state.terminal) return;
    #|      emitError(kind);
    #|      finishClose(1006, '', false, false);
    #|    });
    #|    return api;
    #|  }
    #|
    #|  state.offeredProtocols = offeredProtocols;
    #|  try {
    #|    state.key = crypto.randomBytes(16).toString('base64');
    #|  } catch (_) {
    #|    queueMicrotask(() => {
    #|      if (!state.terminal) {
    #|        emitError('connection-failed');
    #|        finishClose(1006, '', false, false);
    #|      }
    #|    });
    #|    return api;
    #|  }
    #|  const requestHeaders = {};
    #|  emoonWsSetRequestHeader(requestHeaders, 'host', target.hostHeader);
    #|  emoonWsSetRequestHeader(requestHeaders, 'upgrade', 'websocket');
    #|  emoonWsSetRequestHeader(requestHeaders, 'connection', 'Upgrade');
    #|  emoonWsSetRequestHeader(requestHeaders, 'sec-websocket-key', state.key);
    #|  emoonWsSetRequestHeader(requestHeaders, 'sec-websocket-version', '13');
    #|  if (offeredProtocols.length > 0) {
    #|    emoonWsSetRequestHeader(requestHeaders, 'sec-websocket-protocol', offeredProtocols.join(', '));
    #|  }
    #|  for (const [name, value] of extraHeaders) emoonWsSetRequestHeader(requestHeaders, name, value);
    #|
    #|  let request;
    #|  try {
    #|    request = http.request({
    #|      protocol: 'http:',
    #|      hostname: target.connectHost,
    #|      port: target.port,
    #|      path: target.path,
    #|      method: 'GET',
    #|      agent: false,
    #|      headers: requestHeaders,
    #|    });
    #|  } catch (_) {
    #|    queueMicrotask(() => {
    #|      if (!state.terminal) {
    #|        emitError('connection-failed');
    #|        finishClose(1006, '', false, false);
    #|      }
    #|    });
    #|    return api;
    #|  }
    #|
    #|  state.request = request;
    #|  if (request && typeof request.on === 'function' && typeof request.end === 'function') {
    #|    request.on('upgrade', handleUpgrade);
    #|    request.on('response', handleResponse);
    #|    request.on('error', handleRequestError);
    #|  } else {
    #|    queueMicrotask(() => {
    #|      if (!state.terminal) {
    #|        emitError('connection-failed');
    #|        finishClose(1006, '', false, false);
    #|      }
    #|    });
    #|    return api;
    #|  }
    #|
    #|  state.handshakeTimer = setTimeout(() => {
    #|    state.handshakeTimer = null;
    #|    if (state.terminal) return;
    #|    emitError('handshake-timeout');
    #|    finishClose(1006, '', false, false);
    #|  }, EMOON_WS_HANDSHAKE_TIMEOUT_MS);
    #|  if (typeof state.handshakeTimer.unref === 'function') state.handshakeTimer.unref();
    #|
    #|  try {
    #|    if (typeof request.end === 'function') request.end();
    #|  } catch (_) {
    #|    transportFailed();
    #|  }
    #|  return api;
    #|}
    #|
  s
}

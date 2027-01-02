///|
let renderer_res_dirty : Map[UInt64, Bool] = {}

///|
/// Dedicated IPC channel for owner-mediated renderer subresource fetches.
/// It is intercepted by Main before application ipcMain handlers.
fn renderer_resource_channel() -> String {
  "emoon:internal:renderer-resource"
}

///|
fn renderer_fetch_body_limit() -> Int {
  16 * 1024
}

///|
fn renderer_fetch_body_base64_limit() -> Int {
  21848
}

///|
fn json_bool(value : Json) -> Bool? {
  match value {
    True => Some(true)
    False => Some(false)
    _ => None
  }
}

///|
fn renderer_body_size(value : Double) -> Int? {
  if value < 0.0 ||
    value > renderer_fetch_body_limit().to_double() ||
    value != value.to_int().to_double() {
    None
  } else {
    Some(value.to_int())
  }
}

///|
fn parse_renderer_header_entries(value : Json) -> Array[(String, String)]? {
  guard value is Array(items) else { return None }
  if items.length() > 32 {
    return None
  }
  let headers : Array[(String, String)] = []
  let mut total = 0
  for item in items {
    match item {
      [String(name), String(text)] => {
        if name == "" || name.length() > 128 || text.length() > 4096 {
          return None
        }
        total = total + name.length() + text.length()
        if total > 8192 {
          return None
        }
        headers.push((name, text))
      }
      _ => return None
    }
  }
  Some(headers)
}

///|
fn renderer_resource_transport_valid(
  kind : String,
  reference : String,
  http_method : String,
  body_base64 : String,
  body_byte_length : Int,
  has_body : Bool,
) -> Bool {
  let reference_limit = if kind == "ws" { 24000 } else { 4096 }
  if reference == "" || reference.length() > reference_limit || http_method == "" ||
    http_method.length() > 32 ||
    body_base64.length() > renderer_fetch_body_base64_limit() {
    return false
  }
  if !has_body && (body_byte_length != 0 || body_base64 != "") {
    return false
  }
  if body_byte_length == 0 && body_base64 != "" {
    return false
  }
  if (http_method == "GET" || http_method == "HEAD") && has_body {
    return false
  }
  if kind == "script" || kind == "ws" {
    http_method == "GET" && !has_body && body_byte_length == 0 && body_base64 == ""
  } else {
    kind == "fetch"
  }
}

///|
fn renderer_resource_checkpoint(win : @electron_v2.ManagedWindow) -> Unit {
  // Drain the heme microtask queue recursively in one checkpoint.
  ignore(win.perform_microtask_checkpoint())
}

///|
fn renderer_resource_reject(
  win : @electron_v2.ManagedWindow,
  resource_id : UInt64,
) -> Unit {
  ignore(
    win.renderer_call_global_str(
      "__emoonSettleRendererResource",
      [resource_id.to_string(), "0", ""],
    ),
  )
  renderer_resource_checkpoint(win)
}

///|
fn renderer_resource_args(
  window_id : UInt64,
  document : UInt64,
  resource_id : UInt64,
  kind : String,
  reference : String,
  http_method : String,
  base_url : String,
  headers : Array[(String, String)],
  body_base64 : String,
  body_byte_length : Int,
  has_body : Bool,
) -> String {
  let header_parts : Array[String] = []
  for pair in headers {
    let (name, value) = pair
    header_parts.push(
      "[" +
      Json::string(name).stringify() +
      "," +
      Json::string(value).stringify() +
      "]",
    )
  }
  let has_body_literal = if has_body { "true" } else { "false" }
  "[{\"id\":" +
  resource_id.to_string() +
  ",\"kind\":" +
  Json::string(kind).stringify() +
  ",\"reference\":" +
  Json::string(reference).stringify() +
  ",\"method\":" +
  Json::string(http_method).stringify() +
  ",\"baseUrl\":" +
  Json::string(base_url).stringify() +
  ",\"headers\":[" +
  header_parts.join(",") +
  "],\"bodyBase64\":" +
  Json::string(body_base64).stringify() +
  ",\"byteLength\":" +
  body_byte_length.to_string() +
  ",\"hasBody\":" +
  has_body_literal +
  ",\"window\":" +
  window_id.to_string() +
  ",\"document\":" +
  Json::string(document.to_string()).stringify() +
  "}]"
}

///|
fn stage_renderer_resource_request(
  win : @electron_v2.ManagedWindow,
  window_id : UInt64,
  document : UInt64,
  resource_id : UInt64,
  kind : String,
  reference : String,
  http_method : String,
  headers : Array[(String, String)],
  body_base64 : String,
  body_byte_length : Int,
  has_body : Bool,
) -> Unit {
  let base_url = win.current_url
  if @env.get_env_var("EMOON_RENDERER_DIAGNOSTICS") == Some("1") {
    println("emoon-resource: kind=" + kind + " ref=" + reference)
  }
  if base_url == "" || base_url.length() > 4096 {
    renderer_resource_reject(win, resource_id)
    return
  }
  let args = renderer_resource_args(
    window_id, document, resource_id, kind, reference, http_method, base_url, headers,
    body_base64, body_byte_length, has_body,
  )
  let request = host_stage_live_invoke(
    window_id.to_int(),
    document,
    renderer_resource_channel(),
    args,
  )
  if request == 0UL {
    renderer_resource_reject(win, resource_id)
  } else {
    win.add_ipc_pending(request, {
      js_id: resource_id,
      document,
      channel: renderer_resource_channel(),
    })
  }
}

///|
/// Drain renderer-owned resource requests and stage them as live internal IPC.
/// The renderer supplies only the reference/kind; the owner supplies the exact
/// committed document base URL and native window/document identity.
fn stage_renderer_resource_outbox(
  rt : @electron_v2.ElectronV2Runtime,
  id : UInt64,
) -> Unit {
  guard rt.windows.get(id) is Some(win) else { return }
  let document = win.ipc_document_token()
  if document == 0UL {
    return
  }
  if win.has_custom_renderer_realm() {
    if renderer_res_dirty.get(id) != Some(true) {
      return
    }
    renderer_res_dirty.set(id, false)
  }
  match win.renderer_call_global_str(
    "__emoonTakeRendererResourceRequests",
    [],
  ) {
    Ok(Some(outbox_json)) =>
      match ipc_parse_json_array(outbox_json) {
        Some(items) =>
          for item in items {
            match item {
              [
                Number(resource_num, ..),
                String(kind),
                String(reference),
                String(http_method),
              ] =>
                match json_u64(resource_num) {
                  Some(resource_id) =>
                    if renderer_resource_transport_valid(
                      kind, reference, http_method, "", 0, false,
                    ) {
                      stage_renderer_resource_request(
                        win, id, document, resource_id, kind, reference, http_method, [],
                        "", 0, false,
                      )
                    } else {
                      renderer_resource_reject(win, resource_id)
                    }
                  None => ()
                }
              [
                Number(resource_num, ..),
                String(kind),
                String(reference),
                String(http_method),
                headers_json,
                String(body_base64),
                Number(body_num, ..),
                has_body_json,
              ] =>
                match json_u64(resource_num) {
                  Some(resource_id) =>
                    match parse_renderer_header_entries(headers_json) {
                      Some(headers) =>
                        match renderer_body_size(body_num) {
                          Some(body_byte_length) =>
                            match json_bool(has_body_json) {
                              Some(has_body) =>
                                if renderer_resource_transport_valid(
                                  kind, reference, http_method, body_base64,
                                  body_byte_length, has_body,
                                ) {
                                  stage_renderer_resource_request(
                                    win, id, document, resource_id, kind, reference,
                                    http_method, headers, body_base64, body_byte_length,
                                    has_body,
                                  )
                                } else {
                                  renderer_resource_reject(win, resource_id)
                                }
                              None => renderer_resource_reject(win, resource_id)
                            }
                          None => renderer_resource_reject(win, resource_id)
                        }
                      None => renderer_resource_reject(win, resource_id)
                    }
                  None => ()
                }
              _ => ()
            }
          }
        None => ()
      }
    _ => ()
  }
}

///|
/// Deliver one internal resource response into the renderer realm. Promise
/// continuations run before the owner serializes the live DOM again.
fn renderer_resource_settle(
  rt : @electron_v2.ElectronV2Runtime,
  id : UInt64,
  resource_id : UInt64,
  success : Bool,
  payload : String,
) -> Unit {
  guard rt.windows.get(id) is Some(win) else { return }
  let ok_flag = if success { "1" } else { "0" }
  ignore(
    win.renderer_call_global_str(
      "__emoonSettleRendererResource",
      [resource_id.to_string(), ok_flag, payload],
    ),
  )
  // The IPC owner publishes after consecutive settlements for this document.
  renderer_resource_checkpoint(win)
}

///|
fn renderer_resources_js() -> String {
  let s =
    #|(() => {
    #|  const g = globalThis;
    #|  if (g.__emoonRendererResourcesInstalled === true) return true;
    #|  if (typeof g.Node !== 'function' || !g.Node.prototype ||
    #|      typeof g.document !== 'object' || !g.document) return false;
    #|  g.__emoonRendererResourcesInstalled = true;
    #|  const document = g.document;
    #|  const outbox = [];
    #|  const notifyResOutbox = typeof g.__emoonResOutboxDirty === 'function'
    #|    ? g.__emoonResOutboxDirty : null;
    #|  delete g.__emoonResOutboxDirty;
    #|  const pending = new Map();
    #|  const started = new WeakSet();
    #|  const bodyLimit = 16 * 1024;
    #|  const headerCountLimit = 32;
    #|  const headerTotalLimit = 8 * 1024;
    #|  const tokenRe = /^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$/;
    #|  let nextId = 1;
    #|
    #|  function enqueue(kind, reference, method, extra, transport) {
    #|    if (outbox.length >= 128) return 0;
    #|    const id = nextId++;
    #|    pending.set(id, Object.assign({ kind }, extra || {}));
    #|    if (transport) {
    #|      outbox.push([
    #|        id, kind, String(reference), String(method), transport.headers,
    #|        transport.bodyBase64, transport.byteLength, transport.hasBody,
    #|      ]);
    #|    } else {
    #|      outbox.push([id, kind, String(reference), String(method)]);
    #|    }
    #|    if (notifyResOutbox) notifyResOutbox('');
    #|    return id;
    #|  }
    #|
    #|  g.__emoonTakeRendererResourceRequests = () => {
    #|    if (outbox.length === 0) return '[]';
    #|    const json = JSON.stringify(outbox);
    #|    outbox.length = 0;
    #|    return json;
    #|  };
    #|
    #|  function decodeBase64(text) {
    #|    const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    #|    const clean = String(text || '').replace(/\s+/g, '');
    #|    if (clean.length % 4 !== 0) throw Error('Invalid resource body encoding');
    #|    const bytes = [];
    #|    for (let i = 0; i < clean.length; i += 4) {
    #|      const c0 = clean[i];
    #|      const c1 = clean[i + 1];
    #|      const c2 = clean[i + 2];
    #|      const c3 = clean[i + 3];
    #|      const v0 = alphabet.indexOf(c0);
    #|      const v1 = alphabet.indexOf(c1);
    #|      const v2 = c2 === '=' ? 0 : alphabet.indexOf(c2);
    #|      const v3 = c3 === '=' ? 0 : alphabet.indexOf(c3);
    #|      if (v0 < 0 || v1 < 0 || (c2 !== '=' && v2 < 0) || (c3 !== '=' && v3 < 0)) {
    #|        throw Error('Invalid resource body encoding');
    #|      }
    #|      bytes.push((v0 << 2) | (v1 >> 4));
    #|      if (c2 !== '=') bytes.push(((v1 & 15) << 4) | (v2 >> 2));
    #|      if (c3 !== '=') bytes.push(((v2 & 3) << 6) | v3);
    #|    }
    #|    return new Uint8Array(bytes);
    #|  }
    #|
    #|  function decodeUtf8(bytes) {
    #|    let out = '';
    #|    let i = 0;
    #|    while (i < bytes.length) {
    #|      const first = bytes[i];
    #|      if (first < 0x80) {
    #|        out += String.fromCharCode(first);
    #|        i += 1;
    #|        continue;
    #|      }
    #|      let needed = 0;
    #|      let code = 0;
    #|      let minimum = 0;
    #|      if ((first & 0xe0) === 0xc0) {
    #|        needed = 1; code = first & 0x1f; minimum = 0x80;
    #|      } else if ((first & 0xf0) === 0xe0) {
    #|        needed = 2; code = first & 0x0f; minimum = 0x800;
    #|      } else if ((first & 0xf8) === 0xf0) {
    #|        needed = 3; code = first & 0x07; minimum = 0x10000;
    #|      } else {
    #|        out += '\ufffd'; i += 1; continue;
    #|      }
    #|      if (i + needed >= bytes.length) {
    #|        out += '\ufffd'; i += 1; continue;
    #|      }
    #|      let valid = true;
    #|      for (let j = 1; j <= needed; j++) {
    #|        const part = bytes[i + j];
    #|        if ((part & 0xc0) !== 0x80) { valid = false; break; }
    #|        code = (code << 6) | (part & 0x3f);
    #|      }
    #|      if (!valid || code < minimum || code > 0x10ffff ||
    #|          (code >= 0xd800 && code <= 0xdfff)) {
    #|        out += '\ufffd'; i += 1; continue;
    #|      }
    #|      out += String.fromCodePoint(code);
    #|      i += needed + 1;
    #|    }
    #|    return out;
    #|  }
    #|
    #|  function encodeUtf8(text) {
    #|    const source = String(text);
    #|    const bytes = [];
    #|    for (let i = 0; i < source.length; i++) {
    #|      let code = source.charCodeAt(i);
    #|      if (code >= 0xd800 && code <= 0xdbff && i + 1 < source.length) {
    #|        const next = source.charCodeAt(i + 1);
    #|        if (next >= 0xdc00 && next <= 0xdfff) {
    #|          code = 0x10000 + ((code - 0xd800) << 10) + (next - 0xdc00);
    #|          i += 1;
    #|        } else {
    #|          code = 0xfffd;
    #|        }
    #|      } else if (code >= 0xd800 && code <= 0xdfff) {
    #|        code = 0xfffd;
    #|      }
    #|      if (code < 0x80) bytes.push(code);
    #|      else if (code < 0x800) {
    #|        bytes.push(0xc0 | (code >> 6), 0x80 | (code & 0x3f));
    #|      } else if (code < 0x10000) {
    #|        bytes.push(0xe0 | (code >> 12), 0x80 | ((code >> 6) & 0x3f), 0x80 | (code & 0x3f));
    #|      } else {
    #|        bytes.push(
    #|          0xf0 | (code >> 18), 0x80 | ((code >> 12) & 0x3f),
    #|          0x80 | ((code >> 6) & 0x3f), 0x80 | (code & 0x3f),
    #|        );
    #|      }
    #|    }
    #|    return new Uint8Array(bytes);
    #|  }
    #|
    #|  function encodeBase64(bytes) {
    #|    const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    #|    let out = '';
    #|    for (let i = 0; i < bytes.length; i += 3) {
    #|      const a = bytes[i];
    #|      const hasB = i + 1 < bytes.length;
    #|      const hasC = i + 2 < bytes.length;
    #|      const b = hasB ? bytes[i + 1] : 0;
    #|      const c = hasC ? bytes[i + 2] : 0;
    #|      out += alphabet[a >> 2];
    #|      out += alphabet[((a & 3) << 4) | (b >> 4)];
    #|      out += hasB ? alphabet[((b & 15) << 2) | (c >> 6)] : '=';
    #|      out += hasC ? alphabet[c & 63] : '=';
    #|    }
    #|    return out;
    #|  }
    #|
    #|  function forbiddenRequestHeader(name) {
    #|    const key = String(name).toLowerCase();
    #|    return key === 'accept-charset' || key === 'accept-encoding' ||
    #|      key === 'access-control-request-headers' || key === 'access-control-request-method' ||
    #|      key === 'connection' || key === 'content-length' || key === 'cookie' ||
    #|      key === 'cookie2' || key === 'date' || key === 'dnt' || key === 'expect' ||
    #|      key === 'host' || key === 'keep-alive' || key === 'origin' || key === 'referer' ||
    #|      key === 'te' || key === 'trailer' || key === 'transfer-encoding' ||
    #|      key === 'upgrade' || key === 'via' || key.indexOf('proxy-') === 0 ||
    #|      key.indexOf('sec-') === 0;
    #|  }
    #|
    #|  function appendHeader(pairs, name, value) {
    #|    const key = String(name).toLowerCase();
    #|    if (!tokenRe.test(key) || key.length > 128 || forbiddenRequestHeader(key)) {
    #|      throw TypeError('Forbidden or invalid fetch header');
    #|    }
    #|    const text = String(value).replace(/^[\t ]+|[\t ]+$/g, '');
    #|    if (text.length > 4096) throw TypeError('Fetch header value is too large');
    #|    for (let i = 0; i < text.length; i++) {
    #|      const code = text.charCodeAt(i);
    #|      if ((code < 32 && code !== 9) || code === 127) {
    #|        throw TypeError('Invalid fetch header value');
    #|      }
    #|    }
    #|    pairs.push([key, text]);
    #|  }
    #|
    #|  function appendHeaderInput(pairs, input) {
    #|    if (input === undefined || input === null) return;
    #|    if (!Array.isArray(input) && typeof input.forEach === 'function') {
    #|      input.forEach((value, name) => appendHeader(pairs, name, value));
    #|      return;
    #|    }
    #|    if (Array.isArray(input)) {
    #|      for (const pair of input) {
    #|        if (!pair || pair.length !== 2) throw TypeError('Invalid fetch headers');
    #|        appendHeader(pairs, pair[0], pair[1]);
    #|      }
    #|      return;
    #|    }
    #|    if (typeof input === 'object') {
    #|      for (const key of Object.keys(input)) appendHeader(pairs, key, input[key]);
    #|      return;
    #|    }
    #|    throw TypeError('Invalid fetch headers');
    #|  }
    #|
    #|  function collectHeaders(input, init) {
    #|    const pairs = [];
    #|    if (input && typeof input === 'object' && input.headers !== undefined) {
    #|      appendHeaderInput(pairs, input.headers);
    #|    }
    #|    if (init && typeof init === 'object' && init.headers !== undefined) {
    #|      appendHeaderInput(pairs, init.headers);
    #|    }
    #|    if (pairs.length > headerCountLimit) throw TypeError('Too many fetch headers');
    #|    let total = 0;
    #|    for (const pair of pairs) total += pair[0].length + pair[1].length;
    #|    if (total > headerTotalLimit) throw TypeError('Fetch headers are too large');
    #|    return pairs;
    #|  }
    #|
    #|  function normalizeMethod(value) {
    #|    const method = String(value).toUpperCase();
    #|    if (!method || method.length > 32 || !tokenRe.test(method) ||
    #|        method === 'CONNECT' || method === 'TRACE' || method === 'TRACK') {
    #|      throw TypeError('Invalid fetch method');
    #|    }
    #|    return method;
    #|  }
    #|
    #|  function requestBody(input, init) {
    #|    let body;
    #|    if (input && typeof input === 'object' && 'body' in input) body = input.body;
    #|    if (init && typeof init === 'object' && 'body' in init) body = init.body;
    #|    if (body === undefined || body === null) {
    #|      return { bodyBase64: '', byteLength: 0, hasBody: false };
    #|    }
    #|    let bytes = null;
    #|    if (typeof body === 'string') {
    #|      bytes = encodeUtf8(body);
    #|    } else if (typeof ArrayBuffer === 'function' && body instanceof ArrayBuffer) {
    #|      bytes = new Uint8Array(body);
    #|    } else if (typeof ArrayBuffer === 'function' && ArrayBuffer.isView && ArrayBuffer.isView(body)) {
    #|      bytes = new Uint8Array(body.buffer, body.byteOffset, body.byteLength);
    #|    } else {
    #|      throw TypeError('Unsupported fetch body');
    #|    }
    #|    if (bytes.length > bodyLimit) throw TypeError('Renderer fetch body is too large');
    #|    return { bodyBase64: encodeBase64(bytes), byteLength: bytes.length, hasBody: true };
    #|  }
    #|
    #|  function makeHeaders(input) {
    #|    const values = new Map();
    #|    if (input && typeof input === 'object') {
    #|      for (const key of Object.keys(input)) {
    #|        values.set(String(key).toLowerCase(), String(input[key]));
    #|      }
    #|    }
    #|    const api = {
    #|      get(name) { const value = values.get(String(name).toLowerCase()); return value === undefined ? null : value; },
    #|      has(name) { return values.has(String(name).toLowerCase()); },
    #|      forEach(fn) { values.forEach((value, key) => fn(value, key, api)); },
    #|      entries: function* entries() { yield* values.entries(); },
    #|      keys: function* keys() { yield* values.keys(); },
    #|      values: function* valuesIterator() { yield* values.values(); },
    #|    };
    #|    return api;
    #|  }
    #|
    #|  function forbiddenResponseHeader(name) {
    #|    const key = String(name).toLowerCase();
    #|    return key === 'set-cookie' || key === 'set-cookie2' || key === 'connection' ||
    #|      key === 'keep-alive' || key === 'proxy-authenticate' || key === 'proxy-authorization' ||
    #|      key === 'te' || key === 'trailer' || key === 'transfer-encoding' ||
    #|      key === 'upgrade' || key === 'content-length' || key === 'content-encoding';
    #|  }
    #|
    #|  function exposedResponseHeaders(input) {
    #|    const out = Object.create(null);
    #|    if (input && typeof input === 'object') {
    #|      for (const key of Object.keys(input)) {
    #|        if (!forbiddenResponseHeader(key)) out[String(key).toLowerCase()] = String(input[key]);
    #|      }
    #|    }
    #|    return out;
    #|  }
    #|
    #|  function responseBytes(payload) {
    #|    const bytes = decodeBase64(payload && payload.bodyBase64);
    #|    const expected = Number(payload && payload.byteLength);
    #|    if (Number.isSafeInteger(expected) && expected !== bytes.length) {
    #|      throw Error('Invalid renderer resource body');
    #|    }
    #|    return bytes;
    #|  }
    #|
    #|  function makeResponse(payload) {
    #|    const bytes = responseBytes(payload);
    #|    const status = Number(payload.status);
    #|    let used = false;
    #|    function consume(kind) {
    #|      if (used) return Promise.reject(TypeError('Body has already been consumed'));
    #|      used = true;
    #|      if (kind === 'arrayBuffer') {
    #|        return Promise.resolve(bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength));
    #|      }
    #|      const text = decodeUtf8(bytes);
    #|      if (kind === 'json') return Promise.resolve(JSON.parse(text));
    #|      return Promise.resolve(text);
    #|    }
    #|    const headers = makeHeaders(exposedResponseHeaders(payload.headers));
    #|    return {
    #|      url: String(payload.url || ''),
    #|      status,
    #|      statusText: String(payload.statusText || ''),
    #|      ok: status >= 200 && status < 300,
    #|      redirected: false,
    #|      type: 'basic',
    #|      headers,
    #|      arrayBuffer() { return consume('arrayBuffer'); },
    #|      text() { return consume('text'); },
    #|      json() { return consume('json'); },
    #|      clone() { return makeResponse(payload); },
    #|      get bodyUsed() { return used; },
    #|    };
    #|  }
    #|
    #|  function fireScriptEvent(node, type) {
    #|    if (!node) return;
    #|    let event;
    #|    try {
    #|      event = new g.Event(type, { bubbles: false, cancelable: false });
    #|    } catch {
    #|      event = { type, target: node };
    #|    }
    #|    try {
    #|      const handler = node['on' + type];
    #|      if (typeof handler === 'function') handler.call(node, event);
    #|    } catch {}
    #|    try {
    #|      if (typeof node.dispatchEvent === 'function') node.dispatchEvent(event);
    #|    } catch {}
    #|  }
    #|
    #|  function failEntry(entry) {
    #|    if (entry.kind !== 'script') {
    #|      entry.reject(Error('Renderer resource request failed'));
    #|    } else {
    #|      fireScriptEvent(entry.node, 'error');
    #|    }
    #|  }
    #|
    #|  function finishFetch(entry, payload) {
    #|    try {
    #|      entry.resolve(makeResponse(payload));
    #|    } catch (error) {
    #|      entry.reject(error);
    #|    }
    #|  }
    #|
    #|  function finishScript(entry, payload) {
    #|    const node = entry.node;
    #|    const status = payload && Number(payload.status);
    #|    if (!payload || !Number.isInteger(status) || status < 200 || status >= 300) {
    #|      fireScriptEvent(node, 'error');
    #|      return;
    #|    }
    #|    try {
    #|      const source = decodeUtf8(responseBytes(payload));
    #|      const url = String(payload.url || '');
    #|      (0, eval)(source + '\n//# sourceURL=' + url);
    #|      fireScriptEvent(node, 'load');
    #|    } catch {
    #|      fireScriptEvent(node, 'error');
    #|    }
    #|  }
    #|
    #|  g.__emoonSettleRendererResource = (id, success, payloadJson) => {
    #|    const key = Number(id);
    #|    const entry = pending.get(key);
    #|    if (!entry) return false;
    #|    pending.delete(key);
    #|    const ok = success === true || success === 1 || success === '1' || success === 'true';
    #|    if (!ok) {
    #|      failEntry(entry);
    #|      return true;
    #|    }
    #|    let payload;
    #|    try {
    #|      payload = JSON.parse(String(payloadJson));
    #|    } catch (error) {
    #|      if (entry.kind !== 'script') entry.reject(error);
    #|      else fireScriptEvent(entry.node, 'error');
    #|      return true;
    #|    }
    #|    if (entry.kind === 'ws') entry.resolve(payload);
    #|    else if (entry.kind === 'fetch') finishFetch(entry, payload);
    #|    else finishScript(entry, payload);
    #|    return true;
    #|  };
    #|
    #|  function inputReference(input) {
    #|    if (typeof input === 'string') return input;
    #|    if (input && typeof input.url === 'string') return input.url;
    #|    throw TypeError('Unsupported fetch input');
    #|  }
    #|
    #|  function rendererFetch(input, init) {
    #|    let reference;
    #|    let method;
    #|    let headers;
    #|    let body;
    #|    try {
    #|      reference = inputReference(input);
    #|      if (!reference || reference.length > 4096) throw TypeError('Invalid fetch URL');
    #|      let methodValue = 'GET';
    #|      if (input && typeof input === 'object' && input.method !== undefined) methodValue = input.method;
    #|      if (init && typeof init === 'object' && init.method !== undefined) methodValue = init.method;
    #|      method = normalizeMethod(methodValue);
    #|      headers = collectHeaders(input, init);
    #|      body = requestBody(input, init);
    #|      if ((method === 'GET' || method === 'HEAD') && body.hasBody) {
    #|        throw TypeError('Fetch body is not allowed for GET or HEAD');
    #|      }
    #|    } catch (error) {
    #|      return Promise.reject(error);
    #|    }
    #|    return new Promise((resolve, reject) => {
    #|      const id = enqueue('fetch', reference, method, { resolve, reject }, {
    #|        headers,
    #|        bodyBase64: body.bodyBase64,
    #|        byteLength: body.byteLength,
    #|        hasBody: body.hasBody,
    #|      });
    #|      if (id === 0) reject(Error('Renderer resource queue is full'));
    #|    });
    #|  }
    #|
    #|  g.fetch = function fetch(input, init) {
    #|    return rendererFetch(input, init);
    #|  };
    #|
    #|  function isConnected(node) {
    #|    let current = node;
    #|    while (current && current.parentNode) current = current.parentNode;
    #|    return current === document;
    #|  }
    #|
    #|  function scriptReference(node) {
    #|    if (typeof node.src === 'string' && node.src !== '') return node.src;
    #|    if (typeof node.getAttribute === 'function') return node.getAttribute('src') || '';
    #|    return '';
    #|  }
    #|
    #|  function scriptType(node) {
    #|    const property = typeof node.type === 'string' ? node.type : '';
    #|    const attribute = typeof node.getAttribute === 'function' ? node.getAttribute('type') || '' : '';
    #|    return String(property || attribute).trim().toLowerCase();
    #|  }
    #|
    #|  function classicScriptType(type) {
    #|    return type === '' || type === 'text/javascript' || type === 'application/javascript' ||
    #|      type === 'text/ecmascript' || type === 'application/ecmascript';
    #|  }
    #|
    #|  function maybeStartScript(node) {
    #|    if (node._emoonEvaluated || started.has(node) || !isConnected(node)) return;
    #|    const reference = scriptReference(node);
    #|    if (!reference) {
    #|      const source = node.text || node.textContent;
    #|      if (!source || !classicScriptType(scriptType(node))) return;
    #|      started.add(node);
    #|      const previous = document.currentScript;
    #|      try {
    #|        document.currentScript = node;
    #|        (0, eval)(source);
    #|      } finally { document.currentScript = previous; }
    #|      return;
    #|    }
    #|    started.add(node);
    #|    const type = scriptType(node);
    #|    if (type === 'module') {
    #|      Promise.resolve().then(() => fireScriptEvent(node, 'error'));
    #|      return;
    #|    }
    #|    if (!classicScriptType(type)) return;
    #|    const id = enqueue('script', reference, 'GET', { node });
    #|    if (id === 0) fireScriptEvent(node, 'error');
    #|  }
    #|
    #|  function scanInserted(node) {
    #|    if (!node || typeof node !== 'object') return;
    #|    if (node.nodeType === 1 && node.localName === 'script') maybeStartScript(node);
    #|    if (node.childNodes && typeof node.childNodes.length === 'number') {
    #|      for (const child of node.childNodes.slice()) scanInserted(child);
    #|    }
    #|  }
    #|
    #|  function markExisting(node) {
    #|    if (!node || typeof node !== 'object') return;
    #|    if (node.nodeType === 1 && node.localName === 'script') started.add(node);
    #|    if (node.childNodes && typeof node.childNodes.length === 'number') {
    #|      for (const child of node.childNodes.slice()) markExisting(child);
    #|    }
    #|  }
    #|  markExisting(document);
    #|
    #|  const prototype = g.Node.prototype;
    #|  const originalAppendChild = prototype.appendChild;
    #|  const originalInsertBefore = prototype.insertBefore;
    #|  if (typeof originalAppendChild === 'function') {
    #|    prototype.appendChild = function appendChild(child) {
    #|      const result = originalAppendChild.call(this, child);
    #|      scanInserted(child);
    #|      return result;
    #|    };
    #|  }
    #|  if (typeof originalInsertBefore === 'function') {
    #|    prototype.insertBefore = function insertBefore(child, reference) {
    #|      const result = originalInsertBefore.call(this, child, reference);
    #|      scanInserted(child);
    #|      return result;
    #|    };
    #|  }
    #|  // Limited hierarchical URL subset adapted from electron/page_dom.mbt (9e11f1b).
    #|  // Main independently validates destinations; never use this parser for access control.
    #|  if (typeof globalThis.URL !== "function") {
    #|    class EmoonURLSearchParams {
    #|      constructor(init) {
    #|        this._map = Object.create(null);
    #|        const raw = String(init || '').replace(/^\?/, '');
    #|        if (raw) {
    #|          for (const pair of raw.split('&')) {
    #|            if (!pair) continue;
    #|            const eq = pair.indexOf('=');
    #|            if (eq === -1) this._map[decodeURIComponent(pair)] = '';
    #|            else this._map[decodeURIComponent(pair.slice(0, eq))] = decodeURIComponent(pair.slice(eq + 1));
    #|          }
    #|        }
    #|      }
    #|      get(k) { return k in this._map ? this._map[k] : null; }
    #|      set(k, v) { this._map[String(k)] = String(v); }
    #|      has(k) { return String(k) in this._map; }
    #|      delete(k) { delete this._map[String(k)]; }
    #|      toString() {
    #|        return Object.keys(this._map).map(k => encodeURIComponent(k) + '=' + encodeURIComponent(this._map[k])).join('&');
    #|      }
    #|    }
    #|    class EmoonURL {
    #|      constructor(raw, base) {
    #|        let s = String(raw);
    #|        if (base && !/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(s)) {
    #|          const b = String(base).replace(/^([a-zA-Z][a-zA-Z0-9+.-]*:\/\/[^/?#]+)$/, '$1/').replace(/\/[^/]*$/, '/');
    #|          s = s.startsWith('/') ? (b.match(/^[a-zA-Z][a-zA-Z0-9+.-]*:\/\/[^/]+/)?.[0] || '') + s : b + s;
    #|        }
    #|        const m = s.match(/^([a-zA-Z][a-zA-Z0-9+.-]*:)\/\/([^/?#]*)([^?#]*)(\?[^#]*)?(#.*)?$/);
    #|        this.protocol = m ? m[1] : 'https:';
    #|        this.host = m ? m[2] : '';
    #|        const hp = this.host.split(':');
    #|        this.hostname = hp[0] || '';
    #|        this.port = hp[1] || '';
    #|        this.pathname = (m && m[3]) ? m[3] : '/';
    #|        this.search = (m && m[4]) ? m[4] : '';
    #|        this.hash = (m && m[5]) ? m[5] : '';
    #|        this.origin = this.protocol + '//' + this.host;
    #|        this.searchParams = new EmoonURLSearchParams(this.search);
    #|      }
    #|      get href() { return this.protocol + '//' + this.host + this.pathname + this.search + this.hash; }
    #|      toString() { return this.href; }
    #|    }
    #|    globalThis.URLSearchParams = EmoonURLSearchParams;
    #|    globalThis.URL = EmoonURL;
    #|  }
    #|  if (typeof globalThis.URL === 'function') {
    #|    const objectUrls = new Map();
    #|    let nextObjectUrlId = 1;
    #|    if (typeof globalThis.URL.createObjectURL !== 'function') {
    #|      globalThis.URL.createObjectURL = (obj) => {
    #|        const url = 'blob:emoon/' + (nextObjectUrlId++);
    #|        objectUrls.set(url, obj);
    #|        return url;
    #|      };
    #|    }
    #|    if (typeof globalThis.URL.revokeObjectURL !== 'function') {
    #|      globalThis.URL.revokeObjectURL = (url) => { objectUrls.delete(String(url)); };
    #|    }
    #|  }
    #|  const getWsClientJs = typeof g.__emoonGetWsClientJs === 'function'
    #|    ? g.__emoonGetWsClientJs : null;
    #|  delete g.__emoonGetWsClientJs;
    #|  if (typeof g.WebSocket !== 'function' && getWsClientJs) {
    #|    const wsRequest = command => new Promise((resolve, reject) => {
    #|      if (!enqueue('ws', JSON.stringify(command), 'GET', {resolve, reject})) reject(Error('Socket queue full'));
    #|    });
    #|    Object.defineProperty(g, 'WebSocket', {
    #|      configurable: true,
    #|      enumerable: false,
    #|      get() {
    #|        delete g.WebSocket;
    #|        const installSocketClient = (0, eval)('(' + getWsClientJs('') + ')');
    #|        if (typeof installSocketClient === 'function') installSocketClient(g, wsRequest);
    #|        return g.WebSocket;
    #|      },
    #|      set(v) {
    #|        Object.defineProperty(g, 'WebSocket', {
    #|          value: v, writable: true, enumerable: true, configurable: true,
    #|        });
    #|      },
    #|    });
    #|  }
    #|  return true;
    #|})();
    #|
  s
}

///|
let renderer_resources_stub_cache : Ref[String?] = { val: None }

///|
let renderer_resources_full_cache : Ref[String?] = { val: None }

///|
fn renderer_resources_stub_js() -> String {
  match renderer_resources_stub_cache.val {
    Some(cached) => cached
    None => {
      let s =
        #|(() => {
        #|  const g = globalThis;
        #|  if (g.__emoonRendererResourcesInstalled === true) return true;
        #|  if (typeof g.Node !== 'function' || !g.Node.prototype ||
        #|      typeof g.document !== 'object' || !g.document) return false;
        #|  g.__emoonRendererResourcesInstalled = true;
        #|  const document = g.document;
        #|  const notifyResOutbox = typeof g.__emoonResOutboxDirty === 'function'
        #|    ? g.__emoonResOutboxDirty : null;
        #|  delete g.__emoonResOutboxDirty;
        #|  const getWsClientJs = typeof g.__emoonGetWsClientJs === 'function'
        #|    ? g.__emoonGetWsClientJs : null;
        #|  delete g.__emoonGetWsClientJs;
        #|  const getFullJs = typeof g.__emoonGetRendererResourcesFullJs === 'function'
        #|    ? g.__emoonGetRendererResourcesFullJs : null;
        #|  delete g.__emoonGetRendererResourcesFullJs;
        #|  let fullApi = null;
        #|  function ensureFull() {
        #|    if (fullApi) return fullApi;
        #|    if (!getFullJs) throw Error('Renderer resource engine unavailable');
        #|    const factory = (0, eval)('(' + getFullJs('') + ')');
        #|    fullApi = factory(g, notifyResOutbox);
        #|    return fullApi;
        #|  }
        #|  g.__emoonTakeRendererResourceRequests = () => fullApi ? fullApi.take() : '[]';
        #|  g.__emoonSettleRendererResource = (id, ok, payload) =>
        #|    fullApi ? fullApi.settle(id, ok, payload) : false;
        #|  g.fetch = function fetch(input, init) {
        #|    return ensureFull().fetch(input, init);
        #|  };
        #|  function markExisting(node) {
        #|    if (!node || typeof node !== 'object') return;
        #|    if (node.nodeType === 1 && node.localName === 'script') node._emoonEvaluated = true;
        #|    const kids = node.childNodes;
        #|    if (kids && kids.length > 0) {
        #|      for (let i = 0; i < kids.length; i++) markExisting(kids[i]);
        #|    }
        #|  }
        #|  markExisting(document);
        #|  function hasPendingScript(node) {
        #|    if (!node || typeof node !== 'object') return false;
        #|    if (node.nodeType === 1 && node.localName === 'script') return !node._emoonEvaluated;
        #|    const kids = node.childNodes;
        #|    if (kids && kids.length > 0) {
        #|      for (let i = 0; i < kids.length; i++) if (hasPendingScript(kids[i])) return true;
        #|    }
        #|    return false;
        #|  }
        #|  const prototype = g.Node.prototype;
        #|  const originalAppendChild = prototype.appendChild;
        #|  const originalInsertBefore = prototype.insertBefore;
        #|  if (typeof originalAppendChild === 'function') {
        #|    prototype.appendChild = function appendChild(child) {
        #|      const result = originalAppendChild.call(this, child);
        #|      if (fullApi) fullApi.scanInserted(child);
        #|      else if (hasPendingScript(child)) ensureFull().scanInserted(child);
        #|      return result;
        #|    };
        #|  }
        #|  if (typeof originalInsertBefore === 'function') {
        #|    prototype.insertBefore = function insertBefore(child, reference) {
        #|      const result = originalInsertBefore.call(this, child, reference);
        #|      if (fullApi) fullApi.scanInserted(child);
        #|      else if (hasPendingScript(child)) ensureFull().scanInserted(child);
        #|      return result;
        #|    };
        #|  }
        #|  function installUrlPolyfill() {
        #|    if (typeof g.URLSearchParams !== 'function') {
        #|      class EmoonURLSearchParams {
        #|        constructor(init) {
        #|          this._map = Object.create(null);
        #|          const raw = String(init || '').replace(/^\?/, '');
        #|          if (raw) {
        #|            for (const pair of raw.split('&')) {
        #|              if (!pair) continue;
        #|              const eq = pair.indexOf('=');
        #|              if (eq === -1) this._map[decodeURIComponent(pair)] = '';
        #|              else this._map[decodeURIComponent(pair.slice(0, eq))] = decodeURIComponent(pair.slice(eq + 1));
        #|            }
        #|          }
        #|        }
        #|        get(k) { return k in this._map ? this._map[k] : null; }
        #|        set(k, v) { this._map[String(k)] = String(v); }
        #|        has(k) { return String(k) in this._map; }
        #|        delete(k) { delete this._map[String(k)]; }
        #|        toString() {
        #|          return Object.keys(this._map).map(k => encodeURIComponent(k) + '=' + encodeURIComponent(this._map[k])).join('&');
        #|        }
        #|      }
        #|      g.URLSearchParams = EmoonURLSearchParams;
        #|    }
        #|    if (typeof g.URL !== 'function') {
        #|      class EmoonURL {
        #|        constructor(raw, base) {
        #|          let s = String(raw);
        #|          if (base && !/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(s)) {
        #|            const b = String(base).replace(/^([a-zA-Z][a-zA-Z0-9+.-]*:\/\/[^/?#]+)$/, '$1/').replace(/\/[^/]*$/, '/');
        #|            s = s.startsWith('/') ? (b.match(/^[a-zA-Z][a-zA-Z0-9+.-]*:\/\/[^/]+/)?.[0] || '') + s : b + s;
        #|          }
        #|          const m = s.match(/^([a-zA-Z][a-zA-Z0-9+.-]*:)\/\/([^/?#]*)([^?#]*)(\?[^#]*)?(#.*)?$/);
        #|          this.protocol = m ? m[1] : 'https:';
        #|          this.host = m ? m[2] : '';
        #|          const hp = this.host.split(':');
        #|          this.hostname = hp[0] || '';
        #|          this.port = hp[1] || '';
        #|          this.pathname = (m && m[3]) ? m[3] : '/';
        #|          this.search = (m && m[4]) ? m[4] : '';
        #|          this.hash = (m && m[5]) ? m[5] : '';
        #|          this.origin = this.protocol + '//' + this.host;
        #|          this.searchParams = new g.URLSearchParams(this.search);
        #|        }
        #|        get href() { return this.protocol + '//' + this.host + this.pathname + this.search + this.hash; }
        #|        toString() { return this.href; }
        #|      }
        #|      g.URL = EmoonURL;
        #|    }
        #|    const objectUrls = new Map();
        #|    let nextObjectUrlId = 1;
        #|    if (typeof g.URL.createObjectURL !== 'function') {
        #|      g.URL.createObjectURL = (obj) => {
        #|        const url = 'blob:emoon/' + (nextObjectUrlId++);
        #|        objectUrls.set(url, obj);
        #|        return url;
        #|      };
        #|    }
        #|    if (typeof g.URL.revokeObjectURL !== 'function') {
        #|      g.URL.revokeObjectURL = (url) => { objectUrls.delete(String(url)); };
        #|    }
        #|  }
        #|  if (!('URL' in g)) {
        #|    Object.defineProperty(g, 'URL', {
        #|      configurable: true,
        #|      enumerable: false,
        #|      get() { delete g.URL; delete g.URLSearchParams; installUrlPolyfill(); return g.URL; },
        #|      set(v) { Object.defineProperty(g, 'URL', { value: v, writable: true, enumerable: true, configurable: true }); },
        #|    });
        #|  } else if (typeof g.URL === 'function') {
        #|    installUrlPolyfill();
        #|  }
        #|  if (!('URLSearchParams' in g)) {
        #|    Object.defineProperty(g, 'URLSearchParams', {
        #|      configurable: true,
        #|      enumerable: false,
        #|      get() { delete g.URL; delete g.URLSearchParams; installUrlPolyfill(); return g.URLSearchParams; },
        #|      set(v) { Object.defineProperty(g, 'URLSearchParams', { value: v, writable: true, enumerable: true, configurable: true }); },
        #|    });
        #|  }
        #|  if (typeof g.WebSocket !== 'function' && getWsClientJs) {
        #|    const wsRequest = command => new Promise((resolve, reject) => {
        #|      if (!ensureFull().enqueue('ws', JSON.stringify(command), 'GET', { resolve, reject })) {
        #|        reject(Error('Socket queue full'));
        #|      }
        #|    });
        #|    Object.defineProperty(g, 'WebSocket', {
        #|      configurable: true,
        #|      enumerable: false,
        #|      get() {
        #|        delete g.WebSocket;
        #|        const installSocketClient = (0, eval)('(' + getWsClientJs('') + ')');
        #|        if (typeof installSocketClient === 'function') installSocketClient(g, wsRequest);
        #|        return g.WebSocket;
        #|      },
        #|      set(v) {
        #|        Object.defineProperty(g, 'WebSocket', {
        #|          value: v, writable: true, enumerable: true, configurable: true,
        #|        });
        #|      },
        #|    });
        #|  }
        #|  return true;
        #|})();
      let compacted = @heme_renderer.compact_js_source(s)
      renderer_resources_stub_cache.val = Some(compacted)
      compacted
    }
  }
}

///|
fn renderer_resources_full_factory_js() -> String {
  match renderer_resources_full_cache.val {
    Some(cached) => cached
    None => {
      let s =
        #|function __emoonInitRendererResourcesFull(g, notifyResOutbox) {
        #|  const document = g.document;
        #|  const outbox = [];
        #|  const pending = new Map();
        #|  const started = new WeakSet();
        #|  const bodyLimit = 16 * 1024;
        #|  const headerCountLimit = 32;
        #|  const headerTotalLimit = 8 * 1024;
        #|  const tokenRe = /^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$/;
        #|  let nextId = 1;
        #|
        #|  function enqueue(kind, reference, method, extra, transport) {
        #|    if (outbox.length >= 128) return 0;
        #|    const id = nextId++;
        #|    pending.set(id, Object.assign({ kind }, extra || {}));
        #|    if (transport) {
        #|      outbox.push([
        #|        id, kind, String(reference), String(method), transport.headers,
        #|        transport.bodyBase64, transport.byteLength, transport.hasBody,
        #|      ]);
        #|    } else {
        #|      outbox.push([id, kind, String(reference), String(method)]);
        #|    }
        #|    if (notifyResOutbox) notifyResOutbox('');
        #|    return id;
        #|  }
        #|
        #|  function take() {
        #|    if (outbox.length === 0) return '[]';
        #|    const json = JSON.stringify(outbox);
        #|    outbox.length = 0;
        #|    return json;
        #|  }
        #|
        #|  function decodeBase64(text) {
        #|    const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
        #|    const clean = String(text || '').replace(/\s+/g, '');
        #|    if (clean.length % 4 !== 0) throw Error('Invalid resource body encoding');
        #|    const bytes = [];
        #|    for (let i = 0; i < clean.length; i += 4) {
        #|      const c0 = clean[i];
        #|      const c1 = clean[i + 1];
        #|      const c2 = clean[i + 2];
        #|      const c3 = clean[i + 3];
        #|      const v0 = alphabet.indexOf(c0);
        #|      const v1 = alphabet.indexOf(c1);
        #|      const v2 = c2 === '=' ? 0 : alphabet.indexOf(c2);
        #|      const v3 = c3 === '=' ? 0 : alphabet.indexOf(c3);
        #|      if (v0 < 0 || v1 < 0 || (c2 !== '=' && v2 < 0) || (c3 !== '=' && v3 < 0)) {
        #|        throw Error('Invalid resource body encoding');
        #|      }
        #|      bytes.push((v0 << 2) | (v1 >> 4));
        #|      if (c2 !== '=') bytes.push(((v1 & 15) << 4) | (v2 >> 2));
        #|      if (c3 !== '=') bytes.push(((v2 & 3) << 6) | v3);
        #|    }
        #|    return new Uint8Array(bytes);
        #|  }
        #|
        #|  function decodeUtf8(bytes) {
        #|    let out = '';
        #|    let i = 0;
        #|    while (i < bytes.length) {
        #|      const first = bytes[i];
        #|      if (first < 0x80) {
        #|        out += String.fromCharCode(first);
        #|        i += 1;
        #|        continue;
        #|      }
        #|      let needed = 0;
        #|      let code = 0;
        #|      let minimum = 0;
        #|      if ((first & 0xe0) === 0xc0) {
        #|        needed = 1; code = first & 0x1f; minimum = 0x80;
        #|      } else if ((first & 0xf0) === 0xe0) {
        #|        needed = 2; code = first & 0x0f; minimum = 0x800;
        #|      } else if ((first & 0xf8) === 0xf0) {
        #|        needed = 3; code = first & 0x07; minimum = 0x10000;
        #|      } else {
        #|        out += '\ufffd'; i += 1; continue;
        #|      }
        #|      if (i + needed >= bytes.length) {
        #|        out += '\ufffd'; i += 1; continue;
        #|      }
        #|      let valid = true;
        #|      for (let j = 1; j <= needed; j++) {
        #|        const part = bytes[i + j];
        #|        if ((part & 0xc0) !== 0x80) { valid = false; break; }
        #|        code = (code << 6) | (part & 0x3f);
        #|      }
        #|      if (!valid || code < minimum || code > 0x10ffff ||
        #|          (code >= 0xd800 && code <= 0xdfff)) {
        #|        out += '\ufffd'; i += 1; continue;
        #|      }
        #|      out += String.fromCodePoint(code);
        #|      i += needed + 1;
        #|    }
        #|    return out;
        #|  }
        #|
        #|  function encodeUtf8(text) {
        #|    const source = String(text);
        #|    const bytes = [];
        #|    for (let i = 0; i < source.length; i++) {
        #|      let code = source.charCodeAt(i);
        #|      if (code >= 0xd800 && code <= 0xdbff && i + 1 < source.length) {
        #|        const next = source.charCodeAt(i + 1);
        #|        if (next >= 0xdc00 && next <= 0xdfff) {
        #|          code = 0x10000 + ((code - 0xd800) << 10) + (next - 0xdc00);
        #|          i += 1;
        #|        } else {
        #|          code = 0xfffd;
        #|        }
        #|      } else if (code >= 0xd800 && code <= 0xdfff) {
        #|        code = 0xfffd;
        #|      }
        #|      if (code < 0x80) bytes.push(code);
        #|      else if (code < 0x800) {
        #|        bytes.push(0xc0 | (code >> 6), 0x80 | (code & 0x3f));
        #|      } else if (code < 0x10000) {
        #|        bytes.push(0xe0 | (code >> 12), 0x80 | ((code >> 6) & 0x3f), 0x80 | (code & 0x3f));
        #|      } else {
        #|        bytes.push(
        #|          0xf0 | (code >> 18), 0x80 | ((code >> 12) & 0x3f),
        #|          0x80 | ((code >> 6) & 0x3f), 0x80 | (code & 0x3f),
        #|        );
        #|      }
        #|    }
        #|    return new Uint8Array(bytes);
        #|  }
        #|
        #|  function encodeBase64(bytes) {
        #|    const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
        #|    let out = '';
        #|    for (let i = 0; i < bytes.length; i += 3) {
        #|      const a = bytes[i];
        #|      const hasB = i + 1 < bytes.length;
        #|      const hasC = i + 2 < bytes.length;
        #|      const b = hasB ? bytes[i + 1] : 0;
        #|      const c = hasC ? bytes[i + 2] : 0;
        #|      out += alphabet[a >> 2];
        #|      out += alphabet[((a & 3) << 4) | (b >> 4)];
        #|      out += hasB ? alphabet[((b & 15) << 2) | (c >> 6)] : '=';
        #|      out += hasC ? alphabet[c & 63] : '=';
        #|    }
        #|    return out;
        #|  }
        #|
        #|  function forbiddenRequestHeader(name) {
        #|    const key = String(name).toLowerCase();
        #|    return key === 'accept-charset' || key === 'accept-encoding' ||
        #|      key === 'access-control-request-headers' || key === 'access-control-request-method' ||
        #|      key === 'connection' || key === 'content-length' || key === 'cookie' ||
        #|      key === 'cookie2' || key === 'date' || key === 'dnt' || key === 'expect' ||
        #|      key === 'host' || key === 'keep-alive' || key === 'origin' || key === 'referer' ||
        #|      key === 'te' || key === 'trailer' || key === 'transfer-encoding' ||
        #|      key === 'upgrade' || key === 'via' || key.indexOf('proxy-') === 0 ||
        #|      key.indexOf('sec-') === 0;
        #|  }
        #|
        #|  function appendHeader(pairs, name, value) {
        #|    const key = String(name).toLowerCase();
        #|    if (!tokenRe.test(key) || key.length > 128 || forbiddenRequestHeader(key)) {
        #|      throw TypeError('Forbidden or invalid fetch header');
        #|    }
        #|    const text = String(value).replace(/^[\t ]+|[\t ]+$/g, '');
        #|    if (text.length > 4096) throw TypeError('Fetch header value is too large');
        #|    for (let i = 0; i < text.length; i++) {
        #|      const code = text.charCodeAt(i);
        #|      if ((code < 32 && code !== 9) || code === 127) {
        #|        throw TypeError('Invalid fetch header value');
        #|      }
        #|    }
        #|    pairs.push([key, text]);
        #|  }
        #|
        #|  function appendHeaderInput(pairs, input) {
        #|    if (input === undefined || input === null) return;
        #|    if (!Array.isArray(input) && typeof input.forEach === 'function') {
        #|      input.forEach((value, name) => appendHeader(pairs, name, value));
        #|      return;
        #|    }
        #|    if (Array.isArray(input)) {
        #|      for (const pair of input) {
        #|        if (!pair || pair.length !== 2) throw TypeError('Invalid fetch headers');
        #|        appendHeader(pairs, pair[0], pair[1]);
        #|      }
        #|      return;
        #|    }
        #|    if (typeof input === 'object') {
        #|      for (const key of Object.keys(input)) appendHeader(pairs, key, input[key]);
        #|      return;
        #|    }
        #|    throw TypeError('Invalid fetch headers');
        #|  }
        #|
        #|  function collectHeaders(input, init) {
        #|    const pairs = [];
        #|    if (input && typeof input === 'object' && input.headers !== undefined) {
        #|      appendHeaderInput(pairs, input.headers);
        #|    }
        #|    if (init && typeof init === 'object' && init.headers !== undefined) {
        #|      appendHeaderInput(pairs, init.headers);
        #|    }
        #|    if (pairs.length > headerCountLimit) throw TypeError('Too many fetch headers');
        #|    let total = 0;
        #|    for (const pair of pairs) total += pair[0].length + pair[1].length;
        #|    if (total > headerTotalLimit) throw TypeError('Fetch headers are too large');
        #|    return pairs;
        #|  }
        #|
        #|  function normalizeMethod(value) {
        #|    const method = String(value).toUpperCase();
        #|    if (!method || method.length > 32 || !tokenRe.test(method) ||
        #|        method === 'CONNECT' || method === 'TRACE' || method === 'TRACK') {
        #|      throw TypeError('Invalid fetch method');
        #|    }
        #|    return method;
        #|  }
        #|
        #|  function requestBody(input, init) {
        #|    let body;
        #|    if (input && typeof input === 'object' && 'body' in input) body = input.body;
        #|    if (init && typeof init === 'object' && 'body' in init) body = init.body;
        #|    if (body === undefined || body === null) {
        #|      return { bodyBase64: '', byteLength: 0, hasBody: false };
        #|    }
        #|    let bytes = null;
        #|    if (typeof body === 'string') {
        #|      bytes = encodeUtf8(body);
        #|    } else if (typeof ArrayBuffer === 'function' && body instanceof ArrayBuffer) {
        #|      bytes = new Uint8Array(body);
        #|    } else if (typeof ArrayBuffer === 'function' && ArrayBuffer.isView && ArrayBuffer.isView(body)) {
        #|      bytes = new Uint8Array(body.buffer, body.byteOffset, body.byteLength);
        #|    } else {
        #|      throw TypeError('Unsupported fetch body');
        #|    }
        #|    if (bytes.length > bodyLimit) throw TypeError('Renderer fetch body is too large');
        #|    return { bodyBase64: encodeBase64(bytes), byteLength: bytes.length, hasBody: true };
        #|  }
        #|
        #|  function makeHeaders(input) {
        #|    const values = new Map();
        #|    if (input && typeof input === 'object') {
        #|      for (const key of Object.keys(input)) {
        #|        values.set(String(key).toLowerCase(), String(input[key]));
        #|      }
        #|    }
        #|    const api = {
        #|      get(name) { const value = values.get(String(name).toLowerCase()); return value === undefined ? null : value; },
        #|      has(name) { return values.has(String(name).toLowerCase()); },
        #|      forEach(fn) { values.forEach((value, key) => fn(value, key, api)); },
        #|      entries: function* entries() { yield* values.entries(); },
        #|      keys: function* keys() { yield* values.keys(); },
        #|      values: function* valuesIterator() { yield* values.values(); },
        #|    };
        #|    return api;
        #|  }
        #|
        #|  function forbiddenResponseHeader(name) {
        #|    const key = String(name).toLowerCase();
        #|    return key === 'set-cookie' || key === 'set-cookie2' || key === 'connection' ||
        #|      key === 'keep-alive' || key === 'proxy-authenticate' || key === 'proxy-authorization' ||
        #|      key === 'te' || key === 'trailer' || key === 'transfer-encoding' ||
        #|      key === 'upgrade' || key === 'content-length' || key === 'content-encoding';
        #|  }
        #|
        #|  function exposedResponseHeaders(input) {
        #|    const out = Object.create(null);
        #|    if (input && typeof input === 'object') {
        #|      for (const key of Object.keys(input)) {
        #|        if (!forbiddenResponseHeader(key)) out[String(key).toLowerCase()] = String(input[key]);
        #|      }
        #|    }
        #|    return out;
        #|  }
        #|
        #|  function responseBytes(payload) {
        #|    const bytes = decodeBase64(payload && payload.bodyBase64);
        #|    const expected = Number(payload && payload.byteLength);
        #|    if (Number.isSafeInteger(expected) && expected !== bytes.length) {
        #|      throw Error('Invalid renderer resource body');
        #|    }
        #|    return bytes;
        #|  }
        #|
        #|  function makeResponse(payload) {
        #|    const bytes = responseBytes(payload);
        #|    const status = Number(payload.status);
        #|    let used = false;
        #|    function consume(kind) {
        #|      if (used) return Promise.reject(TypeError('Body has already been consumed'));
        #|      used = true;
        #|      if (kind === 'arrayBuffer') {
        #|        return Promise.resolve(bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength));
        #|      }
        #|      const text = decodeUtf8(bytes);
        #|      if (kind === 'json') return Promise.resolve(JSON.parse(text));
        #|      return Promise.resolve(text);
        #|    }
        #|    const headers = makeHeaders(exposedResponseHeaders(payload.headers));
        #|    return {
        #|      url: String(payload.url || ''),
        #|      status,
        #|      statusText: String(payload.statusText || ''),
        #|      ok: status >= 200 && status < 300,
        #|      redirected: false,
        #|      type: 'basic',
        #|      headers,
        #|      arrayBuffer() { return consume('arrayBuffer'); },
        #|      text() { return consume('text'); },
        #|      json() { return consume('json'); },
        #|      clone() { return makeResponse(payload); },
        #|      get bodyUsed() { return used; },
        #|    };
        #|  }
        #|
        #|  function fireScriptEvent(node, type) {
        #|    if (!node) return;
        #|    let event;
        #|    try {
        #|      event = new g.Event(type, { bubbles: false, cancelable: false });
        #|    } catch {
        #|      event = { type, target: node };
        #|    }
        #|    try {
        #|      const handler = node['on' + type];
        #|      if (typeof handler === 'function') handler.call(node, event);
        #|    } catch {}
        #|    try {
        #|      if (typeof node.dispatchEvent === 'function') node.dispatchEvent(event);
        #|    } catch {}
        #|  }
        #|
        #|  function failEntry(entry) {
        #|    if (entry.kind !== 'script') {
        #|      entry.reject(Error('Renderer resource request failed'));
        #|    } else {
        #|      fireScriptEvent(entry.node, 'error');
        #|    }
        #|  }
        #|
        #|  function finishFetch(entry, payload) {
        #|    try {
        #|      entry.resolve(makeResponse(payload));
        #|    } catch (error) {
        #|      entry.reject(error);
        #|    }
        #|  }
        #|
        #|  function finishScript(entry, payload) {
        #|    const node = entry.node;
        #|    const status = payload && Number(payload.status);
        #|    if (!payload || !Number.isInteger(status) || status < 200 || status >= 300) {
        #|      fireScriptEvent(node, 'error');
        #|      return;
        #|    }
        #|    const __ft0 = performance.now();
        #|    let __fbytes = 0, __fsource = 0;
        #|    try {
        #|      const __b64 = payload && typeof payload.bodyBase64 === 'string' ? payload.bodyBase64 : null;
        #|      let __nativeOk = false;
        #|      if (__b64 !== null && typeof g.__emoonRendererDecodeBase64Utf8 === 'function') {
        #|        const __exp = Number(payload && payload.byteLength);
        #|        let __pad = 0;
        #|        if (__b64.length > 0 && __b64.charCodeAt(__b64.length - 1) === 61) __pad++;
        #|        if (__b64.length > 1 && __b64.charCodeAt(__b64.length - 2) === 61) __pad++;
        #|        const __decLen = Math.floor(__b64.length * 3 / 4) - __pad;
        #|        __nativeOk = !Number.isSafeInteger(__exp) || __exp === __decLen;
        #|      }
        #|      let source;
        #|      if (__nativeOk) {
        #|        source = g.__emoonRendererDecodeBase64Utf8(__b64);
        #|      } else {
        #|        const __bytes = responseBytes(payload);
        #|        __fbytes = __bytes.length;
        #|        source = decodeUtf8(__bytes);
        #|      }
        #|      const url = String(payload.url || '');
        #|      const __ft2 = performance.now();
        #|      (0, eval)(source + '\n//# sourceURL=' + url);
        #|      const __ft3 = performance.now();
        #|      if (source.length > 100000 && typeof g.__emoonRendererLog === 'function') g.__emoonRendererLog('resource-script bytes=' + __fbytes + ' chars=' + source.length + ' native=' + __nativeOk + ' decode_ms=' + (__ft2 - __ft0).toFixed(1) + ' eval_ms=' + (__ft3 - __ft2).toFixed(1) + ' url=' + url.slice(0, 70));
        #|      fireScriptEvent(node, 'load');
        #|    } catch {
        #|      if (typeof g.__emoonRendererLog === 'function') g.__emoonRendererLog('resource-script-error bytes=' + __fbytes + ' total_ms=' + (performance.now() - __ft0).toFixed(1));
        #|      fireScriptEvent(node, 'error');
        #|    }
        #|  }
        #|
        #|  function settle(id, success, payloadJson) {
        #|    const __st0 = performance.now();
        #|    const key = Number(id);
        #|    const entry = pending.get(key);
        #|    if (!entry) return false;
        #|    pending.delete(key);
        #|    const ok = success === true || success === 1 || success === '1' || success === 'true';
        #|    if (!ok) {
        #|      failEntry(entry);
        #|      return true;
        #|    }
        #|    let payload;
        #|    try {
        #|      payload = JSON.parse(String(payloadJson));
        #|    } catch (error) {
        #|      if (entry.kind !== 'script') entry.reject(error);
        #|      else fireScriptEvent(entry.node, 'error');
        #|      return true;
        #|    }
        #|    const __st1 = performance.now();
        #|    if (entry.kind === 'ws') entry.resolve(payload);
        #|    else if (entry.kind === 'fetch') finishFetch(entry, payload);
        #|    else finishScript(entry, payload);
        #|    const __st2 = performance.now();
        #|    if (String(payloadJson).length > 100000 && typeof g.__emoonRendererLog === 'function') g.__emoonRendererLog('resource-settle payload_chars=' + String(payloadJson).length + ' json_ms=' + (__st1 - __st0).toFixed(1) + ' dispatch_ms=' + (__st2 - __st1).toFixed(1) + ' kind=' + entry.kind);
        #|    return true;
        #|  }
        #|
        #|  function inputReference(input) {
        #|    if (typeof input === 'string') return input;
        #|    if (input && typeof input.url === 'string') return input.url;
        #|    throw TypeError('Unsupported fetch input');
        #|  }
        #|
        #|  function rendererFetch(input, init) {
        #|    let reference;
        #|    let method;
        #|    let headers;
        #|    let body;
        #|    try {
        #|      reference = inputReference(input);
        #|      if (!reference || reference.length > 4096) throw TypeError('Invalid fetch URL');
        #|      let methodValue = 'GET';
        #|      if (input && typeof input === 'object' && input.method !== undefined) methodValue = input.method;
        #|      if (init && typeof init === 'object' && init.method !== undefined) methodValue = init.method;
        #|      method = normalizeMethod(methodValue);
        #|      headers = collectHeaders(input, init);
        #|      body = requestBody(input, init);
        #|      if ((method === 'GET' || method === 'HEAD') && body.hasBody) {
        #|        throw TypeError('Fetch body is not allowed for GET or HEAD');
        #|      }
        #|    } catch (error) {
        #|      return Promise.reject(error);
        #|    }
        #|    return new Promise((resolve, reject) => {
        #|      const id = enqueue('fetch', reference, method, { resolve, reject }, {
        #|        headers,
        #|        bodyBase64: body.bodyBase64,
        #|        byteLength: body.byteLength,
        #|        hasBody: body.hasBody,
        #|      });
        #|      if (id === 0) reject(Error('Renderer resource queue is full'));
        #|    });
        #|  }
        #|
        #|  function isConnected(node) {
        #|    let current = node;
        #|    while (current && current.parentNode) current = current.parentNode;
        #|    return current === document;
        #|  }
        #|
        #|  function scriptReference(node) {
        #|    if (typeof node.src === 'string' && node.src !== '') return node.src;
        #|    if (typeof node.getAttribute === 'function') return node.getAttribute('src') || '';
        #|    return '';
        #|  }
        #|
        #|  function scriptType(node) {
        #|    const property = typeof node.type === 'string' ? node.type : '';
        #|    const attribute = typeof node.getAttribute === 'function' ? node.getAttribute('type') || '' : '';
        #|    return String(property || attribute).trim().toLowerCase();
        #|  }
        #|
        #|  function classicScriptType(type) {
        #|    return type === '' || type === 'text/javascript' || type === 'application/javascript' ||
        #|      type === 'text/ecmascript' || type === 'application/ecmascript';
        #|  }
        #|
        #|  function maybeStartScript(node) {
        #|    if (node._emoonEvaluated || started.has(node) || !isConnected(node)) return;
        #|    const reference = scriptReference(node);
        #|    if (!reference) {
        #|      const source = node.text || node.textContent;
        #|      if (!source || !classicScriptType(scriptType(node))) return;
        #|      started.add(node);
        #|      const previous = document.currentScript;
        #|      try {
        #|        document.currentScript = node;
        #|        (0, eval)(source);
        #|      } finally { document.currentScript = previous; }
        #|      return;
        #|    }
        #|    started.add(node);
        #|    const type = scriptType(node);
        #|    if (type === 'module') {
        #|      Promise.resolve().then(() => fireScriptEvent(node, 'error'));
        #|      return;
        #|    }
        #|    if (!classicScriptType(type)) return;
        #|    const id = enqueue('script', reference, 'GET', { node });
        #|    if (id === 0) fireScriptEvent(node, 'error');
        #|  }
        #|
        #|  function scanInserted(node) {
        #|    if (!node || typeof node !== 'object') return;
        #|    if (node.nodeType === 1 && node.localName === 'script') maybeStartScript(node);
        #|    if (node.childNodes && typeof node.childNodes.length === 'number') {
        #|      for (const child of node.childNodes.slice()) scanInserted(child);
        #|    }
        #|  }
        #|
        #|  return { enqueue, take, settle, fetch: rendererFetch, scanInserted };
        #|}
      let compacted = @heme_renderer.compact_js_source(s)
      renderer_resources_full_cache.val = Some(compacted)
      compacted
    }
  }
}

///|
/// Install the generic renderer resource bridge into one live document. The
/// owner calls this after body initialization and before evaluating the first
/// document script. Installation is idempotent within that renderer context.
fn install_renderer_resources(win : @electron_v2.ManagedWindow) -> Unit {
  if win.has_custom_renderer_realm() {
    let win_id = win.id
    if !renderer_res_dirty.contains(win_id) {
      renderer_res_dirty.set(win_id, false)
    }
    ignore(win.renderer_install_host_function("__emoonResOutboxDirty", fn(_unused) {
      renderer_res_dirty.set(win_id, true)
      ""
    }))
    ignore(win.renderer_install_host_function("__emoonGetWsClientJs", fn(_unused) {
      ws_client_js()
    }))
    ignore(win.renderer_install_host_function("__emoonGetRendererResourcesFullJs", fn(_unused) {
      renderer_resources_full_factory_js()
    }))
    ignore(win.renderer_install_host_function("__emoonRendererDecodeBase64Utf8", fn(b64) {
      decode_base64_to_utf8(b64)
    }))
    ignore(win.renderer_eval_script(renderer_resources_stub_js(), "<renderer-resources>"))
  } else {
    ignore(win.renderer_eval_script(renderer_resources_js(), "<renderer-resources>"))
  }
}

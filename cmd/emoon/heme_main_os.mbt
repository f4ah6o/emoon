///|
/// OS and POSIX host bindings exposed to the `f4ah6o/heme` Main & CLI realms.

///|
fn parse_u64_decimal(s : String) -> UInt64 {
  let mut acc = 0UL
  for ch in s {
    if ch >= '0' && ch <= '9' {
      acc = acc * 10UL + (ch.to_int() - '0'.to_int()).to_uint64()
    }
  }
  acc
}

///|
fn parse_int_decimal(s : String) -> Int {
  let mut neg = false
  let mut acc = 0
  let mut idx = 0
  for ch in s {
    if idx == 0 && ch == '-' {
      neg = true
    } else if ch >= '0' && ch <= '9' {
      acc = acc * 10 + (ch.to_int() - '0'.to_int())
    }
    idx = idx + 1
  }
  if neg { -acc } else { acc }
}

///|
fn b64_val(ch : Int) -> Int {
  if ch >= 'A'.to_int() && ch <= 'Z'.to_int() {
    ch - 'A'.to_int()
  } else if ch >= 'a'.to_int() && ch <= 'z'.to_int() {
    ch - 'a'.to_int() + 26
  } else if ch >= '0'.to_int() && ch <= '9'.to_int() {
    ch - '0'.to_int() + 52
  } else if ch == '+'.to_int() || ch == '-'.to_int() {
    62
  } else if ch == '/'.to_int() || ch == '_'.to_int() {
    63
  } else {
    -1
  }
}

///|
fn decode_base64_bytes(s : String) -> Bytes {
  let clean : Array[Int] = []
  for ch in s {
    let code = ch.to_int()
    if code == '='.to_int() || b64_val(code) >= 0 {
      clean.push(code)
    }
  }
  let out : Array[Byte] = []
  let len = clean.length()
  let mut i = 0
  while i + 1 < len {
    let a = b64_val(clean[i])
    let b = b64_val(clean[i + 1])
    if a < 0 || b < 0 {
      break
    }
    out.push((((a << 2) | (b >> 4)) & 0xff).to_byte())
    if i + 2 < len && clean[i + 2] != '='.to_int() {
      let c = b64_val(clean[i + 2])
      if c >= 0 {
        out.push(((((b & 15) << 4) | (c >> 2)) & 0xff).to_byte())
        if i + 3 < len && clean[i + 3] != '='.to_int() {
          let d = b64_val(clean[i + 3])
          if d >= 0 {
            out.push(((((c & 3) << 6) | d) & 0xff).to_byte())
          }
        }
      }
    }
    i = i + 4
  }
  Bytes::from_array(out)
}

///|
fn b64_std_val(ch : Int) -> Int {
  if ch >= 65 && ch <= 90 {
    ch - 65
  } else if ch >= 97 && ch <= 122 {
    ch - 97 + 26
  } else if ch >= 48 && ch <= 57 {
    ch - 48 + 52
  } else if ch == 43 {
    62
  } else if ch == 47 {
    63
  } else {
    -1
  }
}

///|
fn validate_base64_strict(s : String) -> Int {
  let len = s.length()
  if len % 4 != 0 {
    return -1
  }
  let mut decoded_len = 0
  let mut i = 0
  while i < len {
    let is_last = i + 4 == len
    let c0 = s.code_unit_at(i).to_int()
    let c1 = s.code_unit_at(i + 1).to_int()
    let c2 = s.code_unit_at(i + 2).to_int()
    let c3 = s.code_unit_at(i + 3).to_int()
    if !is_last && (c2 == 61 || c3 == 61) {
      return -1
    }
    if c2 == 61 && c3 != 61 {
      return -1
    }
    let v0 = b64_std_val(c0)
    let v1 = b64_std_val(c1)
    let v2 = if c2 == 61 { 0 } else { b64_std_val(c2) }
    let v3 = if c3 == 61 { 0 } else { b64_std_val(c3) }
    if v0 < 0 || v1 < 0 || (c2 != 61 && v2 < 0) || (c3 != 61 && v3 < 0) {
      return -1
    }
    if c2 == 61 && (v1 & 0x0f) != 0 {
      return -1
    }
    if c3 == 61 && (v2 & 0x03) != 0 {
      return -1
    }
    decoded_len += 1 + (if c2 != 61 { 1 } else { 0 }) + (if c3 != 61 { 1 } else { 0 })
    i += 4
  }
  decoded_len
}

///|
fn is_js_ws(c : Int) -> Bool {
  c == 32 || c == 9 || c == 10 || c == 13 || c == 12 || c == 11
}

///|
fn is_js_ident(c : Int) -> Bool {
  (c >= 65 && c <= 90) ||
  (c >= 97 && c <= 122) ||
  (c >= 48 && c <= 57) ||
  c == 95 ||
  c == 36
}

///|
fn match_ascii_word(s : String, pos : Int, w : String) -> Bool {
  let wlen = w.length()
  if pos + wlen > s.length() {
    return false
  }
  let mut k = 0
  while k < wlen {
    if s.code_unit_at(pos + k) != w.code_unit_at(k) {
      return false
    }
    k += 1
  }
  true
}

///|
fn read_js_quoted(s : String, pos : Int) -> (String, Int)? {
  let n = s.length()
  if pos >= n {
    return None
  }
  let q = s.code_unit_at(pos).to_int()
  if q != 39 && q != 34 {
    return None
  }
  let mut j = pos + 1
  let buf = StringBuilder::new()
  while j < n {
    let c = s.code_unit_at(j).to_int()
    if c == q {
      if j > pos + 1 {
        return Some((buf.to_string(), j + 1))
      }
      return None
    }
    if c == 39 || c == 34 || c == 10 || c == 13 || (c >= 0xd800 && c <= 0xdfff) {
      return None
    }
    buf.write_char(Int::unsafe_to_char(c))
    j += 1
  }
  None
}

///|
fn scan_js_imports_json(src : String) -> String {
  let n = src.length()
  let out : Array[Json] = []
  let seen : Map[String, Bool] = {}
  let add = fn(spec : String) {
    if spec.length() > 0 && !seen.contains(spec) {
      seen.set(spec, true)
      out.push(Json::string(spec))
    }
  }
  let mut i = 0
  while i + 6 <= n {
    let c = src.code_unit_at(i).to_int()
    let is_import = c == 105 && match_ascii_word(src, i, "import")
    let is_export = !is_import && c == 101 && match_ascii_word(src, i, "export")
    if is_import || is_export {
      let prev_ws_or_semi = i == 0 ||
        is_js_ws(src.code_unit_at(i - 1).to_int()) ||
        src.code_unit_at(i - 1).to_int() == 59
      let prev_word_boundary = i == 0 ||
        !is_js_ident(src.code_unit_at(i - 1).to_int())
      let k = i + 6
      let after_ok = k >= n || !is_js_ident(src.code_unit_at(k).to_int())
      if after_ok {
        let mut p = k
        while p < n && is_js_ws(src.code_unit_at(p).to_int()) {
          p += 1
        }
        if is_import && prev_word_boundary && p < n && src.code_unit_at(p).to_int() == 40 {
          let mut q = p + 1
          while q < n && is_js_ws(src.code_unit_at(q).to_int()) {
            q += 1
          }
          match read_js_quoted(src, q) {
            Some((spec, after_q)) => {
              let mut r = after_q
              while r < n && is_js_ws(src.code_unit_at(r).to_int()) {
                r += 1
              }
              if r < n && src.code_unit_at(r).to_int() == 41 {
                add(spec)
                i = r + 1
                continue
              }
            }
            None => ()
          }
        } else if is_import && prev_ws_or_semi && p < n &&
          (src.code_unit_at(p).to_int() == 39 || src.code_unit_at(p).to_int() == 34) {
          match read_js_quoted(src, p) {
            Some((spec, after_q)) => {
              add(spec)
              i = after_q
              continue
            }
            None => ()
          }
        } else if prev_ws_or_semi && p > k {
          let limit = if p + 512 < n { p + 512 } else { n }
          let mut j = p
          while j < limit {
            let ch = src.code_unit_at(j).to_int()
            if ch == 59 || ch == 39 || ch == 34 {
              break
            }
            if ch == 102 && j > p && is_js_ws(src.code_unit_at(j - 1).to_int()) &&
              match_ascii_word(src, j, "from") {
              let mut q = j + 4
              while q < n && is_js_ws(src.code_unit_at(q).to_int()) {
                q += 1
              }
              match read_js_quoted(src, q) {
                Some((spec, after_q)) => {
                  add(spec)
                  i = after_q
                  break
                }
                None => ()
              }
            }
            j += 1
          }
        }
      }
    }
    i += 1
  }
  Json::array(out).stringify()
}

///|
fn decode_base64_to_utf8(b64 : String) -> String {
  let len = b64.length()
  let out : Array[Byte] = Array::new(capacity=(len / 4) * 3)
  let mut acc = 0
  let mut bits = 0
  for i = 0; i < len; i = i + 1 {
    let ch = b64.code_unit_at(i).to_int()
    if ch == 61 {
      break
    }
    let v = b64_val(ch)
    if v < 0 {
      continue
    }
    acc = (acc << 6) | v
    bits += 6
    if bits >= 8 {
      bits -= 8
      out.push(((acc >> bits) & 0xff).to_byte())
      acc = acc & ((1 << bits) - 1)
    }
  }
  @utf8.decode_lossy(Bytes::from_array(out))
}

///|
fn install_heme_os_host_functions(
  realm : @heme_renderer.HemeRealm,
  exit_code : Ref[Int?],
  use_stderr_stdout : Bool,
  vfs? : @assets.Vfs? = None,
) -> Unit {
  ignore((realm.install_host_function)("__emoonMainFsRead", fn(path) {
    if vfs is Some(v) && vfs_rel_path(path) is Some(rel) {
      return match v.get_utf8(rel) {
        Some(data) => "1" + data
        None => "0"
      }
    }
    try {
      let data = @fs.read_file_to_string(path)
      "1" + data
    } catch {
      _ => "0"
    }
  }))
  ignore((realm.install_host_function)("__emoonMainFsExists", fn(path) {
    if vfs is Some(v) && vfs_rel_path(path) is Some(rel) {
      return if vfs_exists(v, rel) { "true" } else { "false" }
    }
    if @fs.path_exists(path) { "true" } else { "false" }
  }))
  ignore((realm.install_host_function)("__emoonMainFsIsDir", fn(path) {
    if vfs is Some(v) && vfs_rel_path(path) is Some(rel) {
      return if vfs_is_dir(v, rel) { "true" } else { "false" }
    }
    try {
      if @fs.is_dir(path) { "true" } else { "false" }
    } catch {
      _ => "false"
    }
  }))
  ignore((realm.install_host_function)("__emoonMainFsStatKind", fn(path) {
    if vfs is Some(v) && vfs_rel_path(path) is Some(rel) {
      return if vfs_is_dir(v, rel) {
        "d"
      } else if vfs_exists(v, rel) {
        "f"
      } else {
        "0"
      }
    }
    @host_ffi.path_kind(path)
  }))
  ignore((realm.install_host_function)("__emoonMainFsWrite", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Array([String(path), String(data)]) =>
        try {
          @fs.write_string_to_file(path, data)
          "{\"ok\":true}"
        } catch {
          _ => "{\"ok\":false}"
        }
      _ => "{\"ok\":false}"
    }
  }))
  ignore((realm.install_host_function)("__emoonMainFsReaddir", fn(path) {
    if vfs is Some(v) && vfs_rel_path(path) is Some(rel) {
      return match vfs_readdir(v, rel) {
        Some(items) =>
          Json::object(
            Map([
              ("ok", Json::boolean(true)),
              ("items", Json::array(items.map(fn(s) { Json::string(s) }))),
            ]),
          ).stringify()
        None => "{\"ok\":false}"
      }
    }
    if !@fs.path_exists(path) {
      return "{\"ok\":false}"
    }
    try {
      if !@fs.is_dir(path) { return "{\"ok\":false}" }
    } catch {
      _ => return "{\"ok\":false}"
    }
    try {
      let items = @fs.read_dir(path)
      Json::object(
        Map([
          ("ok", Json::boolean(true)),
          ("items", Json::array(items.map(fn(s) { Json::string(s) }))),
        ]),
      ).stringify()
    } catch {
      _ => "{\"ok\":false}"
    }
  }))
  ignore((realm.install_host_function)("__emoonMainFsMkdir", fn(path) {
    if @host_ffi.mkdir_p(path) { "true" } else { "false" }
  }))
  ignore((realm.install_host_function)("__emoonMainFsChmod", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Array([String(path), Number(mode)]) =>
        if @host_ffi.chmod_path(path, mode.to_int()) { "true" } else { "false" }
      _ => "false"
    }
  }))
  ignore((realm.install_host_function)("__emoonMainFsWriteMode", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Array([String(path), String(data), Number(mode)]) =>
        if @host_ffi.write_file_mode(path, data, mode.to_int()) { "true" } else { "false" }
      _ => "false"
    }
  }))
  ignore((realm.install_host_function)("__emoonMainFsMkdirMode", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Array([String(path), Number(mode)]) =>
        if @host_ffi.mkdir_mode(path, mode.to_int()) { "true" } else { "false" }
      _ => "false"
    }
  }))
  ignore((realm.install_host_function)("__emoonMainFsUnlink", fn(path) {
    if @host_ffi.unlink_path(path) { "true" } else { "false" }
  }))
  ignore((realm.install_host_function)("__emoonMainFsRename", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Array([String(a), String(b)]) =>
        if @host_ffi.rename_path(a, b) { "true" } else { "false" }
      _ => "false"
    }
  }))
  ignore((realm.install_host_function)("__emoonMainFsStat", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Array([String(path), follow_j]) => {
        if vfs is Some(v) && vfs_rel_path(path) is Some(rel) {
          return match v.stat(rel) {
            Some(entry) =>
              Json::object(
                Map([
                  ("ok", Json::boolean(true)),
                  ("size", Json::number(entry.byte_length.to_double())),
                  ("mtimeMs", Json::number(0.0)),
                  ("mode", Json::number(33188.0)),
                  ("isFile", Json::boolean(true)),
                  ("isDirectory", Json::boolean(false)),
                  ("isSymbolicLink", Json::boolean(false)),
                ]),
              ).stringify()
            None =>
              if vfs_is_dir(v, rel) {
                "{\"ok\":true,\"size\":0,\"mtimeMs\":0,\"mode\":16877,\"isFile\":false,\"isDirectory\":true,\"isSymbolicLink\":false}"
              } else {
                "{\"ok\":false}"
              }
          }
        }
        @host_ffi.stat_json(path, follow_symlinks=follow_j is True)
      }
      _ => "{\"ok\":false}"
    }
  }))
  ignore((realm.install_host_function)("__emoonMainFsRealpath", fn(path) {
    if vfs is Some(v) && vfs_rel_path(path) is Some(rel) {
      return if vfs_exists(v, rel) {
        Json::object(
          Map([("ok", Json::boolean(true)), ("path", Json::string(path))]),
        ).stringify()
      } else {
        "{\"ok\":false}"
      }
    }
    match @host_ffi.real_path(path) {
      Some(p) => Json::object(Map([("ok", Json::boolean(true)), ("path", Json::string(p))])).stringify()
      None => "{\"ok\":false}"
    }
  }))
  ignore((realm.install_host_function)("__emoonMainEnv", fn(name) {
    match @env.get_env_var(name) {
      Some(v) => Json::string(v).stringify()
      None => "null"
    }
  }))
  ignore((realm.install_host_function)("__emoonMainEnvAll", fn(_unused) {
    @host_ffi.env_json()
  }))
  ignore((realm.install_host_function)("__emoonMainPlatform", fn(_unused) {
    @host_ffi.platform_name()
  }))
  ignore((realm.install_host_function)("__emoonMainArch", fn(_unused) {
    @host_ffi.arch_name()
  }))
  ignore((realm.install_host_function)("__emoonMainStdout", fn(text) {
    @host_ffi.stdout_write(text)
    ""
  }))
  ignore((realm.install_host_function)("__emoonMainStderr", fn(text) {
    if @env.get_env_var("EMOON_STDERR_TEE") == Some("1") {
      @host_ffi.stdout_write(text)
    }
    @host_ffi.stderr_write(text)
    ""
  }))
  ignore((realm.install_host_function)("__emoonMainRandomHex", fn(count_str) {
    match @host_ffi.random_bytes_hex(parse_int_decimal(count_str)) {
      Some(h) => h
      None => ""
    }
  }))
  ignore((realm.install_host_function)("__emoonMainSha256Hex", fn(text) {
    @host_ffi.sha256_hex(@utf8.encode(text))
  }))
  ignore((realm.install_host_function)("__emoonMainHashHex", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Array([String(alg), String(data_b64)]) =>
        @host_ffi.hash_hex(alg, decode_base64_bytes(data_b64))
      _ => ""
    }
  }))
  ignore((realm.install_host_function)("__emoonMainHmacHex", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Array([String(alg), String(key_b64), String(data_b64)]) =>
        @host_ffi.hmac_hex(
          alg,
          decode_base64_bytes(key_b64),
          decode_base64_bytes(data_b64),
        )
      _ => ""
    }
  }))
  ignore((realm.install_host_function)("__emoonMainPbkdf2Hex", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Array([
        String(alg),
        String(pass_b64),
        String(salt_b64),
        Number(iters, ..),
        Number(keylen, ..),
      ]) =>
        @host_ffi.pbkdf2_hex(
          alg,
          decode_base64_bytes(pass_b64),
          decode_base64_bytes(salt_b64),
          iters.to_int(),
          keylen.to_int(),
        )
      _ => ""
    }
  }))
  ignore((realm.install_host_function)("__emoonMainAesGcm", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Object(obj) => {
        let encrypt = obj.get("encrypt") is Some(True)
        let key_b64 = match obj.get("keyB64") {
          Some(String(s)) => s
          _ => ""
        }
        let iv_b64 = match obj.get("ivB64") {
          Some(String(s)) => s
          _ => ""
        }
        let aad_b64 = match obj.get("aadB64") {
          Some(String(s)) => s
          _ => ""
        }
        let data_b64 = match obj.get("dataB64") {
          Some(String(s)) => s
          _ => ""
        }
        let tag_b64 = match obj.get("tagB64") {
          Some(String(s)) => s
          _ => ""
        }
        @host_ffi.aes_gcm_json(
          encrypt,
          decode_base64_bytes(key_b64),
          decode_base64_bytes(iv_b64),
          decode_base64_bytes(aad_b64),
          decode_base64_bytes(data_b64),
          decode_base64_bytes(tag_b64),
        )
      }
      _ => "{\"ok\":false,\"error\":\"invalid aes-gcm request\"}"
    }
  }))
  ignore((realm.install_host_function)("__emoonMainAesCbc", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Object(obj) => {
        let encrypt = obj.get("encrypt") is Some(True)
        let key_b64 = match obj.get("keyB64") {
          Some(String(s)) => s
          _ => ""
        }
        let iv_b64 = match obj.get("ivB64") {
          Some(String(s)) => s
          _ => ""
        }
        let data_b64 = match obj.get("dataB64") {
          Some(String(s)) => s
          _ => ""
        }
        @host_ffi.aes_cbc_json(
          encrypt,
          decode_base64_bytes(key_b64),
          decode_base64_bytes(iv_b64),
          decode_base64_bytes(data_b64),
        )
      }
      _ => "{\"ok\":false,\"error\":\"invalid aes-cbc request\"}"
    }
  }))
  ignore((realm.install_host_function)("__emoonMainSafeStorageStatus", fn(app_name) {
    @host_ffi.safe_storage_status_json(app_name)
  }))
  ignore((realm.install_host_function)("__emoonMainSafeStorageEncrypt", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Array([String(app_name), String(plain_b64)]) =>
        @host_ffi.safe_storage_encrypt_json(app_name, decode_base64_bytes(plain_b64))
      _ => "{\"ok\":false,\"error\":\"invalid safeStorage encrypt request\"}"
    }
  }))
  ignore((realm.install_host_function)("__emoonMainSafeStorageDecrypt", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Array([String(app_name), String(cipher_b64)]) =>
        @host_ffi.safe_storage_decrypt_json(app_name, decode_base64_bytes(cipher_b64))
      _ => "{\"ok\":false,\"error\":\"invalid safeStorage decrypt request\"}"
    }
  }))
  ignore((realm.install_host_function)("__emoonMainHttpStart", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Object(obj) => {
        let meth = match obj.get("method") {
          Some(String(s)) => s
          _ => "GET"
        }
        let url = match obj.get("url") {
          Some(String(s)) => s
          _ => ""
        }
        let headers_json = match obj.get("headersJson") {
          Some(String(s)) => s
          _ => "{}"
        }
        let body_b64 = match obj.get("bodyB64") {
          Some(String(s)) => s
          _ => ""
        }
        let timeout_ms = match obj.get("timeoutMs") {
          Some(Number(n, ..)) => n.to_int()
          _ => 30000
        }
        let follow = !(obj.get("followRedirects") is Some(False))
        @host_ffi.http_start(
          meth,
          url,
          headers_json,
          decode_base64_bytes(body_b64),
          timeout_ms,
          follow,
        ).to_string()
      }
      _ => "-1"
    }
  }))
  ignore((realm.install_host_function)("__emoonMainHttpPoll", fn(id_str) {
    @host_ffi.http_poll_json(parse_int_decimal(id_str))
  }))
  ignore((realm.install_host_function)("__emoonMainHttpAbort", fn(id_str) {
    if @host_ffi.http_abort(parse_int_decimal(id_str)) { "true" } else { "false" }
  }))
  ignore((realm.install_host_function)("__emoonMainUtf8ByteLength", fn(text) {
    @utf8.encode(text).length().to_string()
  }))
  ignore((realm.install_host_function)("__emoonMainSpawnSync", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Object(obj) => {
        let exe = match obj.get("exe") {
          Some(String(s)) => s
          _ => ""
        }
        let argv : Array[String] = [exe]
        match obj.get("args") {
          Some(Array(items)) =>
            for item in items {
              if item is String(s) {
                argv.push(s)
              }
            }
          _ => ()
        }
        let cwd = match obj.get("cwd") {
          Some(String(s)) => s
          _ => ""
        }
        let env_pairs : Array[String] = []
        match obj.get("env") {
          Some(Array(items)) =>
            for item in items {
              if item is String(s) {
                env_pairs.push(s)
              }
            }
          _ => ()
        }
        let timeout_ms = match obj.get("timeoutMs") {
          Some(Number(n, ..)) => n.to_int()
          _ => 0
        }
        @host_ffi.spawn_sync_json(exe, argv, cwd, env_pairs, timeout_ms)
      }
      _ => "{\"status\":-1,\"error\":\"invalid spawnSync request\",\"stdoutB64\":\"\",\"stderrB64\":\"\"}"
    }
  }))
  ignore((realm.install_host_function)("__emoonMainSpawnAsync", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Object(obj) => {
        let exe = match obj.get("exe") {
          Some(String(s)) => s
          _ => ""
        }
        let argv : Array[String] = [exe]
        match obj.get("args") {
          Some(Array(items)) =>
            for item in items {
              if item is String(s) {
                argv.push(s)
              }
            }
          _ => ()
        }
        let cwd = match obj.get("cwd") {
          Some(String(s)) => s
          _ => ""
        }
        let env_pairs : Array[String] = []
        match obj.get("env") {
          Some(Array(items)) =>
            for item in items {
              if item is String(s) {
                env_pairs.push(s)
              }
            }
          _ => ()
        }
        let use_stdin = match obj.get("useStdinPipe") {
          Some(True) => true
          _ => false
        }
        let use_ipc = match obj.get("useIpc") {
          Some(True) => true
          _ => false
        }
        @host_ffi.spawn_async_json(exe, argv, cwd, env_pairs, use_stdin, use_ipc)
      }
      _ => "{\"ok\":false,\"error\":\"invalid spawn request\"}"
    }
  }))
  ignore((realm.install_host_function)("__emoonMainWaitpid", fn(pid_str) {
    @host_ffi.waitpid_nonblock_json(parse_int_decimal(pid_str))
  }))
  ignore((realm.install_host_function)("__emoonMainKill", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Array([Number(pid_n, ..), Number(sig_n, ..)]) =>
        if @host_ffi.kill_pid(pid_n.to_int(), sig_n.to_int()) { "true" } else { "false" }
      _ => "false"
    }
  }))
  ignore((realm.install_host_function)("__emoonMainFdRead", fn(fd_str) {
    @host_ffi.fd_read_nonblock(parse_int_decimal(fd_str))
  }))
  ignore((realm.install_host_function)("__emoonMainFdWrite", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Array([Number(fd_n, ..), String(text)]) =>
        if @host_ffi.fd_write_all(fd_n.to_int(), text) { "true" } else { "false" }
      _ => "false"
    }
  }))
  ignore((realm.install_host_function)("__emoonMainFdClose", fn(fd_str) {
    if @host_ffi.fd_close(parse_int_decimal(fd_str)) { "true" } else { "false" }
  }))
  ignore((realm.install_host_function)("__emoonMainFsOpen", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Array([String(path), Number(flags_n, ..), Number(mode_n, ..)]) =>
        @host_ffi.open_file_sync(path, flags_n.to_int(), mode_n.to_int())
      _ => "err:EINVAL"
    }
  }))
  ignore((realm.install_host_function)("__emoonMainFdSync", fn(fd_str) {
    if @host_ffi.fd_sync(parse_int_decimal(fd_str)) { "true" } else { "false" }
  }))
  ignore((realm.install_host_function)("__emoonMainFsReadlink", fn(path) {
    match @host_ffi.readlink_sync(path) {
      Some(target) => "1" + target
      None => "0"
    }
  }))
  ignore((realm.install_host_function)("__emoonMainFdStat", fn(fd_str) {
    @host_ffi.fd_stat_json(parse_int_decimal(fd_str))
  }))
  ignore((realm.install_host_function)("__emoonMainFdTruncate", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Array([Number(fd_n, ..), Number(size_n, ..)]) => {
        let size = size_n.to_int64()
        if @host_ffi.fd_truncate(fd_n.to_int(), size) { "true" } else { "false" }
      }
      _ => "false"
    }
  }))
  ignore((realm.install_host_function)("__emoonMainFdPreadB64", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Array([Number(fd_n, ..), Number(pos_n, ..), Number(len_n, ..)]) =>
        @host_ffi.fd_pread_b64(fd_n.to_int(), pos_n.to_int64(), len_n.to_int())
      _ => "X"
    }
  }))
  ignore((realm.install_host_function)("__emoonMainFdPwriteB64", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Array([Number(fd_n, ..), Number(pos_n, ..), String(b64)]) => {
        let r = @host_ffi.fd_pwrite_b64(fd_n.to_int(), pos_n.to_int64(), b64)
        if r >= 0 {
          "ok:" + r.to_string()
        } else {
          "err:" + (-r).to_string()
        }
      }
      _ => "err:EINVAL"
    }
  }))
  ignore((realm.install_host_function)("__emoonMainTcpListen", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Object(obj) => {
        let host = match obj.get("host") {
          Some(String(s)) => s
          _ => "127.0.0.1"
        }
        let port = match obj.get("port") {
          Some(Number(n, ..)) => n.to_int()
          _ => 0
        }
        let backlog = match obj.get("backlog") {
          Some(Number(n, ..)) => n.to_int()
          _ => 511
        }
        @host_ffi.tcp_listen_json(host, port, backlog)
      }
      _ => "{\"ok\":false,\"error\":\"invalid listen request\"}"
    }
  }))
  ignore((realm.install_host_function)("__emoonMainTcpAccept", fn(id_str) {
    @host_ffi.tcp_accept_fd(parse_int_decimal(id_str)).to_string()
  }))
  ignore((realm.install_host_function)("__emoonMainTcpListenerClose", fn(id_str) {
    if @host_ffi.tcp_listener_close(parse_int_decimal(id_str)) { "true" } else { "false" }
  }))
  ignore((realm.install_host_function)("__emoonMainFdReadB64", fn(fd_str) {
    @host_ffi.fd_read_nonblock_b64(parse_int_decimal(fd_str))
  }))
  ignore((realm.install_host_function)("__emoonMainFdWriteB64", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Array([Number(fd_n, ..), String(b64)]) =>
        if @host_ffi.fd_write_all_b64(fd_n.to_int(), b64) { "true" } else { "false" }
      _ => "false"
    }
  }))
  ignore((realm.install_host_function)("__emoonMainFsReadB64", fn(path) {
    match @host_ffi.read_file_b64(path) {
      Some(b64) => "1" + b64
      None => "0"
    }
  }))
  ignore((realm.install_host_function)("__emoonBase64ToUtf8", fn(b64) {
    decode_base64_to_utf8(b64)
  }))
  ignore((realm.install_host_function)("__emoonValidateBase64Strict", fn(b64) {
    validate_base64_strict(b64).to_string()
  }))
  ignore((realm.install_host_function)("__emoonScanJsImports", fn(src) {
    scan_js_imports_json(src)
  }))
  ignore((realm.install_host_function)("__emoonMainTcpConnect", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Array([String(host), Number(port_n, ..), Number(timeout_n, ..)]) =>
        @host_ffi.tcp_connect_json(
          host,
          port_n.to_int(),
          timeout_ms=timeout_n.to_int(),
        )
      Array([String(host), Number(port_n, ..)]) =>
        @host_ffi.tcp_connect_json(host, port_n.to_int())
      _ => "{\"ok\":false,\"error\":\"invalid tcpConnect request\"}"
    }
  }))
  ignore((realm.install_host_function)("__emoonMainNowMs", fn(_unused) {
    @host_ffi.now_ms().to_string()
  }))
  ignore((realm.install_host_function)("__emoonMainLog", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Array([String("err"), String(msg)]) =>
        if use_stderr_stdout {
          if @env.get_env_var("EMOON_STDERR_TEE") == Some("1") {
            @host_ffi.stdout_write(msg + "\n")
          }
          @host_ffi.stderr_write(msg + "\n")
        } else {
          write_layout_line(@utf8.encode(msg))
        }
      Array([_, String(msg)]) =>
        if use_stderr_stdout {
          @host_ffi.stdout_write(msg + "\n")
        } else {
          println(msg)
        }
      _ => ()
    }
    ""
  }))
  ignore((realm.install_host_function)("__emoonMainExit", fn(code_str) {
    exit_code.val = Some(parse_int_decimal(code_str))
    ""
  }))
}

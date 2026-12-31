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
fn b64_val(code : Int) -> Int {
  if code >= 65 && code <= 90 {
    code - 65
  } else if code >= 97 && code <= 122 {
    code - 97 + 26
  } else if code >= 48 && code <= 57 {
    code - 48 + 52
  } else if code == 43 {
    62
  } else if code == 47 {
    63
  } else {
    -1
  }
}

///|
fn decode_base64_bytes(s : String) -> Bytes {
  let clean : Array[Int] = []
  for ch in s {
    let c = ch.to_int()
    if c == 61 || b64_val(c) >= 0 {
      clean.push(c)
    }
  }
  let out : Array[Byte] = []
  let len = clean.length()
  let mut i = 0
  while i + 3 < len {
    let v0 = b64_val(clean[i])
    let v1 = b64_val(clean[i + 1])
    let c2 = clean[i + 2]
    let c3 = clean[i + 3]
    if v0 < 0 || v1 < 0 {
      break
    }
    let v2 = if c2 == 61 { 0 } else { b64_val(c2) }
    let v3 = if c3 == 61 { 0 } else { b64_val(c3) }
    out.push((((v0 << 2) | (v1 >> 4)) & 0xff).to_byte())
    if c2 != 61 && v2 >= 0 {
      out.push(((((v1 & 15) << 4) | (v2 >> 2)) & 0xff).to_byte())
    }
    if c3 != 61 && v3 >= 0 {
      out.push(((((v2 & 3) << 6) | v3) & 0xff).to_byte())
    }
    i = i + 4
  }
  Bytes::from_array(out)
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
  ignore((realm.install_host_function)("__emoonMainNowMs", fn(_unused) {
    @host_ffi.now_ms().to_string()
  }))
  ignore((realm.install_host_function)("__emoonMainLog", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Array([String("err"), String(msg)]) =>
        if use_stderr_stdout {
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
  ignore((realm.install_host_function)("__emoonMainFdReadB64", fn(fd_str) {
    @host_ffi.fd_read_b64_json(parse_int_decimal(fd_str))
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
        @host_ffi.hmac_hex(alg, decode_base64_bytes(key_b64), decode_base64_bytes(data_b64))
      _ => ""
    }
  }))
  ignore((realm.install_host_function)("__emoonMainPbkdf2Hex", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Array([String(alg), String(pass_b64), String(salt_b64), Number(iters, ..), Number(keylen, ..)]) =>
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
      Array([enc_j, String(key_b64), String(iv_b64), String(aad_b64), String(in_b64), String(tag_b64)]) =>
        @host_ffi.aes_gcm_json(
          enc_j is True,
          decode_base64_bytes(key_b64),
          decode_base64_bytes(iv_b64),
          decode_base64_bytes(aad_b64),
          decode_base64_bytes(in_b64),
          decode_base64_bytes(tag_b64),
        )
      _ => "{\"ok\":false,\"error\":\"invalid aes-gcm request\"}"
    }
  }))
  ignore((realm.install_host_function)("__emoonMainAesCbc", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Array([enc_j, String(key_b64), String(iv_b64), String(in_b64)]) =>
        @host_ffi.aes_cbc_json(
          enc_j is True,
          decode_base64_bytes(key_b64),
          decode_base64_bytes(iv_b64),
          decode_base64_bytes(in_b64),
        )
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
  ignore((realm.install_host_function)("__emoonMainSpawnAsync", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Object(obj) => {
        let cmd = match obj.get("cmd") { Some(String(s)) => s; _ => "" }
        let args_json = match obj.get("argsJson") { Some(String(s)) => s; _ => "[]" }
        let cwd = match obj.get("cwd") { Some(String(s)) => s; _ => "" }
        let env_json = match obj.get("envJson") { Some(String(s)) => s; _ => "[]" }
        @host_ffi.spawn_async_json(cmd, args_json, cwd, env_json)
      }
      _ => "{\"ok\":false,\"error\":\"invalid spawnAsync request\"}"
    }
  }))
  ignore((realm.install_host_function)("__emoonMainWaitpidNonblock", fn(pid_str) {
    @host_ffi.waitpid_nonblock_json(parse_int_decimal(pid_str))
  }))
  ignore((realm.install_host_function)("__emoonMainKillPid", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Array([Number(pid_n, ..), Number(sig_n, ..)]) =>
        if @host_ffi.kill_pid(pid_n.to_int(), sig_n.to_int()) { "true" } else { "false" }
      _ => "false"
    }
  }))
  ignore((realm.install_host_function)("__emoonMainHttpStart", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Object(obj) => {
        let http_method = match obj.get("method") { Some(String(s)) => s; _ => "GET" }
        let url = match obj.get("url") { Some(String(s)) => s; _ => "" }
        let headers_json = match obj.get("headersJson") { Some(String(s)) => s; _ => "[]" }
        let body_b64 = match obj.get("bodyB64") { Some(String(s)) => s; _ => "" }
        let timeout_ms = match obj.get("timeoutMs") { Some(Number(n, ..)) => n.to_int(); _ => 30000 }
        let follow = match obj.get("followRedirects") { Some(False) => false; _ => true }
        @host_ffi.http_start(
          http_method,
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
  ignore((realm.install_host_function)("__emoonMainHttpPoll", fn(req_id_str) {
    @host_ffi.http_poll_json(parse_int_decimal(req_id_str))
  }))
  ignore((realm.install_host_function)("__emoonMainHttpAbort", fn(req_id_str) {
    if @host_ffi.http_abort(parse_int_decimal(req_id_str)) { "true" } else { "false" }
  }))
}

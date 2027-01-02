///|
/// Pure C11 POSIX host FFI bindings for emoon (no libnode, no V8, no C++ runtime).

///|
extern "C" fn c_sleep_ms(ms : Int) -> Unit = "emoon_ffi_sleep_ms"

///|
extern "C" fn c_now_ms() -> UInt64 = "emoon_ffi_now_ms"

///|
/// Sleep the calling thread for `ms` milliseconds (no-op when `ms <= 0`).
pub fn sleep_ms(ms : Int) -> Unit {
  c_sleep_ms(ms)
}

///|
/// Return a monotonic timestamp in milliseconds.
pub fn now_ms() -> UInt64 {
  c_now_ms()
}

///|
extern "C" fn c_random_hex_16() -> Bytes = "emoon_ffi_random_hex_16"

///|
/// Return 16 CSPRNG bytes encoded as 32 lowercase hex characters, or None if
/// OS entropy could not be read.
pub fn random_hex_16() -> String? {
  let bytes = c_random_hex_16()
  if bytes.length() != 32 {
    None
  } else {
    Some(@utf8.decode_lossy(bytes[:]))
  }
}

///|
extern "C" fn c_should_run_as_node() -> Int = "emoon_ffi_should_run_as_node"

///|
pub fn should_run_as_node() -> Bool {
  c_should_run_as_node() != 0
}

///|
#borrow(path)
extern "C" fn c_real_path(path : Bytes, len : Int) -> Bytes = "emoon_ffi_real_path"

///|
/// Resolve an existing host path to its canonical absolute path.
/// Returns None when resolution fails.
pub fn real_path(path : String) -> String? {
  let bytes = @utf8.encode(path)
  let resolved = c_real_path(bytes, bytes.length())
  if resolved.length() == 0 {
    None
  } else {
    Some(@utf8.decode_lossy(resolved[:]))
  }
}

///|
extern "C" fn c_platform_name() -> Bytes = "emoon_ffi_platform_name"

///|
extern "C" fn c_arch_name() -> Bytes = "emoon_ffi_arch_name"

///|
#borrow(data)
extern "C" fn c_stdout_write(data : Bytes, len : Int) -> Unit = "emoon_ffi_stdout_write"

///|
#borrow(data)
extern "C" fn c_stderr_write(data : Bytes, len : Int) -> Unit = "emoon_ffi_stderr_write"

///|
extern "C" fn c_random_bytes_hex(count : Int) -> Bytes = "emoon_ffi_random_bytes_hex"

///|
#borrow(data)
extern "C" fn c_sha256_hex(data : Bytes, len : Int) -> Bytes = "emoon_ffi_sha256_hex"

///|
#borrow(path)
extern "C" fn c_mkdir_p(path : Bytes, len : Int) -> Int = "emoon_ffi_mkdir_p"

///|
#borrow(path)
extern "C" fn c_unlink_path(path : Bytes, len : Int) -> Int = "emoon_ffi_unlink_path"

///|
#borrow(old_path, new_path)
extern "C" fn c_rename_path(
  old_path : Bytes,
  old_len : Int,
  new_path : Bytes,
  new_len : Int,
) -> Int = "emoon_ffi_rename_path"

///|
#borrow(path)
extern "C" fn c_stat_json(
  path : Bytes,
  len : Int,
  follow_symlinks : Int,
) -> Bytes = "emoon_ffi_stat_json"

///|
#borrow(path)
extern "C" fn c_path_kind(path : Bytes, len : Int) -> Bytes = "emoon_ffi_path_kind"

///|
extern "C" fn c_env_json() -> Bytes = "emoon_ffi_env_json"

///|
#borrow(exe, packed_argv, cwd, packed_env)
extern "C" fn c_spawn_sync(
  exe : Bytes,
  exe_len : Int,
  packed_argv : Bytes,
  argv_len : Int,
  argc : Int,
  cwd : Bytes,
  cwd_len : Int,
  packed_env : Bytes,
  env_len : Int,
  envc : Int,
  timeout_ms : Int,
) -> Bytes = "emoon_ffi_spawn_sync"

///|
pub fn platform_name() -> String {
  let b = c_platform_name()
  @utf8.decode_lossy(b[:])
}

///|
pub fn arch_name() -> String {
  let b = c_arch_name()
  @utf8.decode_lossy(b[:])
}

///|
pub fn stdout_write(text : String) -> Unit {
  let b = @utf8.encode(text)
  c_stdout_write(b, b.length())
}

///|
pub fn stderr_write(text : String) -> Unit {
  let b = @utf8.encode(text)
  c_stderr_write(b, b.length())
}

///|
pub fn random_bytes_hex(count : Int) -> String? {
  if count <= 0 {
    return Some("")
  }
  let b = c_random_bytes_hex(count)
  if b.length() == 0 {
    None
  } else {
    Some(@utf8.decode_lossy(b[:]))
  }
}

///|
pub fn sha256_hex(data : Bytes) -> String {
  let b = c_sha256_hex(data, data.length())
  @utf8.decode_lossy(b[:])
}

///|
pub fn mkdir_p(path : String) -> Bool {
  let b = @utf8.encode(path)
  c_mkdir_p(b, b.length()) == 0
}

///|
pub fn unlink_path(path : String) -> Bool {
  let b = @utf8.encode(path)
  c_unlink_path(b, b.length()) == 0
}

///|
pub fn chmod_path(path : String, mode : Int) -> Bool {
  let b = @utf8.encode(path)
  c_chmod_path(b, b.length(), mode) == 0
}

///|
pub fn write_file_mode(path : String, data : String, mode : Int) -> Bool {
  let p = @utf8.encode(path)
  let d = @utf8.encode(data)
  c_write_file_mode(p, p.length(), d, d.length(), mode) == 0
}

///|
pub fn mkdir_mode(path : String, mode : Int) -> Bool {
  let b = @utf8.encode(path)
  c_mkdir_mode(b, b.length(), mode) == 0
}

///|
pub fn rename_path(old_path : String, new_path : String) -> Bool {
  let a = @utf8.encode(old_path)
  let b = @utf8.encode(new_path)
  c_rename_path(a, a.length(), b, b.length()) == 0
}

///|
pub fn stat_json(path : String, follow_symlinks? : Bool = true) -> String {
  let b = @utf8.encode(path)
  let res = c_stat_json(b, b.length(), if follow_symlinks { 1 } else { 0 })
  @utf8.decode_lossy(res[:])
}

///|
pub fn path_kind(path : String) -> String {
  let b = @utf8.encode(path)
  let res = c_path_kind(b, b.length())
  @utf8.decode_lossy(res[:])
}

///|
pub fn env_json() -> String {
  let b = c_env_json()
  if b.length() == 0 {
    "{}"
  } else {
    @utf8.decode_lossy(b[:])
  }
}

///|
fn pack_nul_strings(items : Array[String]) -> Bytes {
  let out : Array[Byte] = []
  for item in items {
    let enc = @utf8.encode(item)
    for b in enc {
      out.push(b)
    }
    out.push(b'\x00')
  }
  Bytes::from_array(out)
}

///|
pub fn spawn_sync_json(
  exe : String,
  argv : Array[String],
  cwd : String,
  env_pairs : Array[String],
  timeout_ms : Int,
) -> String {
  let exe_b = @utf8.encode(exe)
  let argv_b = pack_nul_strings(argv)
  let cwd_b = @utf8.encode(cwd)
  let env_b = pack_nul_strings(env_pairs)
  let res = c_spawn_sync(
    exe_b,
    exe_b.length(),
    argv_b,
    argv_b.length(),
    argv.length(),
    cwd_b,
    cwd_b.length(),
    env_b,
    env_b.length(),
    env_pairs.length(),
    timeout_ms,
  )
  @utf8.decode_lossy(res[:])
}

///|
extern "C" fn c_fd_set_nonblock(fd : Int) -> Int = "emoon_ffi_fd_set_nonblock"

///|
extern "C" fn c_fd_read(fd : Int, max_bytes : Int) -> Bytes = "emoon_ffi_fd_read"

///|
#borrow(data)
extern "C" fn c_fd_write(fd : Int, data : Bytes, len : Int) -> Int = "emoon_ffi_fd_write"

///|
extern "C" fn c_fd_close(fd : Int) -> Int = "emoon_ffi_fd_close"

///|
#borrow(path)
extern "C" fn c_open_file(path : Bytes, len : Int, flags : Int, mode : Int) -> Int = "emoon_ffi_open_file"

///|
#borrow(path)
extern "C" fn c_chmod_path(path : Bytes, len : Int, mode : Int) -> Int = "emoon_ffi_chmod_path"

///|
#borrow(path, data)
extern "C" fn c_write_file_mode(path : Bytes, path_len : Int, data : Bytes, data_len : Int, mode : Int) -> Int = "emoon_ffi_write_file_mode"

///|
#borrow(path)
extern "C" fn c_mkdir_mode(path : Bytes, len : Int, mode : Int) -> Int = "emoon_ffi_mkdir_mode"

///|
extern "C" fn c_fd_sync(fd : Int) -> Int = "emoon_ffi_fd_sync"

///|
extern "C" fn c_fd_truncate(fd : Int, size : Int64) -> Int = "emoon_ffi_fd_truncate"

///|
extern "C" fn c_fd_stat_json(fd : Int) -> Bytes = "emoon_ffi_fd_stat_json"

///|
extern "C" fn c_fd_pread_b64(fd : Int, position : Int64, max_bytes : Int) -> Bytes = "emoon_ffi_fd_pread_b64"

///|
#borrow(b64)
extern "C" fn c_fd_pwrite_b64(fd : Int, position : Int64, b64 : Bytes, len : Int) -> Int = "emoon_ffi_fd_pwrite_b64"

///|
#borrow(path)
extern "C" fn c_readlink_path(path : Bytes, len : Int) -> Bytes = "emoon_ffi_readlink_path"

///|
pub fn fd_set_nonblock(fd : Int) -> Bool {
  c_fd_set_nonblock(fd) == 0
}

///|
/// Non-blocking read from a local FD >= 3.
/// Returns `"D" + data` on read, `"A"` on EAGAIN, `"E"` on EOF, `"X"` on error.
pub fn fd_read_nonblock(fd : Int, max_bytes? : Int = 65536) -> String {
  let b = c_fd_read(fd, max_bytes)
  if b.length() == 0 {
    "X"
  } else {
    @utf8.decode_lossy(b[:])
  }
}

///|
pub fn fd_write_all(fd : Int, text : String) -> Bool {
  let b = @utf8.encode(text)
  c_fd_write(fd, b, b.length()) == 0
}

///|
pub fn fd_close(fd : Int) -> Bool {
  c_fd_close(fd) == 0
}

///|
/// Open a file synchronously. `flags` is the portable bitmask documented in
/// `posix_os_helpers.c` (1 write, 2 read-write, 4 create, 8 exclusive,
/// 16 truncate, 32 append). Returns `"ok:<fd>"` or `"err:<code>"`.
pub fn open_file_sync(path : String, flags : Int, mode : Int) -> String {
  let b = @utf8.encode(path)
  let fd = c_open_file(b, b.length(), flags, mode)
  if fd >= 0 {
    "ok:" + fd.to_string()
  } else if fd == -1001 {
    "err:EEXIST"
  } else if fd == -1002 {
    "err:ENOENT"
  } else if fd == -1003 {
    "err:EACCES"
  } else if fd == -1004 {
    "err:EISDIR"
  } else {
    "err:EIO"
  }
}

///|
pub fn fd_sync(fd : Int) -> Bool {
  c_fd_sync(fd) == 0
}

///|
pub fn fd_truncate(fd : Int, size : Int64) -> Bool {
  c_fd_truncate(fd, size) == 0
}

///|
pub fn fd_stat_json(fd : Int) -> String {
  let res = c_fd_stat_json(fd)
  @utf8.decode_lossy(res[:])
}

///|
pub fn fd_pread_b64(fd : Int, position : Int64, max_bytes : Int) -> String {
  let res = c_fd_pread_b64(fd, position, max_bytes)
  @utf8.decode_lossy(res[:])
}

///|
/// Positional write (pwrite); returns bytes written, or a negative errno.
pub fn fd_pwrite_b64(fd : Int, position : Int64, b64 : String) -> Int {
  let b = @utf8.encode(b64)
  c_fd_pwrite_b64(fd, position, b, b.length())
}

///|
pub fn readlink_sync(path : String) -> String? {
  let b = @utf8.encode(path)
  let res = c_readlink_path(b, b.length())
  let s = @utf8.decode_lossy(res[:])
  if s.length() > 1 && s.has_prefix("1") {
    Some(s[1:].to_string())
  } else {
    None
  }
}

///|
#borrow(exe, packed_argv, cwd, packed_env)
extern "C" fn c_spawn_async(
  exe : Bytes,
  exe_len : Int,
  packed_argv : Bytes,
  argv_len : Int,
  argc : Int,
  cwd : Bytes,
  cwd_len : Int,
  packed_env : Bytes,
  env_len : Int,
  envc : Int,
  use_stdin_pipe : Int,
  use_ipc : Int,
) -> Bytes = "emoon_ffi_spawn_async"

///|
extern "C" fn c_waitpid_nonblock(pid : Int) -> Bytes = "emoon_ffi_waitpid_nonblock"

///|
extern "C" fn c_kill_pid(pid : Int, sig : Int) -> Int = "emoon_ffi_kill_pid"

///|
pub fn spawn_async_json(
  exe : String,
  argv : Array[String],
  cwd : String,
  env_pairs : Array[String],
  use_stdin_pipe : Bool,
  use_ipc : Bool,
) -> String {
  let exe_b = @utf8.encode(exe)
  let argv_b = pack_nul_strings(argv)
  let cwd_b = @utf8.encode(cwd)
  let env_b = pack_nul_strings(env_pairs)
  let res = c_spawn_async(
    exe_b,
    exe_b.length(),
    argv_b,
    argv_b.length(),
    argv.length(),
    cwd_b,
    cwd_b.length(),
    env_b,
    env_b.length(),
    env_pairs.length(),
    if use_stdin_pipe { 1 } else { 0 },
    if use_ipc { 1 } else { 0 },
  )
  @utf8.decode_lossy(res[:])
}

///|
pub fn waitpid_nonblock_json(pid : Int) -> String {
  let res = c_waitpid_nonblock(pid)
  @utf8.decode_lossy(res[:])
}

///|
pub fn kill_pid(pid : Int, sig : Int) -> Bool {
  c_kill_pid(pid, sig) == 0
}

///|
extern "C" fn c_fd_read_b64(fd : Int, max_bytes : Int) -> Bytes = "emoon_ffi_fd_read_b64"

///|
#borrow(b64)
extern "C" fn c_fd_write_b64(fd : Int, b64 : Bytes, len : Int) -> Int = "emoon_ffi_fd_write_b64"

///|
#borrow(path)
extern "C" fn c_read_file_b64(path : Bytes, len : Int) -> Bytes = "emoon_ffi_read_file_b64"

///|
#borrow(host)
extern "C" fn c_tcp_connect(
  host : Bytes,
  host_len : Int,
  port : Int,
  timeout_ms : Int,
) -> Bytes = "emoon_ffi_tcp_connect"

///|
/// Binary-safe non-blocking read from a local FD >= 3.
/// Returns `"D" + base64` on read, `"A"` on EAGAIN, `"E"` on EOF, `"X"` on error.
pub fn fd_read_nonblock_b64(fd : Int, max_bytes? : Int = 65536) -> String {
  let b = c_fd_read_b64(fd, max_bytes)
  if b.length() == 0 {
    "X"
  } else {
    @utf8.decode_lossy(b[:])
  }
}

///|
pub fn fd_write_all_b64(fd : Int, b64 : String) -> Bool {
  let b = @utf8.encode(b64)
  c_fd_write_b64(fd, b, b.length()) == 0
}

///|
pub fn read_file_b64(path : String) -> String? {
  let b = @utf8.encode(path)
  let res = c_read_file_b64(b, b.length())
  if res.length() == 0 {
    return None
  }
  let s = @utf8.decode_lossy(res[:])
  if s.has_prefix("1") {
    Some(s[1:].to_string())
  } else {
    None
  }
}

///|
pub fn tcp_connect_json(
  host : String,
  port : Int,
  timeout_ms? : Int = 5000,
) -> String {
  let hb = @utf8.encode(host)
  let res = c_tcp_connect(hb, hb.length(), port, timeout_ms)
  @utf8.decode_lossy(res[:])
}

///|
#borrow(host)
extern "C" fn c_tcp_listen(host : Bytes, host_len : Int, port : Int, backlog : Int) -> Bytes = "emoon_ffi_tcp_listen"

///|
extern "C" fn c_tcp_accept(id : Int) -> Int = "emoon_ffi_tcp_accept"

///|
extern "C" fn c_tcp_listener_close(id : Int) -> Int = "emoon_ffi_tcp_listener_close"

///|
pub fn tcp_listen_json(host : String, port : Int, backlog : Int) -> String {
  let hb = @utf8.encode(host)
  let res = c_tcp_listen(hb, hb.length(), port, backlog)
  @utf8.decode_lossy(res[:])
}

///|
pub fn tcp_accept_fd(id : Int) -> Int {
  c_tcp_accept(id)
}

///|
pub fn tcp_listener_close(id : Int) -> Bool {
  c_tcp_listener_close(id) == 0
}

///|
#borrow(alg, data)
extern "C" fn c_hash_hex(
  alg : Bytes,
  alg_len : Int,
  data : Bytes,
  data_len : Int,
) -> Bytes = "emoon_ffi_hash_hex"

///|
#borrow(alg, key, data)
extern "C" fn c_hmac_hex(
  alg : Bytes,
  alg_len : Int,
  key : Bytes,
  key_len : Int,
  data : Bytes,
  data_len : Int,
) -> Bytes = "emoon_ffi_hmac_hex"

///|
#borrow(alg, pass, salt)
extern "C" fn c_pbkdf2_hex(
  alg : Bytes,
  alg_len : Int,
  pass : Bytes,
  pass_len : Int,
  salt : Bytes,
  salt_len : Int,
  iterations : Int,
  keylen : Int,
) -> Bytes = "emoon_ffi_pbkdf2_hex"

///|
#borrow(key, iv, aad, input, tag_in)
extern "C" fn c_aes_gcm(
  encrypt : Int,
  key : Bytes,
  key_len : Int,
  iv : Bytes,
  iv_len : Int,
  aad : Bytes,
  aad_len : Int,
  input : Bytes,
  input_len : Int,
  tag_in : Bytes,
  tag_len : Int,
) -> Bytes = "emoon_ffi_aes_gcm"

///|
#borrow(key, iv, input)
extern "C" fn c_aes_cbc(
  encrypt : Int,
  key : Bytes,
  key_len : Int,
  iv : Bytes,
  iv_len : Int,
  input : Bytes,
  input_len : Int,
) -> Bytes = "emoon_ffi_aes_cbc"

///|
#borrow(app_name)
extern "C" fn c_safe_storage_status(
  app_name : Bytes,
  app_name_len : Int,
) -> Bytes = "emoon_ffi_safe_storage_status"

///|
#borrow(app_name, plain)
extern "C" fn c_safe_storage_encrypt(
  app_name : Bytes,
  app_name_len : Int,
  plain : Bytes,
  plain_len : Int,
) -> Bytes = "emoon_ffi_safe_storage_encrypt"

///|
#borrow(app_name, cipher)
extern "C" fn c_safe_storage_decrypt(
  app_name : Bytes,
  app_name_len : Int,
  cipher : Bytes,
  cipher_len : Int,
) -> Bytes = "emoon_ffi_safe_storage_decrypt"

///|
#borrow(method_b, url_b, headers_b, body_b)
extern "C" fn c_http_start(
  method_b : Bytes,
  method_len : Int,
  url_b : Bytes,
  url_len : Int,
  headers_b : Bytes,
  headers_len : Int,
  body_b : Bytes,
  body_len : Int,
  timeout_ms : Int,
  follow_redirects : Int,
) -> Int = "emoon_ffi_http_start"

///|
extern "C" fn c_http_poll(req_id : Int) -> Bytes = "emoon_ffi_http_poll"

///|
extern "C" fn c_http_abort(req_id : Int) -> Int = "emoon_ffi_http_abort"

///|
pub fn hash_hex(alg : String, data : Bytes) -> String {
  let a = @utf8.encode(alg)
  let b = c_hash_hex(a, a.length(), data, data.length())
  @utf8.decode_lossy(b[:])
}

///|
pub fn hmac_hex(alg : String, key : Bytes, data : Bytes) -> String {
  let a = @utf8.encode(alg)
  let b = c_hmac_hex(a, a.length(), key, key.length(), data, data.length())
  @utf8.decode_lossy(b[:])
}

///|
pub fn pbkdf2_hex(
  alg : String,
  pass : Bytes,
  salt : Bytes,
  iterations : Int,
  keylen : Int,
) -> String {
  let a = @utf8.encode(alg)
  let b = c_pbkdf2_hex(
    a,
    a.length(),
    pass,
    pass.length(),
    salt,
    salt.length(),
    iterations,
    keylen,
  )
  @utf8.decode_lossy(b[:])
}

///|
pub fn aes_gcm_json(
  encrypt : Bool,
  key : Bytes,
  iv : Bytes,
  aad : Bytes,
  input : Bytes,
  tag : Bytes,
) -> String {
  let b = c_aes_gcm(
    if encrypt { 1 } else { 0 },
    key,
    key.length(),
    iv,
    iv.length(),
    aad,
    aad.length(),
    input,
    input.length(),
    tag,
    tag.length(),
  )
  @utf8.decode_lossy(b[:])
}

///|
pub fn aes_cbc_json(
  encrypt : Bool,
  key : Bytes,
  iv : Bytes,
  input : Bytes,
) -> String {
  let b = c_aes_cbc(
    if encrypt { 1 } else { 0 },
    key,
    key.length(),
    iv,
    iv.length(),
    input,
    input.length(),
  )
  @utf8.decode_lossy(b[:])
}

///|
pub fn safe_storage_status_json(app_name : String) -> String {
  let a = @utf8.encode(app_name)
  let b = c_safe_storage_status(a, a.length())
  @utf8.decode_lossy(b[:])
}

///|
pub fn safe_storage_encrypt_json(app_name : String, plain : Bytes) -> String {
  let a = @utf8.encode(app_name)
  let b = c_safe_storage_encrypt(a, a.length(), plain, plain.length())
  @utf8.decode_lossy(b[:])
}

///|
pub fn safe_storage_decrypt_json(app_name : String, cipher : Bytes) -> String {
  let a = @utf8.encode(app_name)
  let b = c_safe_storage_decrypt(a, a.length(), cipher, cipher.length())
  @utf8.decode_lossy(b[:])
}

///|
pub fn http_start(
  method_ : String,
  url : String,
  headers_json : String,
  body : Bytes,
  timeout_ms : Int,
  follow_redirects : Bool,
) -> Int {
  let m = @utf8.encode(method_)
  let u = @utf8.encode(url)
  let h = @utf8.encode(headers_json)
  c_http_start(
    m,
    m.length(),
    u,
    u.length(),
    h,
    h.length(),
    body,
    body.length(),
    timeout_ms,
    if follow_redirects { 1 } else { 0 },
  )
}

///|
pub fn http_poll_json(req_id : Int) -> String {
  let b = c_http_poll(req_id)
  @utf8.decode_lossy(b[:])
}

///|
pub fn http_abort(req_id : Int) -> Bool {
  c_http_abort(req_id) == 0
}

///|
extern "C" fn c_http_wake_fd() -> Int = "emoon_ffi_http_wake_fd"

///|
#borrow(packed_fds)
extern "C" fn c_wait_io(
  packed_fds : Bytes,
  count : Int,
  timeout_ms : Int,
) -> Int = "emoon_ffi_wait_io"

///|
/// Return the read end of the background HTTP completion wake pipe (-1 when
/// unavailable). The descriptor is owned by the host FFI and must not be closed
/// by callers.
pub fn http_wake_fd() -> Int {
  c_http_wake_fd()
}

///|
/// Block in POSIX `poll()` until any of the first `count` descriptors in `fds`
/// becomes readable, a background HTTP worker completes (wake pipe), or
/// `timeout_ms` elapses. Returns the number of caller descriptors that became
/// ready, 0 on timeout/wake-only, or -1 on error.
pub fn wait_io(fds : FixedArray[Int], count : Int, timeout_ms : Int) -> Int {
  let n = if count < 0 {
    0
  } else if count > fds.length() {
    fds.length()
  } else {
    count
  }
  let bytes : Array[Byte] = []
  for i = 0; i < n; i = i + 1 {
    let v = fds[i]
    bytes.push((v & 0xff).to_byte())
    bytes.push(((v >> 8) & 0xff).to_byte())
    bytes.push(((v >> 16) & 0xff).to_byte())
    bytes.push(((v >> 24) & 0xff).to_byte())
  }
  c_wait_io(Bytes::from_array(bytes), n, timeout_ms)
}

///|
/// Owned snapshot of a one-way Main notification delivered to the owner.
pub(all) struct IpcNotification {
  window : Int
  document : UInt64
  send_id : UInt64
  channel : String
  args : String
}

///|
/// Owned snapshot of a Main result. Success conveys no authority.
pub(all) struct InvokeReply {
  window : Int
  document : UInt64
  request : UInt64
  success : Bool
  bytes : Bytes
}

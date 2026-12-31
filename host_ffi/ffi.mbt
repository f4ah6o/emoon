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

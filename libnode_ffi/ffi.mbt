///|
/// Context kind inside a Window V8 Isolate (no Node environment).
#derive(Eq)
pub(all) enum ContextKind {
  Preload
  Renderer
}

///|
fn ContextKind::to_int(self : ContextKind) -> Int {
  match self {
    Preload => 1
    Renderer => 2
  }
}

///|
/// Opaque handle to a per-window V8-only Isolate.
#derive(Eq)
pub struct V8Isolate {
  raw : UInt64
}

///|
/// Opaque handle to a V8 Context (Preload or Renderer).
#derive(Eq)
pub struct V8Context {
  raw : UInt64
  kind : ContextKind
}

///|
/// Construct a zero-handle placeholder V8Isolate for non-V8 window backends.
pub fn V8Isolate::empty() -> V8Isolate {
  { raw: 0UL }
}

///|
/// Construct a zero-handle placeholder V8Context for non-V8 renderer backends.
pub fn V8Context::empty(kind : ContextKind) -> V8Context {
  { raw: 0UL, kind }
}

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
extern "C" fn c_should_run_as_node() -> Int = "emoon_ffi_should_run_as_node"

///|
#borrow(path)
extern "C" fn c_real_path(path : Bytes, len : Int) -> Bytes = "emoon_ffi_real_path"

///|
/// Resolve an existing host path to its canonical absolute path without
/// exposing it to any isolated realm. Returns None when resolution fails.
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
#borrow(packed_argv)
extern "C" fn c_run_as_node_cli(
  packed_argv : Bytes,
  packed_len : Int,
  argc : Int,
) -> Int = "emoon_ffi_run_as_node_cli"

///|
extern "C" fn c_platform_init(threads : Int) -> Int = "emoon_ffi_platform_init"

///|
extern "C" fn c_platform_shutdown() -> Int = "emoon_ffi_platform_shutdown"

///|
extern "C" fn c_isolate_create() -> UInt64 = "emoon_ffi_isolate_create"

///|
extern "C" fn c_isolate_destroy(iso : UInt64) -> Int = "emoon_ffi_isolate_destroy"

///|
extern "C" fn c_context_create(iso : UInt64, kind : Int) -> UInt64 = "emoon_ffi_context_create"

///|
extern "C" fn c_context_revoke_handles(ctx : UInt64) -> Int = "emoon_ffi_context_revoke_handles"

///|
extern "C" fn c_context_destroy(ctx : UInt64) -> Int = "emoon_ffi_context_destroy"

///|
extern "C" fn c_perform_microtask_checkpoint(iso : UInt64) -> Int = "emoon_ffi_perform_microtask_checkpoint"

///|
#borrow(api_key, desc_json)
extern "C" fn c_context_bridge_expose(
  preload_ctx : UInt64,
  renderer_ctx : UInt64,
  api_key : Bytes,
  api_key_len : Int,
  desc_json : Bytes,
  desc_json_len : Int,
) -> Int = "emoon_ffi_context_bridge_expose"

///|
extern "C" fn c_shim_version() -> Bytes = "emoon_ffi_shim_version"

///|
pub fn should_run_as_node() -> Bool {
  c_should_run_as_node() != 0
}

///|
/// Execute embedded libnode in Node CLI mode (`node::Start(argc, argv)`),
/// preserving empty-string arguments and returning the exact process exit code.
pub fn run_as_node_cli(args : Array[String]) -> Int {
  let buf : Array[Byte] = []
  for arg in args {
    let encoded = @utf8.encode(arg)
    for b in encoded {
      buf.push(b)
    }
    buf.push(b'\x00')
  }
  let packed = Bytes::from_array(buf)
  c_run_as_node_cli(packed, packed.length(), args.length())
}

///|
pub fn shim_version() -> String {
  let bytes = c_shim_version()
  @utf8.decode_lossy(bytes[:])
}

///|
pub fn platform_init(threads? : Int = 4) -> Result[Unit, String] {
  let code = c_platform_init(threads)
  if code == 0 {
    Ok(())
  } else {
    Err("emoon_node_platform_init failed with status " + code.to_string())
  }
}

///|
pub fn platform_shutdown() -> Result[Unit, String] {
  let code = c_platform_shutdown()
  if code == 0 {
    Ok(())
  } else {
    Err("emoon_node_platform_shutdown failed with status " + code.to_string())
  }
}

///|
pub fn isolate_create() -> Result[V8Isolate, String] {
  let raw = c_isolate_create()
  if raw == 0UL {
    Err("emoon_v8_isolate_create failed (platform not initialized?)")
  } else {
    Ok({ raw, })
  }
}

///|
pub fn V8Isolate::destroy(self : V8Isolate) -> Result[Unit, String] {
  if self.raw == 0UL {
    return Ok(())
  }
  let code = c_isolate_destroy(self.raw)
  if code == 0 {
    Ok(())
  } else {
    Err("emoon_v8_isolate_destroy failed with status " + code.to_string())
  }
}

///|
pub fn V8Isolate::create_context(
  self : V8Isolate,
  kind : ContextKind,
) -> Result[V8Context, String] {
  if self.raw == 0UL {
    return Err("emoon_v8_context_create called on empty V8Isolate")
  }
  let raw = c_context_create(self.raw, kind.to_int())
  if raw == 0UL {
    Err("emoon_v8_context_create failed")
  } else {
    Ok({ raw, kind })
  }
}

///|
pub fn V8Isolate::perform_microtask_checkpoint(
  self : V8Isolate,
) -> Result[Unit, String] {
  if self.raw == 0UL {
    return Ok(())
  }
  let code = c_perform_microtask_checkpoint(self.raw)
  if code == 0 {
    Ok(())
  } else {
    Err("emoon_v8_perform_microtask_checkpoint failed with status " + code.to_string())
  }
}

///|
#borrow(handler)
extern "C" fn c_install_measure(
  ctx : UInt64,
  handler : (String) -> String,
  invoke : FuncRef[((String) -> String, Bytes) -> Bytes],
) -> Int = "emoon_ffi_install_measure"

///|
pub fn V8Context::install_measure(self : V8Context, handler : (String) -> String) -> Bool {
  if self.raw == 0UL {
    return false
  }
  c_install_measure(self.raw, handler, (f, b) => @utf8.encode(f(@utf8.decode_lossy(b[:])))) == 0
}

///|
pub fn V8Context::revoke_handles(self : V8Context) -> Result[Unit, String] {
  if self.raw == 0UL {
    return Ok(())
  }
  let code = c_context_revoke_handles(self.raw)
  if code == 0 {
    Ok(())
  } else {
    Err("emoon_v8_context_revoke_handles failed with status " + code.to_string())
  }
}

///|
pub fn V8Context::destroy(self : V8Context) -> Result[Unit, String] {
  if self.raw == 0UL {
    return Ok(())
  }
  let code = c_context_destroy(self.raw)
  if code == 0 {
    Ok(())
  } else {
    Err("emoon_v8_context_destroy failed with status " + code.to_string())
  }
}

///|
pub fn context_bridge_expose(
  preload : V8Context,
  renderer : V8Context,
  api_key : String,
  descriptor_json : String,
) -> Result[Unit, String] {
  if preload.raw == 0UL || renderer.raw == 0UL {
    return Err("emoon_v8_context_bridge_expose called on empty V8Context")
  }
  let key_bytes = @utf8.encode(api_key)
  let desc_bytes = @utf8.encode(descriptor_json)
  let code = c_context_bridge_expose(
    preload.raw,
    renderer.raw,
    key_bytes,
    key_bytes.length(),
    desc_bytes,
    desc_bytes.length(),
  )
  if code == 0 {
    Ok(())
  } else {
    Err("emoon_v8_context_bridge_expose failed with status " + code.to_string())
  }
}

///|
#borrow(source, filename)
extern "C" fn c_eval_script(
  ctx : UInt64,
  source : Bytes,
  source_len : Int,
  filename : Bytes,
  filename_len : Int,
) -> Int = "emoon_ffi_eval_script"

///|
pub fn V8Context::eval_script(
  self : V8Context,
  source : String,
  filename : String,
) -> Result[Unit, String] {
  if self.raw == 0UL {
    return Err("emoon_v8_eval_script called on empty V8Context")
  }
  let src_bytes = @utf8.encode(source)
  let name_bytes = @utf8.encode(filename)
  let code = c_eval_script(
    self.raw,
    src_bytes,
    src_bytes.length(),
    name_bytes,
    name_bytes.length(),
  )
  if code == 0 {
    Ok(())
  } else {
    Err("emoon_v8_eval_script failed with status " + code.to_string())
  }
}

///|
#borrow(source, specifier)
extern "C" fn c_eval_module(
  ctx : UInt64,
  source : Bytes,
  source_len : Int,
  specifier : Bytes,
  specifier_len : Int,
) -> Int = "emoon_ffi_eval_module"

///|
pub fn V8Context::eval_module(
  self : V8Context,
  source : String,
  specifier : String,
) -> Result[Unit, String] {
  if self.raw == 0UL {
    return Err("emoon_v8_eval_module called on empty V8Context")
  }
  let src_bytes = @utf8.encode(source)
  let name_bytes = @utf8.encode(specifier)
  let code = c_eval_module(
    self.raw,
    src_bytes,
    src_bytes.length(),
    name_bytes,
    name_bytes.length(),
  )
  if code == 0 {
    Ok(())
  } else {
    Err("emoon_v8_eval_module failed with status " + code.to_string())
  }
}

///|
#borrow(parent, specifier, url, source)
extern "C" fn c_module_register(
  ctx : UInt64,
  parent : Bytes,
  parent_len : Int,
  specifier : Bytes,
  specifier_len : Int,
  url : Bytes,
  url_len : Int,
  source : Bytes,
  source_len : Int,
) -> Int = "emoon_ffi_module_register"

///|
/// Register a trusted canonical module body and the exact parent/specifier edge
/// used to reach it. The owner performs URL resolution before registration.
pub fn V8Context::register_module(
  self : V8Context,
  parent : String,
  specifier : String,
  url : String,
  source : String,
) -> Result[Unit, String] {
  if self.raw == 0UL {
    return Err("emoon_node_module_register called on empty V8Context")
  }
  let parent_bytes = @utf8.encode(parent)
  let specifier_bytes = @utf8.encode(specifier)
  let url_bytes = @utf8.encode(url)
  let source_bytes = @utf8.encode(source)
  let code = c_module_register(
    self.raw,
    parent_bytes,
    parent_bytes.length(),
    specifier_bytes,
    specifier_bytes.length(),
    url_bytes,
    url_bytes.length(),
    source_bytes,
    source_bytes.length(),
  )
  if code == 0 {
    Ok(())
  } else {
    Err("emoon_node_module_register failed with status " + code.to_string())
  }
}

///|
/// Opaque handle to a running Main Node.js Environment on the dedicated Node thread.
#derive(Eq)
pub struct NodeEnv {
  raw : UInt64
}

///|
#borrow(exec_path, entry, user_data, bootstrap)
extern "C" fn c_node_env_start(
  exec_path : Bytes,
  exec_path_len : Int,
  entry : Bytes,
  entry_len : Int,
  user_data : Bytes,
  user_data_len : Int,
  bootstrap : Bytes,
  bootstrap_len : Int,
) -> UInt64 = "emoon_ffi_node_env_start"

///|
extern "C" fn c_node_env_shutdown(env : UInt64) -> Int = "emoon_ffi_node_env_shutdown"

///|
/// Start the embedded libnode Main Environment executing `entry_specifier` (e.g. `package.json.main`).
pub fn node_env_start(
  exec_path : String,
  entry_specifier : String,
  user_data_dir : String,
  bootstrap : String,
) -> Result[NodeEnv, String] {
  let exec_b = @utf8.encode(exec_path)
  let entry_b = @utf8.encode(entry_specifier)
  let ud_b = @utf8.encode(user_data_dir)
  let boot = @utf8.encode(bootstrap)
  let raw = c_node_env_start(
    exec_b,
    exec_b.length(),
    entry_b,
    entry_b.length(),
    ud_b,
    ud_b.length(),
    boot,
    boot.length(),
  )
  if raw == 0UL {
    Err("emoon_node_env_start failed (static libnode.a not linked or entry execution failed)")
  } else {
    Ok({ raw, })
  }
}

///|
pub fn NodeEnv::shutdown(self : NodeEnv) -> Result[Unit, String] {
  let code = c_node_env_shutdown(self.raw)
  if code == 0 {
    Ok(())
  } else {
    Err("emoon_node_env_shutdown failed with status " + code.to_string())
  }
}

///|
extern "C" fn c_node_env_wait(env : UInt64) -> Int = "emoon_ffi_node_env_wait"

///|
/// Consume the worker handle after natural loop completion.
pub fn NodeEnv::wait(self : NodeEnv) -> Int {
  c_node_env_wait(self.raw)
}

///|
#borrow(handler)
extern "C" fn c_wait_dispatch(
  env : UInt64,
  handler : (String) -> Int,
  invoke : FuncRef[((String) -> Int, Bytes) -> Int],
) -> Int = "emoon_ffi_wait_dispatch"

///|
/// Consume the worker while servicing window requests on the calling thread.
pub fn NodeEnv::wait_dispatch(self : NodeEnv, handler : (String) -> Int) -> Int {
  c_wait_dispatch(self.raw, handler, (f, b) => f(@utf8.decode_lossy(b[:])))
}

///|
#borrow(handler, pump)
extern "C" fn c_wait_dispatch_pump(
  env : UInt64,
  handler : (String) -> Int,
  invoke : FuncRef[((String) -> Int, Bytes) -> Int],
  pump : (String) -> Int,
  pump_invoke : FuncRef[((String) -> Int, Bytes) -> Int],
) -> Int = "emoon_ffi_wait_dispatch_pump"

///|
/// Consume the worker while servicing synchronous window requests and calling
/// the non-blocking owner pump while Main is idle between requests.
pub fn NodeEnv::wait_dispatch_pump(
  self : NodeEnv,
  handler : (String) -> Int,
  pump : (String) -> Int,
) -> Int {
  c_wait_dispatch_pump(
    self.raw,
    handler,
    (f, b) => f(@utf8.decode_lossy(b[:])),
    pump,
    (f, b) => f(@utf8.decode_lossy(b[:])),
  )
}

///|
extern "C" fn c_wait_dispatch_pump_replies(
  env : UInt64,
  handler : (String) -> Int,
  invoke : FuncRef[((String) -> Int, Bytes) -> Int],
  recipient : (InvokeReply) -> Unit,
  deliver : FuncRef[((InvokeReply) -> Unit, Int, UInt64, UInt64, Int, Bytes) -> Int],
  pump : (String) -> Int,
  pump_invoke : FuncRef[((String) -> Int, Bytes) -> Int],
) -> Int = "emoon_ffi_wait_dispatch_pump_replies"

///|
/// Consume the worker while servicing synchronous window requests, delivering
/// asynchronous main replies, and calling the non-blocking owner pump.
pub fn NodeEnv::wait_dispatch_pump_replies(
  self : NodeEnv,
  handler : (String) -> Int,
  recipient : (InvokeReply) -> Unit,
  pump : (String) -> Int,
) -> Int {
  c_wait_dispatch_pump_replies(
    self.raw,
    handler,
    (f, b) => f(@utf8.decode_lossy(b[:])),
    recipient,
    (f, window, document, request, success, bytes) => {
      f({ window, document, request, success: success == 1, bytes })
      0
    },
    pump,
    (f, b) => f(@utf8.decode_lossy(b[:])),
  )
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
extern "C" fn c_wait_dispatch_notify(
  env : UInt64,
  handler : (String) -> Int,
  invoke : FuncRef[((String) -> Int, Bytes) -> Int],
  recipient : (InvokeReply) -> Unit,
  deliver : FuncRef[((InvokeReply) -> Unit, Int, UInt64, UInt64, Int, Bytes) -> Int],
  notifier : (IpcNotification) -> Unit,
  notify : FuncRef[((IpcNotification) -> Unit, Int, UInt64, UInt64, Bytes, Bytes) -> Int],
  pump : (String) -> Int,
  pump_invoke : FuncRef[((String) -> Int, Bytes) -> Int],
) -> Int = "emoon_ffi_wait_dispatch_notify"

///|
/// Consume the worker with synchronous dispatch, invoke replies, one-way
/// notifications, and the non-blocking owner pump.
pub fn NodeEnv::wait_dispatch_notify(
  self : NodeEnv,
  handler : (String) -> Int,
  recipient : (InvokeReply) -> Unit,
  notifier : (IpcNotification) -> Unit,
  pump : (String) -> Int,
) -> Int {
  c_wait_dispatch_notify(
    self.raw,
    handler,
    (f, b) => f(@utf8.decode_lossy(b[:])),
    recipient,
    (f, window, document, request, success, bytes) => {
      f({ window, document, request, success: success == 1, bytes })
      0
    },
    notifier,
    (f, window, document, send_id, channel, args) => {
      f({
        window,
        document,
        send_id,
        channel: @utf8.decode_lossy(channel[:]),
        args: @utf8.decode_lossy(args[:]),
      })
      0
    },
    pump,
    (f, b) => f(@utf8.decode_lossy(b[:])),
  )
}

///|
extern "C" fn c_current_document() -> UInt64 = "emoon_ffi_current_document"

///|
/// Native load token for the currently dispatching document (0 outside load).
pub fn current_document() -> UInt64 {
  c_current_document()
}

///|
#borrow(channel, args)
extern "C" fn c_stage_invoke(
  document : UInt64,
  channel : Bytes,
  channel_len : Int,
  args : Bytes,
  args_len : Int,
) -> UInt64 = "emoon_ffi_stage_invoke"

///|
/// Stage an invoke during the synchronous load dispatch. Returns the native
/// request ID on admission only.
pub fn stage_invoke(document : UInt64, channel : String, args : String) -> UInt64 {
  let c = @utf8.encode(channel)
  let a = @utf8.encode(args)
  c_stage_invoke(document, c, c.length(), a, a.length())
}

///|
#borrow(channel, args)
extern "C" fn c_stage_live_invoke(
  window : Int,
  document : UInt64,
  channel : Bytes,
  channel_len : Int,
  args : Bytes,
  args_len : Int,
) -> UInt64 = "emoon_ffi_stage_live_invoke"

///|
/// Stage an invoke for a committed document while the owner pump runs.
pub fn stage_live_invoke(
  window : Int,
  document : UInt64,
  channel : String,
  args : String,
) -> UInt64 {
  let c = @utf8.encode(channel)
  let a = @utf8.encode(args)
  c_stage_live_invoke(window, document, c, c.length(), a, a.length())
}

///|
extern "C" fn c_post_window_close(id : UInt64) -> Int = "emoon_ffi_post_window_close"

///|
/// Queue one native window-close request for asynchronous delivery to Main.
/// Returns true only when the current owner pump admitted the job. The ID is
/// passed to `globalThis.__emoonCloseWindow` as an exact JavaScript safe
/// integer; no IPC document is required.
pub fn post_window_close(id : UInt64) -> Bool {
  c_post_window_close(id) != 0
}

///|
extern "C" fn c_post_menu_quit(id : UInt64) -> Int = "emoon_ffi_post_menu_quit"

///|
/// Queue one native menu-quit accelerator for asynchronous delivery to Main.
/// Returns the native admission status: nonzero only when the current owner
/// pump admitted the job. The original native window ID is passed to
/// `globalThis.__emoonMenuQuit` as an exact JavaScript safe integer; no IPC
/// document is required.
pub fn post_menu_quit(id : UInt64) -> Int {
  c_post_menu_quit(id)
}

///|
extern "C" fn c_install_send_sync(ctx : UInt64, window_id : Int) -> Int = "emoon_ffi_install_send_sync"

///|
/// Install synchronous IPC host callback (`__emoonSendSync`) on a Preload Context.
pub fn V8Context::install_send_sync(self : V8Context, window_id : Int) -> Bool {
  if self.raw == 0UL {
    return false
  }
  c_install_send_sync(self.raw, window_id) == 0
}

///|
#borrow(source, filename)
extern "C" fn c_eval_json(
  ctx : UInt64,
  source : Bytes,
  len : Int,
  filename : Bytes,
  n : Int,
) -> Bytes = "emoon_ffi_eval_json"

///|
/// Returns None on failure or when the result has no JSON representation.
pub fn V8Context::eval_json(
  self : V8Context,
  source : String,
  filename : String,
) -> String? {
  if self.raw == 0UL {
    return None
  }
  let src = @utf8.encode(source)
  let name = @utf8.encode(filename)
  let bytes = c_eval_json(self.raw, src, src.length(), name, name.length())
  if bytes.length() == 0 { None } else { Some(@utf8.decode_lossy(bytes[:])) }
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

///|
#borrow(handler, recipient)
extern "C" fn c_wait_dispatch_replies(
  env : UInt64,
  handler : (String) -> Int,
  invoke : FuncRef[((String) -> Int, Bytes) -> Int],
  recipient : (InvokeReply) -> Unit,
  deliver : FuncRef[((InvokeReply) -> Unit, Int, UInt64, UInt64, Int, Bytes) -> Int],
) -> Int = "emoon_ffi_wait_dispatch_replies"

///|
/// Consume the worker and receive best-effort turns on the waiting thread.
/// Before settlement, verify current window, document, pending request and
/// channel policy against live owner state, including Main invalidations.
pub fn NodeEnv::wait_dispatch_replies(
  self : NodeEnv,
  handler : (String) -> Int,
  recipient : (InvokeReply) -> Unit,
) -> Int {
  c_wait_dispatch_replies(
    self.raw,
    handler,
    (f, b) => f(@utf8.decode_lossy(b[:])),
    recipient,
    (f, window, document, request, success, bytes) => {
      f({ window, document, request, success: success == 1, bytes })
      0
    },
  )
}

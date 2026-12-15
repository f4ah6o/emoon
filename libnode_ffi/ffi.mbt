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
extern "C" fn c_should_run_as_node() -> Int = "emoon_ffi_should_run_as_node"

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
  let code = c_perform_microtask_checkpoint(self.raw)
  if code == 0 {
    Ok(())
  } else {
    Err("emoon_v8_perform_microtask_checkpoint failed with status " + code.to_string())
  }
}

///|
pub fn V8Context::revoke_handles(self : V8Context) -> Result[Unit, String] {
  let code = c_context_revoke_handles(self.raw)
  if code == 0 {
    Ok(())
  } else {
    Err("emoon_v8_context_revoke_handles failed with status " + code.to_string())
  }
}

///|
pub fn V8Context::destroy(self : V8Context) -> Result[Unit, String] {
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
  let src = @utf8.encode(source)
  let name = @utf8.encode(filename)
  let bytes = c_eval_json(self.raw, src, src.length(), name, name.length())
  if bytes.length() == 0 { None } else { Some(@utf8.decode_lossy(bytes[:])) }
}

///|
/// Owned snapshot of a Main result. Success conveys no authority.
pub struct InvokeReply {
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

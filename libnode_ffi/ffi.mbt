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

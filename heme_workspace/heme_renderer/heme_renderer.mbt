///|
/// Pure MoonBit `f4ah6o/heme` Renderer backend adapter for `f4ah6o/emoon`.
///
/// Implements `@electron_v2.RendererBackend` using `@engine.Context` directly,
/// keeping 0 V8 Renderer contexts created and releasing all transient `JsHandle`
/// roots on every eval/callback boundary.
///
/// Phase E5 optimizations:
/// - Clones a pre-initialized `@js.Runtime` bootstrap template via
///   `@engine.Context::new()` (skipping repeated `init_atoms` & 13 builtin
///   installers after process-wide template warmup).
/// - Shares immutable `CompiledScript` ASTs across Main/Preload/Renderer realms
///   and document reloads via a bounded process-wide cache (max 64 entries).
/// - Lazily resolves `JSON.stringify` via `get_global`/`get_property` (zero JS
///   parse/eval at realm creation).
/// - Emits decomposed `EMOON_PROFILE` timing lines when `EMOON_STARTUP_PROFILE=1`.

///|
let startup_profile_flag : Ref[Bool?] = { val: None }

///|
let bootstrap_template_warmed : Ref[Bool] = { val: false }

///|
let compiled_script_cache : Map[String, @engine.CompiledScript] = {}

///|
let compiled_script_cache_max_entries : Int = 64

///|
let compiled_script_cache_min_bytes : Int = 1024

///|
let compiled_script_cache_max_bytes : Int = 524288

///|
pub fn startup_profile_enabled() -> Bool {
  match startup_profile_flag.val {
    Some(v) => v
    None => {
      let enabled = @env.get_env_var("EMOON_STARTUP_PROFILE") == Some("1")
      startup_profile_flag.val = Some(enabled)
      enabled
    }
  }
}

///|
pub fn startup_profile_now_ms() -> UInt64 {
  @libnode_ffi.now_ms()
}

///|
pub fn startup_profile_log(phase : String, detail : String) -> Unit {
  if startup_profile_enabled() {
    println("EMOON_PROFILE " + phase + " " + detail)
  }
}

///|
fn release_if_handle(ctx : @engine.Context, v : @engine.JsValue) -> Unit {
  match v {
    Object(h) | Array(h) | Function(h) | Symbol(h) | Exception(h) =>
      ctx.release_handle(h)
    _ => ()
  }
}

///|
fn format_engine_error(e : @engine.JsError) -> String {
  if e.stack.length() > 0 {
    e.stack
  } else if e.message.length() > 0 {
    e.name + ": " + e.message
  } else {
    e.name
  }
}

///|
fn resolve_json_stringify_handle(
  ctx : @engine.Context,
) -> Result[@engine.JsHandle, String] {
  try {
    let json_val = ctx.get_global("JSON")
    match json_val {
      Object(json_h) => {
        let fn_val = try {
          ctx.get_property(json_h, "stringify")
        } catch {
          @engine.EngineError(e) => {
            ctx.release_handle(json_h)
            return Err("heme: JSON.stringify lookup failed: " + format_engine_error(e))
          }
        }
        ctx.release_handle(json_h)
        match fn_val {
          Function(h) => Ok(h)
          other => {
            release_if_handle(ctx, other)
            Err("heme: JSON.stringify is not a function")
          }
        }
      }
      other => {
        release_if_handle(ctx, other)
        Err("heme: global JSON is not an object")
      }
    }
  } catch {
    @engine.EngineError(e) => Err("heme: JSON.stringify lookup failed: " + format_engine_error(e))
  }
}

///|
fn eval_with_compiled_cache(
  ctx : @engine.Context,
  source : String,
  filename : String,
) -> Result[Unit, String] {
  let profile = startup_profile_enabled()
  let src_len = source.length()
  let eligible = src_len >= compiled_script_cache_min_bytes &&
    src_len <= compiled_script_cache_max_bytes
  if eligible {
    match compiled_script_cache.get(source) {
      Some(compiled) => {
        let t0 = if profile { startup_profile_now_ms() } else { 0UL }
        try {
          let v = ctx.eval_compiled(compiled, filename~)
          release_if_handle(ctx, v)
          if profile {
            let eval_ms = startup_profile_now_ms() - t0
            startup_profile_log(
              "js.eval",
              "file=" + filename + " bytes=" + src_len.to_string() +
              " cache_hit=true parse_ms=0 eval_ms=" + eval_ms.to_string(),
            )
          }
          Ok(())
        } catch {
          @engine.EngineError(e) => Err(format_engine_error(e))
        }
      }
      None => {
        let t_parse0 = if profile { startup_profile_now_ms() } else { 0UL }
        let compiled = try {
          @engine.compile_script(source, filename~)
        } catch {
          @engine.EngineError(e) => return Err(format_engine_error(e))
        }
        let t_parse1 = if profile { startup_profile_now_ms() } else { 0UL }
        if compiled_script_cache.length() < compiled_script_cache_max_entries {
          compiled_script_cache.set(source, compiled)
        }
        try {
          let v = ctx.eval_compiled(compiled, filename~)
          release_if_handle(ctx, v)
          if profile {
            let t_eval1 = startup_profile_now_ms()
            let parse_ms = t_parse1 - t_parse0
            let eval_ms = t_eval1 - t_parse1
            startup_profile_log(
              "js.eval",
              "file=" + filename + " bytes=" + src_len.to_string() +
              " cache_hit=false parse_ms=" + parse_ms.to_string() +
              " eval_ms=" + eval_ms.to_string(),
            )
          }
          Ok(())
        } catch {
          @engine.EngineError(e) => Err(format_engine_error(e))
        }
      }
    }
  } else {
    let t0 = if profile { startup_profile_now_ms() } else { 0UL }
    try {
      let v = ctx.eval(source, filename~)
      release_if_handle(ctx, v)
      if profile && src_len >= 256 {
        let total_ms = startup_profile_now_ms() - t0
        startup_profile_log(
          "js.eval",
          "file=" + filename + " bytes=" + src_len.to_string() +
          " cache_hit=skip total_ms=" + total_ms.to_string(),
        )
      }
      Ok(())
    } catch {
      @engine.EngineError(e) => Err(format_engine_error(e))
    }
  }
}

///|
pub fn create_heme_renderer_realm() -> Result[@electron_v2.RendererRealm, String] {
  let profile = startup_profile_enabled()
  let mut warm_ms = 0UL
  let was_cold = !bootstrap_template_warmed.val
  if was_cold {
    let t_warm0 = if profile { startup_profile_now_ms() } else { 0UL }
    @engine.warm_bootstrap_template()
    bootstrap_template_warmed.val = true
    if profile {
      warm_ms = startup_profile_now_ms() - t_warm0
    }
  }
  let t_clone0 = if profile { startup_profile_now_ms() } else { 0UL }
  let ctx = @engine.Context::new()
  if profile {
    let clone_ms = startup_profile_now_ms() - t_clone0
    startup_profile_log(
      "realm.create",
      "cold_template=" + was_cold.to_string() +
      " runtime_builtins_ms=" + warm_ms.to_string() +
      " context_clone_ms=" + clone_ms.to_string(),
    )
  }
  let json_stringify_handle : Ref[@engine.JsHandle?] = { val: None }
  let ensure_json_stringify : () -> @engine.JsHandle? = fn() {
    match json_stringify_handle.val {
      Some(h) => Some(h)
      None =>
        match resolve_json_stringify_handle(ctx) {
          Ok(h) => {
            json_stringify_handle.val = Some(h)
            Some(h)
          }
          Err(_) => None
        }
    }
  }
  let measure_installed : Ref[Bool] = { val: false }
  let disposed : Ref[Bool] = { val: false }
  let install_host_fn : (String, (String) -> String) -> Bool = fn(name, handler) {
    if disposed.val || ctx.is_disposed() {
      return false
    }
    try {
      ctx.define_global_function(name, arity=1, fn(call) {
        let arg_str = if call.args.length() > 0 {
          match call.args[0] {
            String(s) => s
            Undefined => ""
            Null => "null"
            other =>
              try {
                call.ctx.format_value(other)
              } catch {
                _ => ""
              }
          }
        } else {
          ""
        }
        @engine.JsValue::String(handler(arg_str))
      })
      true
    } catch {
      _ => false
    }
  }
  Ok({
    backend_name: "heme",
    eval_script: fn(source, filename) {
      if disposed.val || ctx.is_disposed() {
        return Err("heme: renderer context disposed")
      }
      eval_with_compiled_cache(ctx, source, filename)
    },
    eval_module: fn(_source, specifier) {
      Err("heme: ES modules not yet supported in E1 renderer (" + specifier + ")")
    },
    register_module: fn(_parent, _specifier, _url, _source) {
      Ok(())
    },
    eval_json: fn(source, filename) {
      if disposed.val || ctx.is_disposed() {
        return None
      }
      let stringify_h = match ensure_json_stringify() {
        Some(h) => h
        None => return None
      }
      try {
        let v = ctx.eval(source, filename~)
        match v {
          Undefined => None
          _ => {
            let res = try {
              ctx.call_function(stringify_h, [v])
            } catch {
              _ => {
                release_if_handle(ctx, v)
                return None
              }
            }
            release_if_handle(ctx, v)
            match res {
              String(s) => Some(s)
              other => {
                release_if_handle(ctx, other)
                None
              }
            }
          }
        }
      } catch {
        _ => None
      }
    },
    install_measure: fn(handler) {
      if measure_installed.val || disposed.val || ctx.is_disposed() {
        return false
      }
      let ok = install_host_fn("__emoonMeasureSnapshot", handler)
      if ok {
        measure_installed.val = true
      }
      ok
    },
    install_host_function: install_host_fn,
    drain_microtasks: fn() {
      if disposed.val || ctx.is_disposed() {
        return Ok(())
      }
      try {
        ctx.drain_microtasks()
        Ok(())
      } catch {
        @engine.EngineError(e) => Err(format_engine_error(e))
      }
    },
    dispose: fn() {
      if !disposed.val {
        disposed.val = true
        match json_stringify_handle.val {
          Some(h) => {
            ctx.release_handle(h)
            json_stringify_handle.val = None
          }
          None => ()
        }
        ctx.dispose()
      }
    },
  })
}

///|
pub fn heme_renderer_backend() -> @electron_v2.RendererBackend {
  { name: "heme", create_realm: create_heme_renderer_realm }
}

///|
pub fn register_heme_renderer_backend() -> Unit {
  @electron_v2.register_renderer_backend(Some(heme_renderer_backend()))
}

///|
/// Register Pure MoonBit `f4ah6o/heme` for BOTH Preload and Renderer realms
/// (separate `@engine.Context` instances per document, 0 V8 window contexts).
pub fn register_heme_window_backends() -> Unit {
  let backend = heme_renderer_backend()
  @electron_v2.register_preload_backend(Some(backend))
  @electron_v2.register_renderer_backend(Some(backend))
}

///|
/// Pure MoonBit `f4ah6o/heme` Renderer backend adapter for `f4ah6o/emoon`.
///
/// Implements `@electron_v2.RendererBackend` using `@engine.Context` directly,
/// keeping 0 V8 Renderer contexts created and releasing all transient `JsHandle`
/// roots on every eval/callback boundary.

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
pub fn create_heme_renderer_realm() -> Result[@electron_v2.RendererRealm, String] {
  let ctx = @engine.Context::new()
  let json_stringify_handle : @engine.JsHandle = try {
    match ctx.eval("JSON.stringify", filename="<heme-init>") {
      Function(h) => h
      other => {
        release_if_handle(ctx, other)
        ctx.dispose()
        return Err("heme: JSON.stringify is not a function")
      }
    }
  } catch {
    @engine.EngineError(e) => {
      ctx.dispose()
      return Err("heme: init failed: " + format_engine_error(e))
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
      try {
        let v = ctx.eval(source, filename~)
        release_if_handle(ctx, v)
        Ok(())
      } catch {
        @engine.EngineError(e) => Err(format_engine_error(e))
      }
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
      try {
        let v = ctx.eval(source, filename~)
        match v {
          Undefined => None
          _ => {
            let res = try {
              ctx.call_function(json_stringify_handle, [v])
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
        ctx.release_handle(json_stringify_handle)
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

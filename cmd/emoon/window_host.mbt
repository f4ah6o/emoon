///|
/// Positive replies are managed window IDs. Zero means no dispatcher.
/// Fail closed until renderer execution is connected.
fn dispatch_window(rt : @electron_v2.ElectronV2Runtime, request : String) -> Int {
  let message = try {
    @json.parse(request)
  } catch {
    _ => return -1
  }
  match message {
    Array([String("create"), String(title), Number(w, ..), Number(h, ..)]) => {
      if w <= 0 || h <= 0 || w > 2147483647 || h > 2147483647 ||
        w != w.to_int().to_double() || h != h.to_int().to_double() {
        return -1
      }
      match rt.create_window(title, w, h) {
        Err(_) => -1
        Ok(id) => {
          println("emoon: managed window id=\{id} size=\{w.to_int()}x\{h.to_int()} count=\{rt.window_count()}")
          id.to_int()
        }
      }
    }
    Array([String("loadFile"), Number(n, ..), String(path), preload]) => {
      if n < 1 || n > 2147483647 || n != n.to_int().to_double() {
        return -1
      }
      let id = n.to_int().to_uint64()
      guard rt.vfs.get_utf8(path) is Some(html) else { return -2 }
      match preload {
        Null => ()
        String(script) => {
          let result = run_preload(rt, id, script)
          if result != 0 { return result }
        }
        _ => return -1
      }
      guard rt.window_set_html(id, html) is Ok(_) else { return -1 }
      guard rt.window_render_to_gpui(id) is Ok(commands) else { return -3 }
      println("emoon: submitted document id=\{id} commands=\{commands}")
      -4
    }
    _ => -1
  }
}

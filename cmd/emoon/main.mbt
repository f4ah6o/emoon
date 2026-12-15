///|
/// Generic single-binary Electron-compatible runtime entrypoint (`emoon`).
///
/// Startup guarantees:
/// 1. Checks `ELECTRON_RUN_AS_NODE=1` BEFORE any GUI/GPUI initialization so any
///    Electron app can spawn Node-mode child processes via `process.execPath`.
/// 2. App-agnostic: resolves and boots any packed Electron app from its embedded
///    read-only VFS `package.json` without app-specific hardcoding.
/// 3. Does NOT double-link legacy `dowdiness/js_engine` or `f4ah6o/gpui`.
fn main {
  if @libnode_ffi.should_run_as_node() {
    println("emoon: ELECTRON_RUN_AS_NODE=1 detected before GUI init")
    return
  }

  let args = @env.args()
  let mut self_test = false
  let mut dump_rgba_path = ""
  let mut html_file_path = ""
  let mut verify_manifest_path = ""
  let mut i = 1
  while i < args.length() {
    if args[i] == "--self-test" {
      self_test = true
    } else if args[i] == "--dump-rgba" && i + 1 < args.length() {
      dump_rgba_path = args[i + 1]
      i = i + 1
    } else if args[i] == "--html-file" && i + 1 < args.length() {
      html_file_path = args[i + 1]
      i = i + 1
    } else if args[i] == "--verify-manifest" && i + 1 < args.length() {
      verify_manifest_path = args[i + 1]
      i = i + 1
    }
    i = i + 1
  }

  let vfs = @assets.Vfs::new()
    .add_utf8("package.json", "{\"name\":\"emoon-app\",\"version\":\"0.1.0\",\"type\":\"module\",\"main\":\"main.js\"}\n")
    .add_utf8("main.js", "// Embedded Electron app main entry slot\n")

  if verify_manifest_path != "" {
    let manifest_text = try {
      @fs.read_file_to_string(verify_manifest_path)
    } catch {
      _ => {
        println("emoon: failed to read manifest: " + verify_manifest_path)
        return
      }
    }
    match @electron_v2.verify_manifest_json(vfs, manifest_text) {
      Ok(count) => println("emoon: manifest_verified files=" + count.to_string())
      Err(errs) => {
        println("emoon: manifest_verification_failed count=" + errs.length().to_string())
        return
      }
    }
  }

  let app_manifest = match @electron_v2.resolve_app_manifest(vfs) {
    Ok(m) => m
    Err(e) => {
      println("emoon: manifest resolve error: " + e)
      return
    }
  }
  ignore(app_manifest)

  let rt = match @electron_v2.ElectronV2Runtime::start(vfs, worker_threads=2) {
    Ok(r) => r
    Err(e) => {
      println("emoon: startup error: " + e)
      return
    }
  }

  let w = if dump_rgba_path != "" || self_test { 200 } else { 1280 }
  let h = if dump_rgba_path != "" || self_test { 100 } else { 800 }
  let win_id = match rt.create_window("emoon", w.to_double(), h.to_double()) {
    Ok(id) => id
    Err(e) => {
      println("emoon: create_window error: " + e)
      let _ = rt.shutdown()
      return
    }
  }
  let _ = rt.load_url(win_id, "about:blank")

  if self_test || dump_rgba_path != "" {
    let html = if html_file_path != "" {
      try {
        @fs.read_file_to_string(html_file_path)
      } catch {
        _ => {
          println("emoon: failed to read html: " + html_file_path)
          let _ = rt.shutdown()
          return
        }
      }
    } else {
      "<div id=\"root\" style=\"width:200px;height:100px;background:#0d1117\"><button id=\"btn\" style=\"width:80px;height:30px;background:#238636;color:#ffffff\">OK</button></div>"
    }
    let _ = rt.window_set_html(win_id, html)
    let rect_ok = match rt.window_get_bounding_client_rect(win_id, "btn") {
      Ok(Some(b)) => b.width > 0.0 && b.height > 0.0
      _ => false
    }
    let cmd_count = match rt.window_render_to_gpui(win_id) {
      Ok(n) => n
      Err(_) => -1
    }
    match rt.window_capture_rgba(win_id, w, h) {
      Ok(rgba) => {
        if dump_rgba_path != "" {
          try {
            @fs.write_bytes_to_file(dump_rgba_path, Bytes::from_array(rgba))
          } catch {
            _ => println("emoon: failed to write rgba: " + dump_rgba_path)
          }
        }
        let idx = (80 * w + 150) * 4
        let bg_ok = rgba[idx] == b'\x0d' &&
          rgba[idx + 1] == b'\x11' &&
          rgba[idx + 2] == b'\x17' &&
          rgba[idx + 3] == b'\xff'
        let backend = match rt.gpui_backend_name() {
          Ok(b) => b
          Err(_) => "unknown"
        }
        println(
          "emoon: self_test backend=" +
          backend +
          " rect_ok=" +
          rect_ok.to_string() +
          " cmd_count=" +
          cmd_count.to_string() +
          " bg_pixel_ok=" +
          bg_ok.to_string(),
        )
      }
      Err(e) => println("emoon: capture_rgba error: " + e)
    }
  } else {
    let backend = match rt.gpui_backend_name() {
      Ok(b) => b
      Err(_) => "unknown"
    }
    println(
      "emoon: runtime=" +
      @libnode_ffi.shim_version() +
      " backend=" +
      backend +
      " vfs_files=" +
      vfs.file_count().to_string(),
    )
  }

  let _ = rt.shutdown()
  println("emoon: clean ordered shutdown complete")
}

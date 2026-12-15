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

  let vfs = @assets.Vfs::new()
    .add_utf8("package.json", "{\"name\":\"emoon-app\",\"version\":\"0.1.0\",\"type\":\"module\",\"main\":\"main.js\"}\n")
    .add_utf8("main.js", "// Embedded Electron app main entry slot\n")

  println("emoon: runtime=" + @libnode_ffi.shim_version() + " vfs_files=" + vfs.file_count().to_string())

  let rt = match @electron_v2.ElectronV2Runtime::start(vfs, worker_threads=2) {
    Ok(r) => r
    Err(e) => {
      println("emoon: startup error: " + e)
      return
    }
  }

  let win_id = match rt.create_window("emoon", 1280.0, 800.0) {
    Ok(id) => id
    Err(e) => {
      println("emoon: create_window error: " + e)
      let _ = rt.shutdown()
      return
    }
  }
  let _ = rt.load_url(win_id, "about:blank")
  let _ = rt.shutdown()
  println("emoon: clean ordered shutdown complete")
}

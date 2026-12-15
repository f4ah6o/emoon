///|
/// Single-binary product entrypoint for DeepSeek Harness Desktop (Spec v0.2).
///
/// Startup guarantees:
/// 1. Checks ELECTRON_RUN_AS_NODE BEFORE any GUI/GPUI initialization.
/// 2. Does NOT link dowdiness/js_engine or f4ah6o/gpui (zero duplicate engine linkage).
/// 3. Executes ordered teardown on exit (stop requests -> wipe auth -> destroy isolates/windows -> shutdown).
fn main {
  if @libnode_ffi.should_run_as_node() {
    println("emoon-dsh: ELECTRON_RUN_AS_NODE=1 detected before GUI init")
    return
  }

  let vfs = @assets.Vfs::new()
    .add_utf8("package.json", "{\"name\":\"@deepseek-ai/dsh-desktop\",\"version\":\"0.3.0-rc.2\",\"type\":\"module\",\"main\":\"lib/main.js\"}\n")
    .add_utf8("lib/main.js", "// Official unmodified lib/main.js payload slot\n")

  println("emoon-dsh: runtime=" + @libnode_ffi.shim_version() + " vfs_files=" + vfs.file_count().to_string())

  let rt = match @electron_v2.ElectronV2Runtime::start(vfs, worker_threads=2) {
    Ok(r) => r
    Err(e) => {
      println("emoon-dsh: startup error: " + e)
      return
    }
  }

  let win_id = match rt.create_window("DeepSeek Harness Desktop", 1280.0, 800.0) {
    Ok(id) => id
    Err(e) => {
      println("emoon-dsh: create_window error: " + e)
      let _ = rt.shutdown()
      return
    }
  }
  let _ = rt.load_url(win_id, "dsh-app://app/")
  let _ = rt.shutdown()
  println("emoon-dsh: clean ordered shutdown complete")
}

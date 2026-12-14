///|
/// Boot an embedded Electron app bundle and run it in a native Linux
/// X11 + EGL/GLESv2 window via `f4ah6o/gpui/x11`.
pub fn run(
  bundle : @assets.Bundle,
  main_entry : String,
  timeout_ms? : Int = 16,
  max_ticks? : Int? = None,
) -> Result[@app.WindowRunOutcome, String] {
  let rt = match @electron.ElectronRuntime::boot(bundle, main_entry) {
    Ok(r) => r
    Err(e) => return Err("electron boot failed: " + e)
  }
  let (w, h) = rt.window_size()
  let host = match @x11.Host::start() {
    Ok(h) => h
    Err(e) => return Err("linux x11 host start failed: " + e.code().label())
  }
  let win = match
    host.create_window(w.to_int(), h.to_int(), rt.window_title()) {
    Ok(id) => id
    Err(e) => {
      let _ = host.stop()
      return Err("linux x11 create_window failed: " + e.code().label())
    }
  }
  let outcome = @host.run_on_backend(
    host,
    win,
    rt,
    timeout_ms~,
    max_ticks~,
    present_on_start=true,
  )
  let _ = host.destroy_window(win)
  let _ = host.stop()
  match outcome {
    Ok(o) => Ok(o)
    Err(e) =>
      Err(
        "linux x11 window run failed: " +
        e.operation() +
        ": " +
        e.code().label(),
      )
  }
}

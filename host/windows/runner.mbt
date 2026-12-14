///|
/// Boot an embedded Electron app bundle and run it in a native Windows
/// Win32 + D3D11 window via `f4ah6o/gpui/platform/windows_app`.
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
  let config = match
    @windows_app.WindowsWindowConfig::new(
      rt.window_title(),
      w,
      h,
      require_text=false,
    ) {
    Ok(c) => c
    Err(e) => return Err("windows window config failed: " + e.code().label())
  }
  let host = match @gpui_windows.Host::start() {
    Ok(h) => h
    Err(e) => return Err("windows host start failed: " + e.code().label())
  }
  let view = @host.ElectronWindowView::new(rt)
  let outcome = @windows_app.run_main_window(
    host,
    config,
    view,
    timeout_ms~,
    max_ticks~,
    present_on_start=true,
  )
  let _ = host.stop()
  match outcome {
    Ok(o) => Ok(o)
    Err(e) =>
      Err(
        "windows window run failed: " +
        e.operation() +
        ": " +
        e.code().label(),
      )
  }
}

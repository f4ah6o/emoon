///|
/// Launches an embedded Electron app bundle (default: unmodified Stretchly v1.22.1)
/// in a native Windows Win32 + D3D11 window.
/// Flags: `--stretchly-real` (default) | `--stretchly-dir <path>` | `--gitify` | `--demo`
fn main {
  let app = match @host.resolve_bundle_from_args(@env.args()) {
    Ok(selected) => selected
    Err(msg) => abort("[emoon:windows] " + msg)
  }
  println("[emoon:windows] launching app=" + app.label)
  match @windows.run(app.bundle, app.main_entry) {
    Ok(outcome) =>
      println(
        "[emoon:windows] exited cleanly: frames=" +
        outcome.frames().to_string() +
        " events=" +
        outcome.events().to_string(),
      )
    Err(msg) => abort("[emoon:windows] " + msg)
  }
}

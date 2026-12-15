///|
/// Launches an embedded Electron app bundle (default: unmodified Stretchly v1.22.1)
/// in a native Linux X11 + EGL/GLESv2 window.
/// Flags: `--stretchly-real` (default) | `--stretchly-dir <path>` | `--gitify` | `--demo`
fn main {
  let app = match @host.resolve_bundle_from_args(@env.args()) {
    Ok(selected) => selected
    Err(msg) => abort("[emoon:linux-x11] " + msg)
  }
  println("[emoon:linux-x11] launching app=" + app.label)
  match @linux_x11.run(app.bundle, app.main_entry) {
    Ok(outcome) =>
      println(
        "[emoon:linux-x11] exited cleanly: frames=" +
        outcome.frames().to_string() +
        " events=" +
        outcome.events().to_string(),
      )
    Err(msg) => abort("[emoon:linux-x11] " + msg)
  }
}

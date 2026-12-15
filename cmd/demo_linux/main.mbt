///|
/// Launches an embedded Electron app bundle (default: unmodified Stretchly v1.22.1)
/// in a native Linux Wayland + EGL/GLESv2 window.
/// Flags: `--stretchly-real` (default) | `--stretchly-dir <path>` | `--gitify` | `--demo`
fn main {
  let app = match @host.resolve_bundle_from_args(@env.args()) {
    Ok(selected) => selected
    Err(msg) => abort("[emoon:linux-wayland] " + msg)
  }
  println("[emoon:linux-wayland] launching app=" + app.label)
  match @linux_wayland.run(app.bundle, app.main_entry) {
    Ok(outcome) =>
      println(
        "[emoon:linux-wayland] exited cleanly: frames=" +
        outcome.frames().to_string() +
        " events=" +
        outcome.events().to_string(),
      )
    Err(msg) => abort("[emoon:linux-wayland] " + msg)
  }
}

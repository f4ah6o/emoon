///|
/// Launches the embedded Stretchly Electron PoC in a native Linux Wayland + EGL/GLESv2 window.
fn main {
  match @linux_wayland.run(@assets.stretchly_demo_bundle(), "main.js") {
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

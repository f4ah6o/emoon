///|
/// Launches the embedded Stretchly Electron PoC in a native Linux X11 + EGL/GLESv2 window.
fn main {
  match @linux_x11.run(@assets.stretchly_demo_bundle(), "main.js") {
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

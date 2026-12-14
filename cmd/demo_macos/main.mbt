///|
/// Launches the embedded Stretchly Electron PoC in a native macOS AppKit + Metal window.
fn main {
  match @macos.run(@assets.stretchly_demo_bundle(), "main.js") {
    Ok(outcome) =>
      println(
        "[emoon:macos] exited cleanly: frames=" +
        outcome.frames().to_string() +
        " events=" +
        outcome.events().to_string(),
      )
    Err(msg) => abort("[emoon:macos] " + msg)
  }
}

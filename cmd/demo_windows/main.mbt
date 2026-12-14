///|
/// Launches the embedded Stretchly Electron PoC in a native Windows Win32 + D3D11 window.
fn main {
  match @windows.run(@assets.stretchly_demo_bundle(), "main.js") {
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

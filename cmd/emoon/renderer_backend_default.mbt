///|
/// Default build-time renderer backend registration hook.
/// Keeps the existing libnode/V8 Renderer backend active by default.
/// Overridden in isolated `heme` builds by `scripts/build_emoon_heme.mjs`.
fn register_build_renderer_backend() -> Unit {
  ()
}

///|
/// Sender-validated, revocation-aware IPC router for `electron_v2` (Spec Section 2.1, 2.2, 6 A06).
///
/// Guarantees:
/// - Every Renderer -> Main IPC call carries `(window_id, frame_generation, origin)`.
/// - Navigation or window teardown increments `frame_generation` (or marks the window revoked),
///   causing any stale/revoked IPC handle from a previous document to be rejected immediately.
/// - Origin allowlists can restrict privileged channels (e.g. `app://` or `dsh-app://`) so
///   untrusted or cross-origin documents cannot invoke desktop capabilities.
#derive(Eq)
pub(all) struct IpcSender {
  window_id : UInt64
  frame_generation : UInt64
  origin : String
}

///|
pub struct IpcRouter {
  active_generations : Map[UInt64, UInt64]
  revoked_windows : Map[UInt64, Bool]
  channel_allowed_origins : Map[String, Array[String]]
  handlers : Map[String, (IpcSender, String) -> Result[String, String]]
}

///|
pub fn IpcRouter::new() -> IpcRouter {
  {
    active_generations: Map([]),
    revoked_windows: Map([]),
    channel_allowed_origins: Map([]),
    handlers: Map([]),
  }
}

///|
/// Register a new BrowserWindow with initial frame generation 1.
pub fn IpcRouter::register_window(self : IpcRouter, window_id : UInt64) -> UInt64 {
  self.revoked_windows.remove(window_id)
  self.active_generations.set(window_id, 1UL)
  1UL
}

///|
/// Advance frame generation on navigation, revoking all previous document IPC handles.
pub fn IpcRouter::advance_navigation(
  self : IpcRouter,
  window_id : UInt64,
) -> UInt64 {
  let next = match self.active_generations.get(window_id) {
    Some(g) => g + 1UL
    None => 1UL
  }
  self.active_generations.set(window_id, next)
  next
}

///|
/// Permanently revoke a window on close/destroy.
pub fn IpcRouter::revoke_window(self : IpcRouter, window_id : UInt64) -> Unit {
  self.revoked_windows.set(window_id, true)
  self.active_generations.remove(window_id)
}

///|
/// Register an `ipcMain.handle` channel with optional origin allowlist.
pub fn IpcRouter::handle(
  self : IpcRouter,
  channel : String,
  allowed_origins? : Array[String] = [],
  handler : (IpcSender, String) -> Result[String, String],
) -> Unit {
  self.handlers.set(channel, handler)
  if !allowed_origins.is_empty() {
    self.channel_allowed_origins.set(channel, allowed_origins)
  }
}

///|
/// Dispatch an `ipcRenderer.invoke` request with strict sender, generation, and origin checks.
pub fn IpcRouter::invoke(
  self : IpcRouter,
  sender : IpcSender,
  channel : String,
  payload : String,
) -> Result[String, String] {
  if self.revoked_windows.contains(sender.window_id) {
    return Err("IPC rejected: window handle revoked")
  }
  match self.active_generations.get(sender.window_id) {
    None => return Err("IPC rejected: unknown window")
    Some(current_gen) =>
      if sender.frame_generation != current_gen {
        return Err("IPC rejected: stale frame generation (handle revoked on navigation)")
      }
  }
  match self.channel_allowed_origins.get(channel) {
    Some(allowed) =>
      if !allowed.contains(sender.origin) {
        return Err("IPC rejected: origin '" + sender.origin + "' not allowed for channel '" + channel + "'")
      }
    None => ()
  }
  match self.handlers.get(channel) {
    None => Err("IPC rejected: no handler registered for channel '" + channel + "'")
    Some(fn_handler) => fn_handler(sender, payload)
  }
}

///|
let ui_wakeup_count : Ref[UInt64] = { val: 0UL }

///|
pub fn wakeup_count() -> UInt64 {
  ui_wakeup_count.val
}

///|
/// Non-blocking cross-thread command queue between the OS Main Thread (`gpui.mbt`)
/// and the dedicated Main Node/libuv Thread (Spec Section 2.4).
///
/// Enforces:
/// - Communication is strictly asynchronous via queues + wakeup (`gpui_host.wake()`
///   for Node -> UI, `uv_async_send` for UI -> Node).
/// - Mutual synchronous waiting between UI and Node threads is explicitly forbidden.
#derive(Eq, Debug)
pub(all) enum ThreadRole {
  UiMainThread
  NodeWorkerThread
}

///|
#derive(Eq, Debug)
pub(all) struct QueuedCommand {
  channel : String
  payload : String
}

///|
pub struct CrossThreadQueue {
  ui_to_node : Array[QueuedCommand]
  node_to_ui : Array[QueuedCommand]
  mut closed : Bool
}

///|
pub fn CrossThreadQueue::new() -> CrossThreadQueue {
  { ui_to_node: [], node_to_ui: [], closed: false }
}

///|
/// Post a non-blocking command from UI thread to Main Node/libuv thread.
pub fn CrossThreadQueue::post_to_node(
  self : CrossThreadQueue,
  channel : String,
  payload : String,
) -> Result[Unit, String] {
  if self.closed {
    return Err("cross-thread queue closed during shutdown")
  }
  self.ui_to_node.push({ channel, payload })
  Ok(())
}

///|
/// Post a non-blocking command from Main Node/libuv thread to UI thread and
/// trigger `gpui_host.wake()` so the OS main loop processes it promptly.
pub fn CrossThreadQueue::post_to_ui(
  self : CrossThreadQueue,
  channel : String,
  payload : String,
) -> Result[Unit, String] {
  if self.closed {
    return Err("cross-thread queue closed during shutdown")
  }
  self.node_to_ui.push({ channel, payload })
  ui_wakeup_count.val = ui_wakeup_count.val + 1UL
  match active_gpui_host.val {
    Some(host) => ignore(host.wake())
    None => ()
  }
  Ok(())
}

///|
/// Drain all pending commands queued for the Node thread.
pub fn CrossThreadQueue::drain_for_node(
  self : CrossThreadQueue,
) -> Array[QueuedCommand] {
  let batch = self.ui_to_node.copy()
  self.ui_to_node.clear()
  batch
}

///|
/// Drain all pending commands queued for the UI main thread.
pub fn CrossThreadQueue::drain_for_ui(
  self : CrossThreadQueue,
) -> Array[QueuedCommand] {
  let batch = self.node_to_ui.copy()
  self.node_to_ui.clear()
  batch
}

///|
/// Reject any attempt to synchronously block one thread waiting on the other.
pub fn forbid_mutual_sync_wait(
  caller : ThreadRole,
  target : ThreadRole,
) -> Result[Unit, String] {
  if caller != target {
    return Err("emoon: synchronous cross-thread wait between UI and Node threads is forbidden (use async queue + wakeup)")
  }
  Ok(())
}

///|
/// Stop accepting new commands during ordered shutdown (Spec Section 2.4).
pub fn CrossThreadQueue::close(self : CrossThreadQueue) -> Unit {
  self.closed = true
}

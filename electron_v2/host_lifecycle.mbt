///|
/// Generic local backend / Host child lifecycle state machine (Spec Section 3 & 6 A02).
///
/// Guarantees:
/// - `starting` binds a fresh per-launch credential to the owning BrowserWindow.
/// - `ready` is accepted at most once per launch and only for an owned `127.0.0.1` origin.
/// - Crash or disconnect IMMEDIATELY wipes the old credential so it can never be reused.
/// - Restarting issues a new credential token and resets `ready` acceptance cleanly.
#derive(Eq, Debug)
pub(all) enum BackendLifecycleState {
  Idle
  Starting
  Ready
  Stopping
  Stopped
  Failed
}

///|
pub struct BackendLifecycle {
  owner_window_id : UInt64
  cookie_name : String
  mut state : BackendLifecycleState
  mut run_id : String
  mut launch_count : Int
  mut last_error : String
  mut auth : ScopedSessionAuth?
}

///|
pub fn BackendLifecycle::new(
  owner_window_id : UInt64,
  cookie_name : String,
) -> BackendLifecycle {
  {
    owner_window_id,
    cookie_name,
    state: BackendLifecycleState::Idle,
    run_id: "",
    launch_count: 0,
    last_error: "",
    auth: None,
  }
}

///|
pub fn BackendLifecycle::state(self : BackendLifecycle) -> BackendLifecycleState {
  self.state
}

///|
pub fn BackendLifecycle::active_auth(self : BackendLifecycle) -> ScopedSessionAuth? {
  self.auth
}

///|
pub fn BackendLifecycle::launch_count(self : BackendLifecycle) -> Int {
  self.launch_count
}

///|
/// Transition to `Starting` upon receiving child's `starting` event,
/// issuing a fresh per-launch credential (never reusing any previous session).
pub fn BackendLifecycle::on_starting(
  self : BackendLifecycle,
  run_id : String,
  fresh_token : String,
) -> Result[ScopedSessionAuth, String] {
  if fresh_token == "" {
    return Err("fresh launch token must be non-empty")
  }
  // Wipe any prior auth before issuing the new one
  match self.auth {
    Some(prev) => prev.invalidate_on_disconnect()
    None => ()
  }
  let next_auth = ScopedSessionAuth::new(
    self.owner_window_id,
    self.cookie_name,
    fresh_token,
  )
  self.auth = Some(next_auth)
  self.run_id = run_id
  self.launch_count = self.launch_count + 1
  self.last_error = ""
  self.state = BackendLifecycleState::Starting
  Ok(next_auth)
}

///|
/// Accept child's `ready` event once per launch and bind the owned loopback origin.
pub fn BackendLifecycle::on_ready(
  self : BackendLifecycle,
  host_url : String,
) -> Result[String, String] {
  if self.state != BackendLifecycleState::Starting {
    return Err("ready rejected: backend is not in Starting state")
  }
  match self.auth {
    None => Err("ready rejected: no active auth bound")
    Some(a) =>
      match a.accept_ready_once(host_url) {
        Ok(origin) => {
          self.state = BackendLifecycleState::Ready
          Ok(origin)
        }
        Err(e) => {
          a.invalidate_on_disconnect()
          self.auth = None
          self.last_error = e
          self.state = BackendLifecycleState::Failed
          Err(e)
        }
      }
  }
}

///|
/// Handle unexpected child crash or disconnect: wipe old credentials immediately (A02/A06).
pub fn BackendLifecycle::on_disconnect_or_failure(
  self : BackendLifecycle,
  reason : String,
) -> Unit {
  match self.auth {
    Some(a) => a.invalidate_on_disconnect()
    None => ()
  }
  self.auth = None
  self.last_error = reason
  self.state = BackendLifecycleState::Failed
}

///|
/// Ordered graceful shutdown: wipe credentials and mark Stopped.
pub fn BackendLifecycle::on_shutdown_complete(self : BackendLifecycle) -> Unit {
  match self.auth {
    Some(a) => a.invalidate_on_disconnect()
    None => ()
  }
  self.auth = None
  self.state = BackendLifecycleState::Stopped
}

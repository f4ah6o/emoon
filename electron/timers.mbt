///|
priv struct TimerEntry {
  id : Int
  callback : @js_engine.Value
  args : Array[@js_engine.Value]
  interval_ms : Int64
  mut due_ms : Int64
  mut active : Bool
}

///|
/// Deterministic multi-realm timer scheduler backing `setTimeout`,
/// `setInterval`, `clearTimeout`, `clearInterval`, and `Date.now()`.
struct TimerScheduler {
  mut now_ms : Int64
  mut next_id : Int
  entries : Array[TimerEntry]
}

///|
fn TimerScheduler::new() -> TimerScheduler {
  { now_ms: 1_700_000_000_000L, next_id: 1, entries: [] }
}

///|
fn TimerScheduler::schedule(
  self : TimerScheduler,
  callback : @js_engine.Value,
  delay_ms : Int64,
  interval_ms : Int64,
  args : Array[@js_engine.Value],
) -> Int {
  let id = self.next_id
  self.next_id = self.next_id + 1
  let clamped_delay = if delay_ms < 0L { 0L } else { delay_ms }
  let due_ms = self.now_ms + clamped_delay
  self.entries.push({
    id,
    callback,
    args,
    interval_ms,
    due_ms,
    active: true,
  })
  id
}

///|
fn TimerScheduler::cancel(self : TimerScheduler, id : Int) -> Unit {
  for entry in self.entries {
    if entry.id == id {
      entry.active = false
    }
  }
}

///|
fn TimerScheduler::active_count(self : TimerScheduler) -> Int {
  let mut count = 0
  for entry in self.entries {
    if entry.active {
      count = count + 1
    }
  }
  count
}

///|
fn TimerScheduler::compact(self : TimerScheduler) -> Unit {
  let kept : Array[TimerEntry] = []
  for entry in self.entries {
    if entry.active {
      kept.push(entry)
    }
  }
  self.entries.clear()
  for entry in kept {
    self.entries.push(entry)
  }
}

///|
fn parse_delay_ms(args : Array[@js_engine.Value]) -> Int64 {
  if args.length() < 2 {
    return 0L
  }
  let n = try {
    args[1].as_number()
  } catch {
    _ => 0.0
  }
  if n.is_nan() || n <= 0.0 {
    0L
  } else {
    n.to_int64()
  }
}

///|
fn extract_extra_args(
  args : Array[@js_engine.Value],
) -> Array[@js_engine.Value] {
  let out : Array[@js_engine.Value] = []
  if args.length() > 2 {
    for i = 2; i < args.length(); i = i + 1 {
      out.push(args[i])
    }
  }
  out
}

///|
fn ElectronRuntime::install_timers_in_realm(
  self : ElectronRuntime,
  realm : @js_engine.Realm,
) -> Result[Unit, String] {
  let rt = self
  try {
    realm.define_function("__emoon_now_ms", fn(_ctx, _args) raise {
      @js_engine.IntoValue::into_value(rt.timers.now_ms.to_double(), realm)
    })
    realm.define_function("setTimeout", fn(_ctx, args) raise {
      if args.length() < 1 {
        return @js_engine.IntoValue::into_value(0.0, realm)
      }
      match args[0].kind() {
        @js_engine.ValueKind::Function => {
          let delay = parse_delay_ms(args)
          let extra = extract_extra_args(args)
          let id = rt.timers.schedule(args[0], delay, 0L, extra)
          @js_engine.IntoValue::into_value(id.to_double(), realm)
        }
        _ => @js_engine.IntoValue::into_value(0.0, realm)
      }
    })
    realm.define_function("setInterval", fn(_ctx, args) raise {
      if args.length() < 1 {
        return @js_engine.IntoValue::into_value(0.0, realm)
      }
      match args[0].kind() {
        @js_engine.ValueKind::Function => {
          let raw_delay = parse_delay_ms(args)
          let period = if raw_delay <= 0L { 1L } else { raw_delay }
          let extra = extract_extra_args(args)
          let id = rt.timers.schedule(args[0], period, period, extra)
          @js_engine.IntoValue::into_value(id.to_double(), realm)
        }
        _ => @js_engine.IntoValue::into_value(0.0, realm)
      }
    })
    realm.define_function("clearTimeout", fn(_ctx, args) {
      if args.length() >= 1 {
        let id = try {
          args[0].as_number().to_int()
        } catch {
          _ => 0
        }
        if id > 0 {
          rt.timers.cancel(id)
        }
      }
      realm.undefined()
    })
    realm.define_function("clearInterval", fn(_ctx, args) {
      if args.length() >= 1 {
        let id = try {
          args[0].as_number().to_int()
        } catch {
          _ => 0
        }
        if id > 0 {
          rt.timers.cancel(id)
        }
      }
      realm.undefined()
    })
    let _ = realm.eval(
      "if (typeof Date === 'function') { Date.now = () => globalThis.__emoon_now_ms(); }",
      name="<timers-date-now>",
    )
    Ok(())
  } catch {
    e => Err("install_timers failed: " + e.to_string())
  }
}

///|
fn ElectronRuntime::install_timers(
  self : ElectronRuntime,
) -> Result[Unit, String] {
  match self.install_timers_in_realm(self.main_realm) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  match self.install_timers_in_realm(self.preload_realm) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  self.install_timers_in_realm(self.page_realm)
}

///|
/// Return the runtime's current clock timestamp in milliseconds.
pub fn ElectronRuntime::now_ms(self : ElectronRuntime) -> Int64 {
  self.timers.now_ms
}

///|
/// Return the number of currently active (pending) timers across all realms.
pub fn ElectronRuntime::pending_timer_count(self : ElectronRuntime) -> Int {
  self.timers.active_count()
}

///|
/// Advance the runtime clock by `elapsed_ms` milliseconds and execute all due
/// `setTimeout` / `setInterval` callbacks across `main`, `preload`, and `page`
/// realms, draining Promise microtasks and IPC events after firing.
pub fn ElectronRuntime::tick(
  self : ElectronRuntime,
  elapsed_ms : Int,
) -> Result[Int, String] {
  let target_now = self.timers.now_ms +
    (if elapsed_ms > 0 { elapsed_ms.to_int64() } else { 0L })
  let mut fired = 0
  let max_firings = 256
  while fired < max_firings {
    let mut best_idx = -1
    let mut best_due = target_now
    let mut best_id = 0
    for i = 0; i < self.timers.entries.length(); i = i + 1 {
      let e = self.timers.entries[i]
      if !e.active || e.due_ms > target_now {
        continue
      }
      if best_idx == -1 ||
        e.due_ms < best_due ||
        (e.due_ms == best_due && e.id < best_id) {
        best_idx = i
        best_due = e.due_ms
        best_id = e.id
      }
    }
    if best_idx == -1 {
      break
    }
    let entry = self.timers.entries[best_idx]
    if entry.due_ms > self.timers.now_ms {
      self.timers.now_ms = entry.due_ms
    }
    if entry.interval_ms > 0L {
      entry.due_ms = entry.due_ms + entry.interval_ms
    } else {
      entry.active = false
    }
    let call_args : Array[&@js_engine.IntoValue] = []
    for a in entry.args {
      call_args.push(a)
    }
    try {
      let _ = entry.callback.call(call_args)
    } catch {
      e => return Err("timer callback failed: " + e.to_string())
    }
    fired = fired + 1
    self.drain_all()
  }
  self.timers.now_ms = target_now
  self.timers.compact()
  Ok(fired)
}

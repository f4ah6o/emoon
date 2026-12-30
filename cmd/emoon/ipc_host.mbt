///|
fn ipc_diagnostics_enabled() -> Bool {
  @env.get_env_var("EMOON_IPC_DIAGNOSTICS") == Some("1")
}

///|
// IPC diagnostics are observed while the process remains live, including
// the last reply after renderer work subsides. Do not depend on a host
// stdout buffering policy or a later unrelated write to publish them.
// Use the same whole-line, locked, explicitly flushed writer as layout.
fn ipc_diagnostic(line : String) -> Unit {
  write_layout_line(@utf8.encode(line))
}

///|
fn ipc_embedded_json_array(json : String?) -> Array[Json]? {
  guard json is Some(text) else { return None }
  let inner = match (try { @json.parse(text) } catch { _ => return None }) {
    String(value) => value
    _ => return None
  }
  match (try { @json.parse(inner) } catch { _ => return None }) {
    Array(items) => Some(items)
    _ => None
  }
}

///|
fn json_u64(value : Double) -> UInt64? {
  if value < 1.0 ||
    value > 9007199254740991.0 ||
    value != value.to_int().to_double() {
    return None
  }
  Some(value.to_int().to_uint64())
}

///|
/// Bind the window's IPC state to the native document token of the current
/// synchronous load dispatch. A fresh document clears all old pending work.
fn ipc_begin_load(rt : @electron_v2.ElectronV2Runtime, id : UInt64) -> Unit {
  match rt.windows.get(id) {
    Some(win) => win.set_ipc_document(host_current_document())
    None => ()
  }
}

///|
fn ipc_pending_count(rt : @electron_v2.ElectronV2Runtime, id : UInt64) -> Int {
  match rt.windows.get(id) {
    Some(win) => win.ipc_pending_count()
    None => 0
  }
}

///|
fn ipc_pending_total(rt : @electron_v2.ElectronV2Runtime) -> Int {
  let mut total = 0
  for _, win in rt.windows {
    total = total + win.ipc_pending_count()
  }
  total
}

///|
/// Diagnostic evidence that a document replacement or window destruction
/// explicitly released owner-side pending request bookkeeping.
fn ipc_pending_release(
  rt : @electron_v2.ElectronV2Runtime,
  id : UInt64,
  reason : String,
  before : Int,
) -> Unit {
  if ipc_diagnostics_enabled() {
    ipc_diagnostic(
      "emoon: ipc pending-release window=\{id} reason=\{reason} before=\{before} after=\{ipc_pending_count(rt, id)} windows=\{rt.window_count()} total=\{ipc_pending_total(rt)}",
    )
  }
}

///|
// IPC callbacks and their microtasks still run in order. Only publication
// of the resulting DOM is shared, like painting a burst of native keys.
priv struct IpcLayouts {
  mut pending : (Int, UInt64)?
  mut since_pump : Int
  publish : (UInt64, UInt64) -> Unit
  stage : (UInt64, UInt64) -> Unit
  service : () -> Unit
}

///|
fn IpcLayouts::new(
  publish : (UInt64, UInt64) -> Unit,
  stage? : (UInt64, UInt64) -> Unit = fn(_, _) { () },
  service? : () -> Unit = fn() { () },
) -> IpcLayouts {
  { pending: None, since_pump: 0, publish, stage, service }
}

///|
fn IpcLayouts::flush(self : IpcLayouts) -> Unit {
  guard self.pending is Some((window, document)) else { return }
  self.pending = None
  (self.publish)(window.to_uint64(), document)
}

///|
// Input and timers need a turn even when each reply issues another invoke.
// A synchronous Node request can flush a frame, but cannot run this pump
// while the native owner is collecting a separate load batch.
fn IpcLayouts::pump(self : IpcLayouts) -> Unit {
  self.flush()
  self.since_pump = 0
  (self.service)()
}

///|
fn IpcLayouts::deliver(
  self : IpcLayouts,
  window : Int,
  document : UInt64,
  run : () -> Bool,
) -> Unit {
  if self.pending is Some((id, token)) && (id != window || token != document) {
    self.flush()
  }
  // A dropped message cannot start a batch or indefinitely delay a frame.
  guard window > 0 && run() else {
    self.flush()
    return
  }
  self.pending = Some((window, document))
  // Both native delivery callbacks run outside a load dispatch. Forward
  // work from this microtask checkpoint before a potentially costly layout.
  // The idle callback requires an empty queue for an entire wait interval.
  (self.stage)(window.to_uint64(), document)
  self.since_pump += 1
  if self.since_pump >= 8 { self.pump() }
}

///|
/// Deliver a settlement into the preload realm, run its microtasks, drain the
/// preload's own Promise outcome diagnostics. The owner publishes the DOM.
fn ipc_settle_preload(
  rt : @electron_v2.ElectronV2Runtime,
  id : UInt64,
  js_id : UInt64,
  request : UInt64,
  success : Bool,
  payload : String,
  document : UInt64,
  channel : String,
) -> Unit {
  guard rt.windows.get(id) is Some(win) else { return }
  let success_literal = if success { "true" } else { "false" }
  let code = "__emoonSettleIpc(" +
    js_id.to_string() +
    ", " +
    success_literal +
    ", " +
    Json::string(payload).stringify() +
    ")"
  let evaluated = match win.preload_eval_script(code, "<ipc-settle>") {
    Ok(_) => true
    Err(_) => false
  }
  // V8 kAuto microtask policy drains the entire microtask queue recursively in one checkpoint.
  ignore(win.perform_microtask_checkpoint())
  match win.preload_eval_json("__emoonTakeIpcOutcomes()", "<ipc-outcome>") {
    Some(outcomes_json) =>
      match ipc_embedded_json_array(Some(outcomes_json)) {
        Some(outcomes) => {
          for outcome in outcomes {
            match outcome {
              [Number(js_num, ..), String(outcome_channel), ok, String(type_name)] => {
                if ipc_diagnostics_enabled() {
                  let outcome_id = json_u64(js_num)
                  let known_id = outcome_id == Some(js_id)
                  let outcome_request = if known_id { request } else { 0UL }
                  let ok_text = match ok {
                    True => "true"
                    False => "false"
                    _ => "unknown"
                  }
                  let outcome_id_text = match outcome_id {
                    Some(value) => value.to_string()
                    None => "0"
                  }
                  ipc_diagnostic(
                    "emoon: ipc preload-settled window=\{id} document=\{document} request=\{outcome_request} js_id=\{outcome_id_text} channel=\{Json::string(outcome_channel).stringify()} ok=\{ok_text} type=\{type_name}",
                  )
                }
              }
              _ => ()
            }
          }
        }
        None => ()
      }
    None => ()
  }
  if ipc_diagnostics_enabled() && !evaluated {
    ipc_diagnostic(
      "emoon: ipc drop window=\{id} document=\{document} request=\{request} channel=\{Json::string(channel).stringify()} reason=preload-unavailable",
    )
  }
}

///|
/// Drain the preload outbox and stage each request. During a synchronous load
/// dispatch the native batch carries jobs atomically with load success; after
/// a committed load the owner pump stages into the live document queue.
fn ipc_stage_outbox(
  rt : @electron_v2.ElectronV2Runtime,
  id : UInt64,
  during_load : Bool,
) -> Unit {
  guard rt.windows.get(id) is Some(win) else { return }
  if win.has_custom_preload_realm() {
    if !during_load && preload_ipc_dirty.get(id) != Some(true) {
      return
    }
    preload_ipc_dirty.set(id, false)
  }
  let current_doc = if during_load {
    host_current_document()
  } else {
    win.ipc_document_token()
  }
  if during_load && current_doc != 0UL &&
    win.ipc_document_token() != current_doc {
    win.set_ipc_document(current_doc)
  }
  match win.preload_eval_json("__emoonTakeIpcOutbox()", "<ipc-outbox>") {
    Some(outbox_json) =>
      match ipc_embedded_json_array(Some(outbox_json)) {
        Some(items) => {
          for item in items {
            match item {
              [Number(js_num, ..), String(channel), String(args)] => {
                match json_u64(js_num) {
                  Some(js_id) => {
                    let request : UInt64 = if during_load {
                      if current_doc == 0UL {
                        0UL
                      } else {
                        host_stage_invoke(current_doc, channel, args)
                      }
                    } else if current_doc != 0UL &&
                      win.ipc_document_token() == current_doc {
                      host_stage_live_invoke(
                        id.to_int(),
                        current_doc,
                        channel,
                        args,
                      )
                    } else {
                      0UL
                    }
                    if request == 0UL {
                      if ipc_diagnostics_enabled() {
                        let mode = if during_load { "load" } else { "live" }
                        ipc_diagnostic(
                          "emoon: ipc stage-failed window=\{id} document=\{current_doc} js_id=\{js_id} channel=\{Json::string(channel).stringify()} mode=\{mode}",
                        )
                      }
                      ipc_settle_preload(
                        rt,
                        id,
                        js_id,
                        0UL,
                        false,
                        "",
                        current_doc,
                        channel,
                      )
                    } else {
                      win.add_ipc_pending(request, {
                        js_id,
                        document: current_doc,
                        channel,
                      })
                      if ipc_diagnostics_enabled() {
                        let mode = if during_load { "load" } else { "live" }
                        ipc_diagnostic(
                          "emoon: ipc stage window=\{id} document=\{current_doc} request=\{request} js_id=\{js_id} channel=\{Json::string(channel).stringify()} mode=\{mode}",
                        )
                      }
                    }
                  }
                  None => ()
                }
              }
              _ => ()
            }
          }
        }
        None => ()
      }
    None => ()
  }
}

///|
/// Owner-side reply turn from the native queue. Recheck the live document and
/// pending request before entering the preload realm.
fn ipc_handle_reply(
  rt : @electron_v2.ElectronV2Runtime,
  reply : @libnode_ffi.InvokeReply,
) -> Bool {
  if reply.window <= 0 {
    return false
  }
  let id = reply.window.to_uint64()
  guard rt.windows.get(id) is Some(win) else { return false }
  if win.ipc_document_token() == 0UL ||
    win.ipc_document_token() != reply.document {
    if ipc_diagnostics_enabled() {
      ipc_diagnostic(
        "emoon: ipc drop window=\{id} document=\{reply.document} request=\{reply.request} reason=stale-document",
      )
    }
    return false
  }
  match win.get_ipc_pending(reply.request) {
    Some(pending) => {
      if pending.document != reply.document {
        if ipc_diagnostics_enabled() {
          ipc_diagnostic(
            "emoon: ipc drop window=\{id} document=\{reply.document} request=\{reply.request} reason=stale-request",
          )
        }
        return false
      }
      win.remove_ipc_pending(reply.request)
      if ipc_diagnostics_enabled() {
        ipc_diagnostic(
          "emoon: ipc reply window=\{id} document=\{reply.document} request=\{reply.request} js_id=\{pending.js_id} channel=\{Json::string(pending.channel).stringify()} success=\{reply.success}",
        )
      }
      let payload = if reply.success {
        @utf8.decode_lossy(reply.bytes[:])
      } else {
        ""
      }
      if pending.channel == renderer_resource_channel() {
        renderer_resource_settle(
          rt,
          id,
          pending.js_id,
          reply.success,
          payload,
        )
      } else {
        ipc_settle_preload(
          rt,
          id,
          pending.js_id,
          reply.request,
          reply.success,
          payload,
          reply.document,
          pending.channel,
        )
      }
      true
    }
    None => {
      if ipc_diagnostics_enabled() {
        ipc_diagnostic(
          "emoon: ipc drop window=\{id} document=\{reply.document} request=\{reply.request} reason=unknown-request",
        )
      }
      false
    }
  }
}

///|
/// Deliver one one-way Main notification into the live target document's
/// preload realm. The listener snapshot and event object are created by the
/// preload code; this turn only supplies the channel/args pair and runs the
/// isolate's microtasks. Return whether the owner should publish the DOM.
fn ipc_handle_notification(
  rt : @electron_v2.ElectronV2Runtime,
  notification : @libnode_ffi.IpcNotification,
) -> Bool {
  if notification.window <= 0 {
    return false
  }
  let id = notification.window.to_uint64()
  guard rt.windows.get(id) is Some(win) else {
    if ipc_diagnostics_enabled() {
      ipc_diagnostic(
        "emoon: ipc notify-drop window=\{id} document=\{notification.document} send_id=\{notification.send_id} channel=\{Json::string(notification.channel).stringify()} reason=window-gone",
      )
    }
    return false
  }
  if win.ipc_document_token() == 0UL ||
    win.ipc_document_token() != notification.document {
    if ipc_diagnostics_enabled() {
      ipc_diagnostic(
        "emoon: ipc notify-drop window=\{id} document=\{notification.document} send_id=\{notification.send_id} channel=\{Json::string(notification.channel).stringify()} reason=stale-document",
      )
    }
    return false
  }
  let code = "__emoonDeliverIpc(" +
    Json::string(notification.channel).stringify() +
    ", " +
    Json::string(notification.args).stringify() +
    ", " +
    id.to_string() +
    ", " +
    notification.send_id.to_string() +
    ")"
  let evaluated = match win.preload_eval_script(code, "<ipc-notify>") {
    Ok(_) => true
    Err(_) => false
  }
  if !evaluated {
    if ipc_diagnostics_enabled() {
      ipc_diagnostic(
        "emoon: ipc notify-drop window=\{id} document=\{notification.document} send_id=\{notification.send_id} channel=\{Json::string(notification.channel).stringify()} reason=preload-unavailable",
      )
    }
    return false
  }
  // V8 kAuto microtask policy drains the entire microtask queue recursively in one checkpoint.
  ignore(win.perform_microtask_checkpoint())
  match win.preload_eval_json(
    "__emoonTakeIpcNotifyOutcomes()",
    "<ipc-notify-outcome>",
  ) {
    Some(outcomes_json) =>
      match ipc_embedded_json_array(Some(outcomes_json)) {
        Some(outcomes) => {
          for outcome in outcomes {
            match outcome {
              [
                Number(send_num, ..),
                String(outcome_channel),
                Number(listeners_num, ..),
                Number(errors_num, ..),
              ] => {
                if ipc_diagnostics_enabled() {
                  let outcome_send = json_u64(send_num)
                  let send_text = match outcome_send {
                    Some(value) => value.to_string()
                    None => notification.send_id.to_string()
                  }
                  let listeners_text = match json_u64(listeners_num) {
                    Some(value) => value.to_string()
                    None => "0"
                  }
                  let errors_text = match json_u64(errors_num) {
                    Some(value) => value.to_string()
                    None => "0"
                  }
                  ipc_diagnostic(
                    "emoon: ipc notify-delivered window=\{id} document=\{notification.document} send_id=\{send_text} channel=\{Json::string(outcome_channel).stringify()} listeners=\{listeners_text} errors=\{errors_text}",
                  )
                }
              }
              _ => ()
            }
          }
        }
        None => ()
      }
    None => ()
  }
  true
}

///|
// Never drain a replacement document on behalf of a stale callback.
fn ipc_stage_document(
  rt : @electron_v2.ElectronV2Runtime,
  id : UInt64,
  document : UInt64,
) -> Unit {
  guard rt.windows.get(id) is Some(win) else { return }
  guard win.document_started && document != 0UL &&
    win.ipc_document_token() == document else { return }
  stage_renderer_resource_outbox(rt, id)
  ipc_stage_outbox(rt, id, false)
}

///|
/// Owner pump: drain post-load preload outboxes for all live documents.
fn ipc_pump(rt : @electron_v2.ElectronV2Runtime) -> Unit {
  let docs : Array[(UInt64, UInt64)] = []
  for id, win in rt.windows {
    docs.push((id, win.ipc_document_token()))
  }
  for doc in docs {
    ipc_stage_document(rt, doc.0, doc.1)
  }
}

///|
/// Map X11 KeySyms, never hardware keycodes. Ignore unmapped modifiers.
fn dispatch_native_key(
  rt : @electron_v2.ElectronV2Runtime,
  id : UInt64,
  sym : Int,
) -> Unit {
  guard rt.windows.get(id) is Some(win) else { return }
  guard win.document_started else { return }
  let key = match sym {
    0xff08 => "Backspace"
    0xff09 => "Tab"
    0xff0d | 0xff8d => "Enter"
    0xff1b => "Escape"
    0xff50 => "Home"
    0xff51 => "ArrowLeft"
    0xff52 => "ArrowUp"
    0xff53 => "ArrowRight"
    0xff54 => "ArrowDown"
    0xff57 => "End"
    0xffff => "Delete"
    _ if sym >= 32 && sym <= 126 => sym.to_char().unwrap().to_string()
    _ => return
  }
  let script = "typeof __emoonDispatchKey === 'function' && (__emoonDispatchKey(" +
    Json::string(key).stringify() +
    "), true)"
  guard win.renderer_ctx.eval_json(script, "<key>") == Some("true") else {
    return
  }
  ignore(win.isolate.perform_microtask_checkpoint())
  ignore(sync_renderer_dom(rt, id))
}

///|
/// Map X11 KeySyms, never hardware keycodes. Ignore unmapped modifiers.
fn dispatch_native_key(
  rt : @electron_v2.ElectronV2Runtime,
  id : UInt64,
  sym : Int,
) -> Bool {
  guard rt.windows.get(id) is Some(win) else { return false }
  guard win.document_started else { return false }
  if win.dom_ime.is_composing() {
    match sym {
      0xff0d | 0xff8d => {
        // Confirm active preedit without leaking a plain submit Enter to JS;
        // the subsequent plain Enter arrives with is_composing() == false.
        win.dom_ime.composition_end(win.dom_ime.preedit)
        return false
      }
      0xff1b => {
        // Cancel composition only so it cannot collide with plain Esc shortcuts (e.g. Esc x 2).
        win.dom_ime.composition_end("")
        return false
      }
      _ => ()
    }
  }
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
    _ => return false
  }
  let script = "typeof __emoonDispatchKey === 'function' && (__emoonDispatchKey(" +
    Json::string(key).stringify() +
    "), true)"
  guard win.renderer_ctx.eval_json(script, "<key>") == Some("true") else {
    return false
  }
  ignore(win.isolate.perform_microtask_checkpoint())
  true
}

///|
fn flush_native_keys(rt : @electron_v2.ElectronV2Runtime, id : UInt64) -> Unit {
  guard sync_renderer_dom(rt, id) else { return }
  guard rt.windows.get(id) is Some(win) else { return }
  // Opt-in test assertion. Never log the expected string, keystrokes or DOM text.
  guard @env.get_env_var("EMOON_IPC_DIAGNOSTICS") == Some("1") else { return }
  guard @env.get_env_var("EMOON_TEST_EXPECT_EDITABLE") is Some(expected) else {
    return
  }
  guard expected.length() > 0 && expected.length() <= 128 else { return }
  let probe = "(() => { const e = document.activeElement; return !!e?.isContentEditable && e.textContent === " +
    Json::string(expected).stringify() +
    "; })()"
  let matched = win.renderer_ctx.eval_json(probe, "<editable-check>") == Some("true")
  println("emoon: editable-check id=\{id} matched=\{matched}")
}

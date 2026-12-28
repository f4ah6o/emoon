///|
/// Decision for one native X11 key event before any renderer JavaScript is
/// evaluated. Keeping this boundary pure makes composing Enter/Escape and
/// plain Enter/Escape (including DSH's Esc x 2 shortcut) separately testable.
#derive(Eq)
enum NativeKeyAction {
  CommitPreedit
  CancelPreedit
  DispatchKey(String)
  IgnoreKey
}

///|
fn native_key_name(sym : Int) -> String? {
  match sym {
    0xff08 => Some("Backspace")
    0xff09 => Some("Tab")
    0xff0d | 0xff8d => Some("Enter")
    0xff1b => Some("Escape")
    0xff50 => Some("Home")
    0xff51 => Some("ArrowLeft")
    0xff52 => Some("ArrowUp")
    0xff53 => Some("ArrowRight")
    0xff54 => Some("ArrowDown")
    0xff55 => Some("PageUp")
    0xff56 => Some("PageDown")
    0xff57 => Some("End")
    0xffff => Some("Delete")
    _ if sym >= 32 && sym <= 126 =>
      match sym.to_char() {
        Some(ch) => Some(ch.to_string())
        None => None
      }
    _ => None
  }
}

///|
/// Map X11 KeySyms, never hardware keycodes. While composing, Enter confirms
/// the active preedit and Escape cancels it; neither may leak a plain JS key
/// event. After composition ends, the next plain Enter/Escape is dispatched
/// normally, so two plain Escapes remain two distinct shortcut key events.
fn plan_native_key(composing : Bool, sym : Int) -> NativeKeyAction {
  if composing {
    if sym == 0xff0d || sym == 0xff8d {
      return CommitPreedit
    }
    if sym == 0xff1b {
      return CancelPreedit
    }
  }
  match native_key_name(sym) {
    Some(key) => DispatchKey(key)
    None => IgnoreKey
  }
}

///|
fn native_key_action_label(action : NativeKeyAction) -> String {
  match action {
    CommitPreedit => "commit_preedit"
    CancelPreedit => "cancel_preedit"
    DispatchKey(key) => "dispatch:" + key
    IgnoreKey => "ignore"
  }
}

///|
/// Route one native key event through the composing guard and, only for a
/// `DispatchKey` plan, deliver the key to the renderer DOM shim.
fn dispatch_native_key(
  rt : @electron_v2.ElectronV2Runtime,
  id : UInt64,
  sym : Int,
  flags? : Int = 0,
) -> Bool {
  guard rt.windows.get(id) is Some(win) else { return false }
  guard win.document_started else { return false }
  match plan_native_key(win.dom_ime.is_composing(), sym) {
    CommitPreedit => {
      // Confirm active preedit without leaking a plain submit Enter to JS;
      // the subsequent plain Enter arrives with is_composing() == false. The
      // committed text is forwarded to the renderer DOM once as compositionend
      // plus insertText, so the focused editor (e.g. DSH composer) actually
      // receives the Japanese text while this Enter does not submit.
      let preedit = win.dom_ime.preedit
      win.dom_ime.composition_end(preedit)
      let script = "typeof __emoonImeCommit === 'function' && __emoonImeCommit(" +
        Json::string(preedit).stringify() +
        ")"
      ignore(win.renderer_ctx.eval_json(script, "<ime-commit>"))
      // V8 kAuto microtask policy drains the entire microtask queue recursively in one checkpoint.
      ignore(win.isolate.perform_microtask_checkpoint())
      if @env.get_env_var("EMOON_TEST_IME_DIAGNOSTICS") == Some("1") {
        println(
          "emoon: test-ime event=commit id=\{id} utf8_bytes=\{@utf8.encode(preedit).length()}",
        )
      }
      false
    }
    CancelPreedit => {
      // Cancel composition only so it cannot collide with plain Esc shortcuts (e.g. Esc x 2).
      win.dom_ime.composition_end("")
      let script = "typeof __emoonImeCancel === 'function' && __emoonImeCancel()"
      ignore(win.renderer_ctx.eval_json(script, "<ime-cancel>"))
      // V8 kAuto microtask policy drains the entire microtask queue recursively in one checkpoint.
      ignore(win.isolate.perform_microtask_checkpoint())
      if @env.get_env_var("EMOON_TEST_IME_DIAGNOSTICS") == Some("1") {
        println("emoon: test-ime event=cancel id=\{id} utf8_bytes=0")
      }
      false
    }
    IgnoreKey => false
    DispatchKey(key) => {
      let script = "typeof __emoonDispatchKey === 'function' && (__emoonDispatchKey(" +
        Json::string(key).stringify() +
        "," + flags.to_string() + "), true)"
      guard win.renderer_ctx.eval_json(script, "<key>") == Some("true") else {
        return false
      }
      // V8 kAuto microtask policy drains the entire microtask queue recursively in one checkpoint.
      ignore(win.isolate.perform_microtask_checkpoint())
      if @env.get_env_var("EMOON_INPUT_DIAGNOSTICS") == Some("1") &&
        (
          key == "Enter" ||
          key == "Escape" ||
          key == "Tab" ||
          key == "Backspace" ||
          key == "Delete"
        ) {
        let diag = match
          win.renderer_ctx.eval_json(
            "JSON.stringify({ key: globalThis.__emoonLastKeyDiag ?? null, ws: globalThis.__emoonWsDiag ?? null })",
            "<key-diag>",
          ) {
          Some(v) => v
          None => "null"
        }
        println("emoon: key-diag id=\{id} key=\{key} diag=\{diag}")
      }
      true
    }
  }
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

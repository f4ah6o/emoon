///|
/// Positive replies are managed window IDs. Zero means no dispatcher.
/// Only one synchronous local classic script is supported.
fn dispatch_window(rt : @electron_v2.ElectronV2Runtime, request : String) -> Int {
  let message = try {
    @json.parse(request)
  } catch {
    _ => return -1
  }
  match message {
    Array([String("create"), String(title), Number(w, ..), Number(h, ..)]) => {
      if w <= 0 || h <= 0 || w > 2147483647 || h > 2147483647 ||
        w != w.to_int().to_double() || h != h.to_int().to_double() {
        return -1
      }
      match rt.create_window(title, w, h) {
        Err(_) => -1
        Ok(id) => {
          println("emoon: managed window id=\{id} size=\{w.to_int()}x\{h.to_int()} count=\{rt.window_count()}")
          id.to_int()
        }
      }
    }
    Array([String("loadFile"), Number(n, ..), String(path), preload]) => {
      if n < 1 || n > 2147483647 || n != n.to_int().to_double() {
        return -1
      }
      let id = n.to_int().to_uint64()
      guard rt.windows.get(id) is Some(win) else { return -1 }
      guard win.begin_document() is Ok(_) else { return -1 }
      let result = load_document(rt, id, path, preload)
      if result != n.to_int() {
        guard win.discard_document() is Ok(_) else { return -1 }
      }
      result
    }
    _ => -1
  }
}

///|
fn load_document(
  rt : @electron_v2.ElectronV2Runtime,
  id : UInt64,
  path : String,
  preload : Json,
) -> Int {
  guard rt.vfs.get_utf8(path) is Some(html) else { return -2 }
  match preload {
    Null => ()
    String(script) => {
      let result = run_preload(rt, id, script)
      if result != 0 { return result }
    }
    _ => return -1
  }
  guard rt.window_set_html(id, html) is Ok(_) else { return -1 }
  guard rt.window_render_to_gpui(id) is Ok(commands) else { return -3 }
  println("emoon: submitted document id=\{id} commands=\{commands}")
  run_renderer(rt, id, path, html)
}

///|
fn renderer_path(page : String, source : String) -> String? {
  let root = @html.parse_document_v2(source)
  let scripts : Array[@html.Element] = []
  fn visit(el : @html.Element) -> Unit {
    match el.tag {
      "base" | "script" => scripts.push(el)
      "template" | "noscript" => ()
      _ => for child in el.children {
        if child is Element(item) { visit(item) }
      }
    }
  }
  visit(root)
  guard scripts is [script] && script.tag == "script" &&
    script.attributes.length() == 1 && script.children.is_empty() else { return None }
  guard script.attributes.get("src") is Some(src) else { return None }
  let parts = page.split("/").map(p => p.to_owned()).collect()
  ignore(parts.pop())
  for p in src.split("/") {
    if p == "." { continue }
    if p == "" || p == ".." { return None }
    for c in p {
      match c {
        'a'..='z' | 'A'..='Z' | '0'..='9' | '_' | '-' | '.' => ()
        _ => return None
      }
    }
    parts.push(p.to_owned())
  }
  if src.has_suffix(".js") { Some(parts.join("/")) } else { None }
}

///|
fn run_renderer(rt : @electron_v2.ElectronV2Runtime, id : UInt64, page : String, source : String) -> Int {
  guard renderer_path(page, source) is Some(path) else { return -4 }
  guard rt.vfs.get_utf8(path) is Some(code) else { return -6 }
  guard rt.windows.get(id) is Some(win) else { return -1 }
  // The shim's document is separate from the submitted Crater layout.
  let setup = @electron_v2.react19_dom_bootstrap_js() +
    "document.readyState = 'loading';"
  guard win.renderer_ctx.eval_script(setup, path) is Ok(_) else { return -7 }
  // wait_dispatch owns this document until we return. Main is still
  // waiting for loadFile, so never wait for IPC or retain a continuation.
  let interactive =
    #|document.readyState = 'interactive';
    #|document.dispatchEvent(new Event('readystatechange'));
    #|document.dispatchEvent(new Event('DOMContentLoaded', { bubbles: true }));
  let complete =
    #|document.readyState = 'complete';
    #|document.dispatchEvent(new Event('readystatechange'));
    #|window.dispatchEvent(new Event('load'));
  for task in [code, interactive, complete] {
    guard win.renderer_ctx.eval_script(task, path) is Ok(_) else { return -7 }
    guard win.isolate.perform_microtask_checkpoint() is Ok(_) else { return -7 }
  }
  println("emoon: executed renderer id=\{id} path=\{path}")
  -8
}

///|
/// Positive replies are managed window IDs. Zero means no dispatcher.
fn dispatch_window(rt : @electron_v2.ElectronV2Runtime, request : String) -> Int {
  let message = try {
    @json.parse(request)
  } catch {
    _ => return -1
  }
  match message {
    Array(items) =>
      match items {
        [String("create"), String(title), Number(w, ..), Number(h, ..)] =>
          dispatch_create_window(rt, title, w, h, true)
        [
          String("create"),
          String(title),
          Number(w, ..),
          Number(h, ..),
          True,
        ] => dispatch_create_window(rt, title, w, h, true)
        [
          String("create"),
          String(title),
          Number(w, ..),
          Number(h, ..),
          False,
        ] => dispatch_create_window(rt, title, w, h, false)
        [String("setVisible"), Number(n, ..), True] => {
          if n < 1.0 || n > 2147483647.0 || n != n.to_int().to_double() {
            return -1
          }
          match rt.window_set_visible(n.to_int().to_uint64(), true) {
            Ok(_) => 0
            Err(_) => -1
          }
        }
        [String("setVisible"), Number(n, ..), False] => {
          if n < 1.0 || n > 2147483647.0 || n != n.to_int().to_double() {
            return -1
          }
          match rt.window_set_visible(n.to_int().to_uint64(), false) {
            Ok(_) => 0
            Err(_) => -1
          }
        }
        [String("destroy"), Number(n, ..)] => {
          if n < 1.0 || n > 2147483647.0 || n != n.to_int().to_double() {
            return -1
          }
          let id = n.to_int().to_uint64()
          let before = ipc_pending_count(rt, id)
          match rt.destroy_window(id) {
            Ok(_) => {
              let windows = rt.window_count()
              println(
                "emoon: destroyed window id=\{id} windows=\{windows}",
              )
              ipc_pending_release(rt, id, "destroy", before)
              0
            }
            Err(_) => -1
          }
        }
        [String("loadFile"), Number(n, ..), String(path), preload] =>
          dispatch_load_file(rt, n, path, preload, [], "linux")
        [
          String("loadFile"),
          Number(n, ..),
          String(path),
          preload,
          Array(argument_values),
          String(platform),
        ] => {
          let arguments : Array[String] = []
          for value in argument_values {
            guard value is String(text) else { return -1 }
            arguments.push(text)
          }
          dispatch_load_file(rt, n, path, preload, arguments, platform)
        }
        _ => -1
      }
    _ => -1
  }
}

///|
fn dispatch_create_window(
  rt : @electron_v2.ElectronV2Runtime,
  title : String,
  w : Double,
  h : Double,
  visible : Bool,
) -> Int {
  if w <= 0.0 || h <= 0.0 || w > 2147483647.0 || h > 2147483647.0 ||
    w != w.to_int().to_double() || h != h.to_int().to_double() {
    return -1
  }
  match rt.create_window(title, w, h, visible~) {
    Err(_) => -1
    Ok(id) => {
      println(
        "emoon: managed window id=\{id} size=\{w.to_int()}x\{h.to_int()} count=\{rt.window_count()}",
      )
      id.to_int()
    }
  }
}

///|
fn dispatch_load_file(
  rt : @electron_v2.ElectronV2Runtime,
  window_number : Double,
  path : String,
  preload : Json,
  arguments : Array[String],
  platform : String,
) -> Int {
  if window_number != window_number.to_int().to_double() ||
    window_number < 1.0 || window_number > 2147483647.0 {
    return -1
  }
  let n = window_number.to_int()
  let id = n.to_uint64()
  let pending_before = ipc_pending_count(rt, id)
  guard rt.windows.get(id) is Some(win) else { return -1 }
  guard win.begin_document() is Ok(_) else { return -1 }
  ipc_begin_load(rt, id)
  ipc_pending_release(rt, id, "document-replacement", pending_before)
  let result = load_document(
    rt,
    id,
    path,
    preload,
    additional_arguments=arguments,
    platform~,
  )
  if result != n {
    guard win.discard_document() is Ok(_) else { return -1 }
  }
  result
}

///|
fn load_document(
  rt : @electron_v2.ElectronV2Runtime,
  id : UInt64,
  path : String,
  preload : Json,
  additional_arguments? : Array[String] = [],
  platform? : String = "linux",
) -> Int {
  guard rt.read_resource_utf8(path) is Some(html) else { return -2 }
  match preload {
    Null => ()
    String(script) => {
      let result = run_preload(
        rt,
        id,
        script,
        additional_arguments,
        platform,
      )
      if result != 0 { return result }
      ipc_stage_outbox(rt, id, true)
    }
    _ => return -1
  }
  let css = collect_stylesheets(rt, path, html)
  // Browser UA default: the HTML hidden attribute removes an element from layout.
  css.push("[hidden]{display:none !important}")
  guard rt.window_set_html(id, html, css~) is Ok(_) else { return -1 }
  guard rt.window_render_to_gpui(id) is Ok(commands) else { return -3 }
  println("emoon: submitted document id=\{id} commands=\{commands}")
  let rendered = run_renderer(rt, id, path, html, css)
  if rendered == 0 {
    id.to_int()
  } else {
    rendered
  }
}

///|
fn strip_query_and_fragment(reference : String) -> String {
  let mut end = reference.length()
  match reference.find("?") {
    Some(index) => if index < end { end = index }
    None => ()
  }
  match reference.find("#") {
    Some(index) => if index < end { end = index }
    None => ()
  }
  reference.exact_view(start=0, end=end).to_owned()
}

///|
/// Resolve a local relative resource reference against the current document
/// path. Remote schemes, absolute paths, queries/fragments on unsafe names and
/// escapes above the application root are rejected.
fn resolve_relative(page : String, reference : String) -> String? {
  let raw = strip_query_and_fragment(reference)
  if raw == "" || raw.has_prefix("/") || raw.contains("://") ||
    raw.has_prefix("data:") || raw.has_prefix("javascript:") ||
    raw.has_prefix("mailto:") || raw.has_prefix("blob:") {
    return None
  }
  let parts = page.split("/").map(p => p.to_owned()).collect()
  if parts.is_empty() {
    return None
  }
  ignore(parts.pop())
  for part in raw.split("/") {
    let text = part.to_owned()
    if text == "" || text == "." {
      continue
    }
    if text == ".." {
      if parts.is_empty() {
        return None
      }
      ignore(parts.pop())
      continue
    }
    for c in text {
      match c {
        'a'..='z' | 'A'..='Z' | '0'..='9' | '_' | '-' | '.' | '@' | '+' | '~' => ()
        _ => return None
      }
    }
    parts.push(text)
  }
  if parts.is_empty() {
    None
  } else {
    Some(parts.join("/"))
  }
}

///|
fn collect_stylesheets(
  rt : @electron_v2.ElectronV2Runtime,
  page : String,
  source : String,
) -> Array[String] {
  let root = @html.parse_document_v2(source)
  let css : Array[String] = []
  fn visit(el : @html.Element) -> Unit {
    match el.tag {
      "style" => {
        let mut text = ""
        for child in el.children {
          if child is Text(part) {
            text += part
          }
        }
        if text != "" {
          css.push(text)
        }
      }
      "link" => {
        let rel = match el.attributes.get("rel") {
          Some(value) => value.to_lower()
          None => ""
        }
        if rel.contains("stylesheet") {
          match el.attributes.get("href") {
            Some(href) =>
              match resolve_relative(page, href) {
                Some(path) =>
                  match load_css_with_imports(rt, path, 0) {
                    Some(text) => css.push(text)
                    None => ()
                  }
                None => ()
              }
            None => ()
          }
        }
      }
      "template" | "noscript" => ()
      _ =>
        for child in el.children {
          if child is Element(item) {
            visit(item)
          }
        }
    }
  }
  visit(root)
  css
}

///|
fn strip_css_quotes(text : String) -> String {
  let trimmed = text.trim()
  if trimmed.length() >= 2 {
    let first = trimmed.get_char(0)
    let last = trimmed.get_char(trimmed.length() - 1)
    if (first is Some('"') && last is Some('"')) ||
      (first is Some('\'') && last is Some('\'')) {
      return trimmed.exact_view(start=1, end=trimmed.length() - 1).to_owned()
    }
  }
  trimmed.to_owned()
}

///|
fn css_import_target(statement : String) -> String? {
  match statement.find("url(") {
    Some(index) => {
      let rest = statement.exact_view(start=index + 4).to_owned()
      match rest.find(")") {
        Some(end) => Some(strip_css_quotes(rest.exact_view(start=0, end=end).to_owned()))
        None => None
      }
    }
    None => {
      match statement.find("\"") {
        Some(start) => {
          let rest = statement.exact_view(start=start + 1).to_owned()
          match rest.find("\"") {
            Some(end) => Some(rest.exact_view(start=0, end=end).to_owned())
            None => None
          }
        }
        None =>
          match statement.find("'") {
            Some(start) => {
              let rest = statement.exact_view(start=start + 1).to_owned()
              match rest.find("'") {
                Some(end) => Some(rest.exact_view(start=0, end=end).to_owned())
                None => None
              }
            }
            None => None
          }
      }
    }
  }
}

///|
fn load_css_with_imports(
  rt : @electron_v2.ElectronV2Runtime,
  path : String,
  depth : Int,
) -> String? {
  guard rt.read_resource_utf8(path) is Some(source) else { return None }
  if depth >= 4 {
    return Some(source)
  }
  let out = StringBuilder()
  let mut rest = source
  let mut imports = 0
  while imports < 32 {
    match rest.find("@import") {
      Some(index) => {
        out.write_string(rest.exact_view(start=0, end=index).to_owned())
        let after = rest.exact_view(start=index + 7).to_owned()
        match after.find(";") {
          Some(end) => {
            let statement = after.exact_view(start=0, end=end).to_owned()
            match css_import_target(statement) {
              Some(target) =>
                match resolve_relative(path, target) {
                  Some(import_path) =>
                    match load_css_with_imports(rt, import_path, depth + 1) {
                      Some(imported) => out.write_string("\n" + imported + "\n")
                      None => ()
                    }
                  None => ()
                }
              None => ()
            }
            rest = after.exact_view(start=end + 1).to_owned()
            imports = imports + 1
          }
          None => {
            out.write_string(rest)
            rest = ""
            break
          }
        }
      }
      None => {
        out.write_string(rest)
        rest = ""
        break
      }
    }
  }
  if rest != "" {
    out.write_string(rest)
  }
  Some(out.to_string())
}

///|
fn collect_scripts(
  page : String,
  source : String,
) -> Result[Array[(String?, String)], String] {
  let root = @html.parse_document_v2(source)
  let scripts : Array[(String?, String)] = []
  let mut error : String? = None
  fn visit(el : @html.Element) -> Unit {
    if error is Some(_) {
      return
    }
    match el.tag {
      "base" => error = Some("base element is unsupported")
      "template" | "noscript" => ()
      "script" => {
        let script_type = match el.attributes.get("type") {
          Some(value) => value.trim().to_lower().to_owned()
          None => ""
        }
        if script_type != "" && script_type != "text/javascript" &&
          script_type != "application/javascript" {
          error = Some("unsupported script type: " + script_type)
          return
        }
        match el.attributes.get("src") {
          Some(src) =>
            match resolve_relative(page, src) {
              Some(path) => scripts.push((Some(path), ""))
              None => error = Some("invalid script source")
            }
          None => {
            let mut code = ""
            for child in el.children {
              if child is Text(part) {
                code += part
              }
            }
            if code != "" {
              scripts.push((None, code))
            }
          }
        }
      }
      _ =>
        for child in el.children {
          if child is Element(item) {
            visit(item)
          }
        }
    }
  }
  visit(root)
  match error {
    Some(message) => Err(message)
    None => Ok(scripts)
  }
}

///|
fn renderer_path(page : String, source : String) -> String? {
  match collect_scripts(page, source) {
    Ok(scripts) =>
      match scripts {
        [(Some(path), _)] => Some(path)
        _ => None
      }
    Err(_) => None
  }
}

///|
fn run_renderer(
  rt : @electron_v2.ElectronV2Runtime,
  id : UInt64,
  page : String,
  source : String,
  css : Array[String],
) -> Int {
  let scripts = match collect_scripts(page, source) {
    Ok(items) => items
    Err(_) => return -4
  }
  let mut renderer_log_path = page
  let mut found_renderer_path = false
  for script in scripts {
    if !found_renderer_path {
      match script {
        (Some(path), _) => {
          renderer_log_path = path
          found_renderer_path = true
        }
        _ => ()
      }
    }
  }
  guard rt.windows.get(id) is Some(win) else { return -1 }
  let setup = @electron_v2.react19_dom_bootstrap_js() +
    "document.readyState = 'loading';"
  guard win.renderer_ctx.eval_script(setup, page) is Ok(_) else { return -7 }
  let body_call = "__emoonSetBodyHtml(" +
    Json::string(source).stringify() +
    ");"
  guard win.renderer_ctx.eval_script(body_call, page) is Ok(_) else { return -7 }
  guard win.isolate.perform_microtask_checkpoint() is Ok(_) else { return -7 }
  for script in scripts {
    let (code, filename) = match script {
      (Some(path), _) =>
        match rt.read_resource_utf8(path) {
          Some(text) => (text, path)
          None => return -6
        }
      (None, inline) => (inline, page)
    }
    guard win.renderer_ctx.eval_script(code, filename) is Ok(_) else {
      return -7
    }
    guard win.isolate.perform_microtask_checkpoint() is Ok(_) else { return -7 }
  }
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
  for task in [interactive, complete] {
    guard win.renderer_ctx.eval_script(task, page) is Ok(_) else { return -7 }
    guard win.isolate.perform_microtask_checkpoint() is Ok(_) else { return -7 }
  }
  ipc_stage_outbox(rt, id, true)
  let serialized = match
    win.renderer_ctx.eval_json("__emoonSerializeDocument()", page) {
    Some(json) =>
      match (try { @json.parse(json) } catch { _ => return -7 }) {
        String(text) => text
        _ => return -7
      }
    None => return -7
  }
  guard rt.window_set_html(id, serialized, css~) is Ok(_) else { return -3 }
  guard rt.window_render_to_gpui(id) is Ok(commands) else { return -3 }
  println("emoon: rendered document id=\{id} commands=\{commands}")
  println("emoon: executed renderer id=\{id} path=\{renderer_log_path}")
  0
}

///|
/// Serialize the live renderer DOM and submit it to Crater/GPUI as the new
/// layout input. Returns true when the update was submitted.
fn sync_renderer_dom(rt : @electron_v2.ElectronV2Runtime, id : UInt64) -> Bool {
  guard rt.windows.get(id) is Some(win) else { return false }
  let serialized = match
    win.renderer_ctx.eval_json("__emoonSerializeDocument()", "<serialize>") {
    Some(json) =>
      match (try { @json.parse(json) } catch { _ => return false }) {
        String(text) => Some(text)
        _ => None
      }
    None => None
  }
  guard serialized is Some(html) else { return false }
  let css = win.css
  match rt.window_set_html(id, html, css~) {
    Err(_) => false
    Ok(_) => {
      ignore(rt.window_render_to_gpui(id))
      true
    }
  }
}

///|
fn dispatch_pointer_click(
  rt : @electron_v2.ElectronV2Runtime,
  window_id : UInt64,
  x : Double,
  y : Double,
) -> Unit {
  let target = match rt.window_hit_test_id(window_id, x, y) {
    Ok(Some(target_id)) => target_id
    _ => return
  }
  guard rt.windows.get(window_id) is Some(win) else { return }
  let script = "(() => { const el = document.getElementById(" +
    Json::string(target).stringify() +
    "); if (!el) return false; for (const type of ['mousedown', 'mouseup', 'click']) el.dispatchEvent(new MouseEvent(type, { bubbles: true, button: 0 })); return true; })()"
  guard win.renderer_ctx.eval_json(script, "<input>") == Some("true") else {
    return
  }
  let mut checkpoints = 0
  while checkpoints < 8 {
    ignore(win.isolate.perform_microtask_checkpoint())
    checkpoints = checkpoints + 1
  }
  if sync_renderer_dom(rt, window_id) {
    println("emoon: dispatched click id=\{window_id} target=\{target}")
  }
}

///|
fn pump_renderer_timers(rt : @electron_v2.ElectronV2Runtime) -> Unit {
  let ids : Array[UInt64] = []
  for id, _ in rt.windows {
    ids.push(id)
  }
  for id in ids {
    match rt.windows.get(id) {
      Some(win) =>
        if win.document_started {
          let probe = "typeof __emoonRunTimers === 'function' && __emoonRunTimers()"
          if win.renderer_ctx.eval_json(probe, "<timers>") == Some("true") {
            let mut checkpoints = 0
            while checkpoints < 8 {
              ignore(win.isolate.perform_microtask_checkpoint())
              checkpoints = checkpoints + 1
            }
            ignore(sync_renderer_dom(rt, id))
          }
        }
      None => ()
    }
  }
}

///|
/// Non-blocking UI pump invoked by the owner wait loop while Main runs.
/// Handles real pointer/keyboard events from the native window backend.
fn pump_ui(rt : @electron_v2.ElectronV2Runtime) -> Unit {
  pump_renderer_timers(rt)
  let mut running = true
  while running {
    match @gpui_rs.poll_event() {
      Some(event) =>
        match event.kind {
          1 =>
            if event.button == 0 || event.button == 1 {
              dispatch_pointer_click(rt, event.window_id, event.x, event.y)
            }
          3 => dispatch_native_key(rt, event.window_id, event.button)
          4 => {
            let _ = rt.window_set_visible(event.window_id, false)
          }
          _ => ()
        }
      None => running = false
    }
  }
}

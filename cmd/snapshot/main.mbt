///|
fn find_arg(args : Array[String], flag : String) -> String? {
  for i = 0; i < args.length(); i = i + 1 {
    if args[i] == flag && i + 1 < args.length() {
      return Some(args[i + 1])
    }
  }
  None
}

///|
fn has_flag(args : Array[String], flag : String) -> Bool {
  for a in args {
    if a == flag {
      return true
    }
  }
  false
}

///|
fn parse_int_or(s : String, fallback : Int) -> Int {
  let mut acc = 0
  let mut any = false
  for ch in s {
    if ch >= '0' && ch <= '9' {
      acc = acc * 10 + (ch.to_int() - '0'.to_int())
      any = true
    } else {
      return fallback
    }
  }
  if any {
    acc
  } else {
    fallback
  }
}

///|
fn load_fetch_fixtures(
  path : String,
) -> Result[@electron.FetchHandler, String] {
  let raw = try {
    @fs.read_file_to_string(path)
  } catch {
    @fs.IOError(m) => return Err("failed to read fetch fixtures: " + m)
  }
  let parsed = try {
    @json.parse(raw)
  } catch {
    e => return Err("invalid fetch fixtures JSON: " + e.to_string())
  }
  match parsed {
    Object(map) =>
      Ok(fn(url, _meth, _body) {
        match map.get(url) {
          Some(String(s)) => @electron.FetchResponse::ok(s)
          Some(v) => @electron.FetchResponse::ok(v.stringify())
          None =>
            @electron.FetchResponse::new(
              404,
              "{\"error\":\"not found\"}",
            )
        }
      })
    _ => Err("fetch fixtures JSON must be an object mapping URL -> JSON body")
  }
}

///|
/// Pure MoonBit visual snapshot exporter for VRT and `mizchi/vlmkit` comparisons.
/// Boots an emoon bundle, optionally enables disk persistence (`--data-dir`),
/// host `fetch()` fixtures (`--fetch-fixtures`) or real OS HTTP/HTTPS (`--live-fetch`),
/// advances timers (`--tick-ms`), and dispatches a click (`--click <element-id>`), writing:
/// - `<out>.svg`  (exact Crater -> gpui.mbt SceneSnapshot vector render)
/// - `<out>.json` (structured layout / quad / text / hit-box metadata)
/// - `<out>.html` (live serialized DOM after JS/ESM execution)
fn main {
  let args = @env.args()
  let out_prefix = match find_arg(args, "--out") {
    Some(p) => p
    None => "/tmp/emoon-snapshot"
  }
  let tick_ms = match find_arg(args, "--tick-ms") {
    Some(s) => parse_int_or(s, 0)
    None => 0
  }
  let click_id = find_arg(args, "--click")
  let data_dir = match find_arg(args, "--data-dir") {
    Some(d) => d
    None => ""
  }
  let live_fetch = has_flag(args, "--live-fetch")
  let fetch_handler : @electron.FetchHandler? = match
    find_arg(args, "--fetch-fixtures") {
    Some(p) =>
      match load_fetch_fixtures(p) {
        Ok(h) => Some(h)
        Err(msg) => {
          println("error: " + msg)
          return
        }
      }
    None =>
      if live_fetch {
        Some(@electron.live_http_fetch_handler())
      } else {
        None
      }
  }
  let selected = match @host.resolve_bundle_from_args(args) {
    Ok(s) => s
    Err(msg) => {
      println("error: " + msg)
      return
    }
  }
  let rt = match
    @electron.ElectronRuntime::boot(
      selected.bundle,
      selected.main_entry,
      data_dir~,
      fetch_handler~,
    ) {
    Ok(r) => r
    Err(e) => {
      println("boot error: " + e)
      return
    }
  }
  if tick_ms > 0 {
    let _ = rt.tick(tick_ms)
  }
  match click_id {
    Some(id) => {
      let _ = rt.dispatch_click(id)
      if tick_ms > 0 {
        let _ = rt.tick(tick_ms)
      }
    }
    None => ()
  }
  let (w, h) = rt.window_size()
  let html = match rt.current_html() {
    Ok(s) => s
    Err(e) => {
      println("serialize error: " + e)
      return
    }
  }
  let snap = @paint_bridge.render_html_to_visual_snapshot(
    html,
    rt.css_files(),
    w,
    h,
    svg_assets=rt.svg_assets(),
  )
  let svg_path = out_prefix + ".svg"
  let json_path = out_prefix + ".json"
  let html_path = out_prefix + ".html"
  try {
    @fs.write_string_to_file(svg_path, snap.svg)
    @fs.write_string_to_file(json_path, snap.layout_json)
    @fs.write_string_to_file(html_path, html)
    println(
      "[emoon-snapshot] app=" +
      selected.label +
      " size=" +
      w.to_int().to_string() +
      "x" +
      h.to_int().to_string() +
      " quads=" +
      snap.quad_count.to_string() +
      " texts=" +
      snap.text_count.to_string() +
      " hits=" +
      snap.hit_count.to_string() +
      " -> " +
      svg_path,
    )
  } catch {
    @fs.IOError(m) => println("write error: " + m)
  }
}

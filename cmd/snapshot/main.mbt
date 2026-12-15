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
/// Pure MoonBit visual snapshot exporter for VRT and `mizchi/vlmkit` comparisons.
/// Boots an emoon bundle, optionally advances timers (`--tick-ms`) and dispatches
/// a click (`--click <element-id>`), and writes:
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
  let selected = match @host.resolve_bundle_from_args(args) {
    Ok(s) => s
    Err(msg) => {
      println("error: " + msg)
      return
    }
  }
  let rt = match
    @electron.ElectronRuntime::boot(selected.bundle, selected.main_entry) {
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

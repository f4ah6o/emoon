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
fn format_ms_div(total_ms : UInt64, count : Int) -> String {
  if count <= 0 {
    return "0.00"
  }
  let avg = total_ms.to_double() / count.to_double()
  let scaled = (avg * 100.0 + 0.5).to_int()
  let whole = scaled / 100
  let frac = scaled % 100
  let frac_str = if frac < 10 {
    "0" + frac.to_string()
  } else {
    frac.to_string()
  }
  whole.to_string() + "." + frac_str
}

///|
/// Single-binary benchmark for emoon running unmodified Stretchly v1.22.1
/// `miniBreak.html` + 4 CSS stylesheets + `miniBreak-renderer.js` + 5 ESM files.
/// Pass `--once` to run a single cold instance (for wall-clock & single-instance peak RSS).
fn main {
  let once_only = has_flag(@env.args(), "--once")
  let bundle = @assets.stretchly_real_bundle()
  let mut embedded_bytes = 0
  for p in bundle.list_paths() {
    match bundle.get(p) {
      Some(s) => embedded_bytes = embedded_bytes + s.length()
      None => ()
    }
  }

  // 1. Cold boot (3-realm JS engine + main/preload + HTML/CSS + 6-file ESM graph + async window.onload)
  let t0 = @env.now()
  let rt0 = match
    @electron.ElectronRuntime::boot(bundle, "emoon-stretchly-main.js") {
    Ok(r) => r
    Err(e) => {
      println("boot error: " + e)
      return
    }
  }
  let t1 = @env.now()
  let cold_boot_ms = t1 - t0

  // 2. First Crater + GPUI SceneSnapshot render
  let (w, h) = rt0.window_size()
  let css_files = rt0.css_files()
  let html0 = match rt0.current_html() {
    Ok(s) => s
    Err(e) => {
      println("html error: " + e)
      return
    }
  }
  let r0 = @env.now()
  let frame0 = match
    @paint_bridge.render_html_to_scene(html0, css_files, w, h, 1.0) {
    Ok(f) => f
    Err(e) => {
      println("render error: " + e)
      return
    }
  }
  let r1 = @env.now()
  let cold_render_ms = r1 - r0

  if once_only {
    let _ = rt0.tick(100)
    let _ = rt0.dispatch_click("postpone")
    println(
      "once_mode: cold_boot_ms=" +
      cold_boot_ms.to_string() +
      " cold_render_ms=" +
      cold_render_ms.to_string() +
      " quads=" +
      frame0.quad_count.to_string() +
      " texts=" +
      frame0.text_count.to_string() +
      " hits=" +
      frame0.hits.length().to_string(),
    )
    return
  }

  // 3. Steady-state boot average (N = 20)
  let boot_iters = 20
  let tb0 = @env.now()
  for _i = 0; _i < boot_iters; _i = _i + 1 {
    match @electron.ElectronRuntime::boot(bundle, "emoon-stretchly-main.js") {
      Ok(_) => ()
      Err(e) => {
        println("boot iter error: " + e)
        return
      }
    }
  }
  let tb1 = @env.now()
  let boot_total_ms = tb1 - tb0

  // 4. Steady-state Crater + GPUI render average (N = 50)
  let render_iters = 50
  let tr0 = @env.now()
  for _i = 0; _i < render_iters; _i = _i + 1 {
    let _ = @paint_bridge.render_html_to_scene(html0, css_files, w, h, 1.0)
  }
  let tr1 = @env.now()
  let render_total_ms = tr1 - tr0

  // 5. Real setInterval(100ms) timer ticks + DOM repaint (N = 50 ticks = 5s simulated)
  let tick_iters = 50
  let tt0 = @env.now()
  let mut fired_total = 0
  for _i = 0; _i < tick_iters; _i = _i + 1 {
    match rt0.tick(100) {
      Ok(n) => fired_total = fired_total + n
      Err(_) => ()
    }
    if rt0.is_dom_dirty() {
      match rt0.current_html() {
        Ok(h_now) => {
          let _ = @paint_bridge.render_html_to_scene(h_now, css_files, w, h, 1.0)
          rt0.clear_dom_dirty()
        }
        Err(_) => ()
      }
    }
  }
  let tt1 = @env.now()
  let tick_total_ms = tt1 - tt0

  // 6. Click IPC roundtrip (#postpone -> runOnce -> contextBridge -> ipcRenderer.invoke -> ipcMain)
  let tc0 = @env.now()
  let clicked = match rt0.dispatch_click("postpone") {
    Ok(b) => b
    Err(e) => {
      println("click error: " + e)
      return
    }
  }
  let tc1 = @env.now()
  let click_ms = tc1 - tc0

  println(
    "=== emoon Single-Binary Benchmark (Unmodified Stretchly v1.22.1 miniBreak) ===",
  )
  println(
    "embedded_assets: " +
    bundle.len().to_string() +
    " files (" +
    embedded_bytes.to_string() +
    " bytes, incl. 11 unmodified Stretchly files)",
  )
  println(
    "first_frame: title=\"" +
    rt0.window_title() +
    "\" css=" +
    css_files.length().to_string() +
    " quads=" +
    frame0.quad_count.to_string() +
    " texts=" +
    frame0.text_count.to_string() +
    " hits=" +
    frame0.hits.length().to_string(),
  )
  println("cold_boot_ms: " + cold_boot_ms.to_string() + " ms")
  println("cold_render_ms: " + cold_render_ms.to_string() + " ms")
  println(
    "avg_boot_ms (" +
    boot_iters.to_string() +
    "x): " +
    format_ms_div(boot_total_ms, boot_iters) +
    " ms",
  )
  println(
    "avg_render_ms (" +
    render_iters.to_string() +
    "x): " +
    format_ms_div(render_total_ms, render_iters) +
    " ms",
  )
  println(
    "timer_tick_and_repaint (" +
    tick_iters.to_string() +
    "x 100ms, fired=" +
    fired_total.to_string() +
    "): total=" +
    tick_total_ms.to_string() +
    " ms, avg=" +
    format_ms_div(tick_total_ms, tick_iters) +
    " ms/tick",
  )
  println(
    "click_ipc_roundtrip: handled=" +
    clicked.to_string() +
    ", elapsed=" +
    click_ms.to_string() +
    " ms",
  )
}

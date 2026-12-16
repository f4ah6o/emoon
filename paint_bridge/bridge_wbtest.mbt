///|
test "render_html_to_scene produces quads, text, and working hit test" {
  let html =
    #|<!doctype html>
    #|<html>
    #|  <body style="margin: 0; padding: 16px; background: #1e1e2e;">
    #|    <div id="card" style="width: 320px; height: 180px; background: #313244; padding: 16px;">
    #|      <div id="title" style="color: #cdd6f4; font-size: 20px;">Stretchly Break</div>
    #|      <div id="skip-btn" style="width: 140px; height: 40px; margin-top: 20px; background: #89b4fa; color: #11111b;">Skip Break</div>
    #|    </div>
    #|  </body>
    #|</html>
  let frame = match render_html_to_scene(html, [], 640.0, 480.0, 1.0) {
    Ok(f) => f
    Err(e) => fail("render_html_to_scene failed: " + e)
  }
  assert_true(frame.quad_count >= 2)
  assert_true(frame.text_count >= 2)
  assert_true(frame.snapshot.items().length() >= 4)

  // Find #skip-btn in hits and verify hit_test_id hits its center.
  let mut skip_box : HitEntry? = None
  for h in frame.hits {
    if h.id == "skip-btn" {
      skip_box = Some(h)
    }
  }
  match skip_box {
    Some(b) => {
      let cx = b.x + b.width / 2.0
      let cy = b.y + b.height / 2.0
      assert_eq(frame.hit_test_id(cx, cy), Some("skip-btn"))
    }
    None => fail("skip-btn not found in hit table")
  }
}

///|
test "render_html_to_visual_snapshot exports SVG and layout JSON" {
  let html =
    #|<!doctype html>
    #|<html>
    #|  <body style="margin: 0; padding: 12px; background: #1e1e2e;">
    #|    <div id="hero" style="width: 240px; height: 60px; background: #89b4fa; color: #11111b; font-size: 18px;">Hello Snapshot</div>
    #|  </body>
    #|</html>
  let snap = render_html_to_visual_snapshot(html, [], 320.0, 200.0)
  assert_true(snap.quad_count >= 1)
  assert_true(snap.text_count >= 1)
  assert_true(snap.svg.contains("<svg"))
  assert_true(snap.svg.contains("Hello Snapshot"))
  assert_true(snap.layout_json.contains("\"viewport\""))
  assert_true(snap.layout_json.contains("\"id\":\"hero\""))
}

///|
test "resolve_viewport_units converts vh and vw to px and single-side border/radius emit in snapshot" {
  assert_eq(
    resolve_viewport_units(
      "grid-template: 85vh 10vh / 100px auto 100px; width: 50vw;",
      640.0,
      400.0,
    ),
    "grid-template: 340px 40px / 100px auto 100px; width: 320px;",
  )
  let html =
    #|<!doctype html>
    #|<html>
    #|  <body style="margin: 0; background: #0d1117;">
    #|    <div id="hdr" style="width: 200px; height: 32px; border-bottom: 1px solid #30363d;">Header</div>
    #|    <div id="pill" style="width: 80px; height: 24px; background: #1f6feb; border-radius: 12px;">3 unread</div>
    #|  </body>
    #|</html>
  let snap = render_html_to_visual_snapshot(html, [], 320.0, 200.0)
  assert_true(snap.svg.contains("rx=\"12\""))
  assert_true(snap.svg.contains("fill=\"rgb(48,54,61)\""))
  let frame = match render_html_to_scene(html, [], 320.0, 200.0, 1.0) {
    Ok(f) => f
    Err(e) => fail("render_html_to_scene failed: " + e)
  }
  assert_true(frame.quad_count >= 3)
}

///|
test "resolve_css_variables substitutes :root custom properties and fallbacks" {
  let css = ":root { --bg: #403f4d; --green: #62dca5; } body { background: var(--bg); color: var(--missing, #fafafa); border-color: var(--green); }"
  let prepared = prepare_external_css([css], 480.0, 560.0)
  let out = prepared[1]
  assert_true(out.contains("background: #403f4d"))
  assert_true(out.contains("color: #fafafa"))
  assert_true(out.contains("border-color: #62dca5"))
}

///|
test "resolve_css_variables resolves multi-pass chained Primer and Tailwind custom properties" {
  let css =
    #|:root {
    #|  --bgColor-default: #0d1117;
    #|  --bgColor-neutral-muted: #161b22;
    #|}
    #|[data-color-mode] {
    #|  --gitify-bg: var(--bgColor-default);
    #|  --gitify-footer: var(--bgColor-neutral-muted);
    #|}
    #|body { background-color: var(--gitify-bg); }
    #|footer { background-color: var(--gitify-footer); }
  let prepared = prepare_external_css([css], 500.0, 400.0)
  let out = prepared[1]
  assert_true(out.contains("background-color: #0d1117"))
  assert_true(out.contains("background-color: #161b22"))
}

///|
test "repeated cyclic variables cannot expand without bound" {
  let css = ":root { --x: var(--x)var(--x)var(--x); } p { color: var(--x); }"
  let prepared = prepare_external_css([css], 400.0, 300.0)
  assert_true(prepared[1].length() < 4096)
}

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
test "decode_svg_data_uri supports percent-encoded and base64 SVG icons" {
  let pct_uri = "data:image/svg+xml;utf8,%3Csvg%20viewBox%3D%220%200%2020%2020%22%3E%3Cpath%20d%3D%22M2%2010L8%2016L18%204%22%20stroke%3D%22currentColor%22/%3E%3C/svg%3E"
  match decode_svg_data_uri(pct_uri) {
    Some(xml) => {
      assert_true(xml.contains("<path"))
      match parse_svg_icon(xml) {
        Some(icon) => {
          assert_eq(icon.view_w, 20.0)
          assert_eq(icon.elements.length(), 1)
        }
        None => fail("expected parsed SVG icon")
      }
    }
    None => fail("expected decoded percent SVG")
  }
  // Base64 of `<svg viewBox="0 0 16 16"><circle cx="8" cy="8" r="6"/></svg>`
  let b64_uri = "data:image/svg+xml;base64,PHN2ZyB2aWV3Qm94PSIwIDAgMTYgMTYiPjxjaXJjbGUgY3g9IjgiIGN5PSI4IiByPSI2Ii8+PC9zdmc+"
  match decode_svg_data_uri(b64_uri) {
    Some(xml) =>
      match parse_svg_icon(xml) {
        Some(icon) => {
          assert_eq(icon.view_w, 16.0)
          assert_eq(icon.elements.length(), 1)
        }
        None => fail("expected parsed base64 SVG icon")
      }
    None => fail("expected decoded base64 SVG")
  }
}

///|
test "render_html_to_visual_snapshot renders bundled img SVG and CSS data URI SVG icons" {
  let html =
    #|<!doctype html><html><body>
    #|  <a id="postpone"><img src="images/breaks/break-postpone.svg" style="width:20px;height:20px;" /></a>
    #|  <button id="check-btn" class="icon-check" style="width:24px;height:24px;"></button>
    #|</body></html>
  let css =
    #|body { background-color: #478484; color: #ffffff; }
    #|a img { filter: invert(100%); width: 20px; height: 20px; }
    #|.icon-check { background-image: url("data:image/svg+xml;utf8,%3Csvg%20viewBox%3D%220%200%2024%2024%22%3E%3Cpolyline%20points%3D%224,12%2010,18%2020,6%22%20stroke%3D%22%23ffffff%22%20stroke-width%3D%222%22%20fill%3D%22none%22/%3E%3C/svg%3E"); }
  let assets : Map[String, String] = Map([
    (
      "images/breaks/break-postpone.svg",
      "<svg viewBox=\"0 0 20 20\"><path d=\"M4 10h6V3\"/></svg>",
    ),
  ])
  let snap = render_html_to_visual_snapshot(html, [css], 320.0, 200.0, svg_assets=assets)
  assert_true(snap.svg.contains("<path d=\"M4 10h6V3\""))
  assert_true(snap.svg.contains("fill=\"rgba(255,255,255,0.92)\""))
  assert_true(snap.svg.contains("<polyline points=\"4,12 10,18 20,6\""))
  let scene = render_html_to_scene(html, [css], 320.0, 200.0, 1.0, svg_assets=assets)
  match scene {
    Ok(frame) => assert_true(frame.quad_count >= 3)
    Err(e) => fail(e)
  }
}

///|
test "wrap_text_lines and text-align center render multi-line tspan and centered grid track" {
  let lines = wrap_text_lines(
    "Look away from the screen and focus on something 20 feet away.",
    440.0,
    30.0,
  )
  assert_true(lines.length() >= 2)
  let html =
    #|<!doctype html><html><body>
    #|  <div class="breaks">
    #|    <div><div class="idea">Look away from the screen and focus on something 20 feet away.</div><progress value="18" max="20"></progress></div>
    #|  </div>
    #|</body></html>
  let css =
    #|body { margin: 0; }
    #|.breaks { display: grid; grid-template: 85vh 10vh / 100px auto 100px; justify-items: center; }
    #|.breaks > * { grid-column: 2 / span 1; }
    #|.breaks > :nth-child(1) { text-align: center; }
    #|.idea { font-size: 30px; color: #ffffff; }
  let snap = render_html_to_visual_snapshot(html, [css], 640.0, 400.0)
  assert_true(snap.svg.contains("text-anchor=\"middle\""))
  assert_true(snap.svg.contains("<tspan"))
  assert_true(snap.svg.contains("x=\"320\""))
}

///|
test "font-weight inheritance, grid repeat expansion, and circular border-radius 50%" {
  assert_eq(
    expand_grid_repeat_and_radii("grid-template-columns: repeat(3, 1fr); border-radius: 50%;"),
    "grid-template-columns: 1fr 1fr 1fr; border-radius: 999px;",
  )
  let html =
    #|<!doctype html><html><body>
    #|  <div class="idea">Light Weight Title</div>
    #|  <button class="play" style="width:60px;height:60px;background:#000000;"></button>
    #|</body></html>
  let css =
    #|body { margin: 0; }
    #|.idea { font-size: 30px; font-weight: 300; color: #ffffff; }
    #|.play { border-radius: 50%; }
  let snap = render_html_to_visual_snapshot(html, [css], 400.0, 200.0)
  assert_true(snap.svg.contains("font-weight=\"300\""))
  assert_true(snap.svg.contains("rx=\"30\""))
}

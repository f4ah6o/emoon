///|
test "supported convex spans are bounded independently of enormous CSS dimensions" {
  let css =
    #|body{margin:0}div{position:absolute;left:0;top:0;width:10000000px;height:10000000px;box-sizing:border-box;
    #|border-radius:96px;corner-shape:bevel;background:rgba(17,34,51,.5);border:96px solid #643f88}
  let visible = render_html_to_display_list("<div></div>", [css], 180, 150)
  // A row whose solid middle spans millions of pixels emits a single
  // span, not millions of per-pixel commands. Integer strokes also
  // ensure samples never cross the inner-edge depth within one row.
  assert_true(visible.cmds.length() > 10 && visible.cmds.length() < 20000)
  let offscreen = render_html_to_display_list("<div></div>", [css + "div{left:-20000000px;top:-20000000px}"], 180, 150)
  assert_true(offscreen.cmds.length() < 20000)
  // Large radii already use the bounded native fallback; do not claim
  // an unsupported convex paint shape on this path.
  let large = render_html_to_display_list("<div></div>", [css + "div{border-radius:1000000px}"], 180, 150)
  assert_true(large.cmds.length() < 100)
}

///|
test "large convex contour fallback uses the actual circular fill for click and wheel" {
  let page = LiveDomLayout::new(360, 350)
  let html =
    #|<div id="rear" data-crater-domid="11"></div><div id="tile" data-crater-domid="12"></div>
  let css =
    #|body{margin:0}div{position:absolute;left:20px;top:20px;width:300px;height:300px}
    #|#rear{background:blue}#tile{background:red;border-radius:128px;corner-shape:bevel}
  page.set_document(html, css=[css])
  let dl = page.ensure_layout()
  // d=45 is inside circular radius128, but outside a bevel of radius128.
  assert_true(dl.cmds.any(c => c.op == 1 && c.rgba == 0xff0000ffU && c.radius == 128.0))
  assert_eq(dl.hit_test_id(65, 65), Some("tile"))
  assert_eq(page.wheel_target(65, 65), 12)
  assert_eq(dl.hit_test_id(24, 24), Some("rear"))
  assert_eq(page.wheel_target(24, 24), 11)
  page.set_document(html, css=[css + "#tile{corner-shape:square}"])
  let square = page.ensure_layout()
  assert_true(square.cmds.any(c => c.op == 1 && c.rgba == 0xff0000ffU && c.radius == 0.0))
  assert_eq(square.hit_test_id(24, 24), Some("tile"))
  assert_eq(page.wheel_target(24, 24), 12)
}

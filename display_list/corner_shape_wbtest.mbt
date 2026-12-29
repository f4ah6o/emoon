///|
test "convex corner-shape chooses the same target for wheel and click" {
  let page = LiveDomLayout::new(180, 150)
  let html =
    #|<div id="base" data-crater-domid="11"></div><div id="tile" data-crater-domid="12"></div>
  let css =
    #|body{margin:0}div{position:absolute;left:10px;top:10px;width:120px;height:100px}
    #|#tile{background:red;border-radius:40px 0 40px 0;corner-shape:var(--curve)}
  for
    (value, d, hit) in [
      ("superellipse(1.5)", 10.0, true),
      ("round", 10.0, false),
      ("superellipse(1)", 10.0, false),
      ("squircle", 8.0, true),
      ("bevel", 15.0, false),
      ("superellipse(0)", 15.0, false),
      ("bevel", 23.0, true),
      ("square", 1.0, true),
      ("unknown", 10.0, false),
    ] {
    page.set_document(html, css=[css + "body{--curve:" + value + "}"])
    let dl = page.ensure_layout()
    for (x, y) in [(10.0 + d, 10.0 + d), (130.0 - d, 110.0 - d)] {
      assert_eq(dl.hit_test_id(x, y), Some(if hit { "tile" } else { "base" }))
      assert_eq(page.wheel_target(x, y), if hit { 12 } else { 11 })
    }
    assert_eq(dl.hit_test_id(11, 109), Some("tile"))
  }
}

///|
test "a bevel clips transparent descendants and scrolls the exposed layer" {
  let page = LiveDomLayout::new(220, 160)
  let html =
    #|<main id="rear" data-crater-domid="10"><div id="a" data-crater-domid="11"></div></main>
    #|<main id="front" data-crater-domid="20" style="corner-shape:bevel"><div id="b" data-crater-domid="21"></div></main>
  page.set_document(html, css=[
    "body{margin:0}main{position:absolute;left:0;top:0;width:180px;height:120px;overflow:auto;scrollbar-width:none}div{height:210px}",
    "#front{border-radius:50px;corner-shape:squircle}",
  ])
  assert_eq(page.ensure_layout().hit_test_id(20, 21), Some("a"))
  assert_eq(page.wheel(20, 21, 0, 120), Some(10))
  assert_eq(page.wheel(27, 28, 0, 120), Some(20))
  assert_eq(page.ensure_layout().hit_test_id(20, 21), Some("a"))
  assert_eq(page.wheel_target(27, 28), 21)
  assert_eq(page.reflow_count(), 1)
}

///|
test "bevel spans paint each translucent pixel once and preserve anonymous siblings" {
  let html =
    #|<section><div></div></section><section><div style="corner-shape:square"></div></section>
  let css =
    #|body{margin:0}div{width:101px;height:61px;border-radius:24px 0 24px 0;
    #|background:rgba(17,34,51,.5);corner-shape:bevel}
  let dl = render_html_to_display_list(html, [css], 150, 150)
  assert_eq(border_pixels_at(dl.cmds, 10.5, 10.5), [])
  assert_eq(border_pixels_at(dl.cmds, 11.5, 12.5), [0x11223340U])
  assert_eq(border_pixels_at(dl.cmds, 10.5, 71.5), [0x11223380U])
  for
    (x, y) in [
      (13.5, 13.5),
      (0.5, 60.5),
      (100.5, 0.5),
      (50.5, 30.5),
      (74.5, 58.5),
    ] {
    assert_eq(border_pixels_at(dl.cmds, x, y), [0x11223380U])
  }
  assert_eq(border_pixels_at(dl.cmds, 95.5, 55.5), [])
}

///|
test "superellipse strokes keep a hollow centre and respect custom properties" {
  let html =
    #|<main><div></div></main>
  let css =
    #|body{margin:0}main{--shape:var(--smooth)}
    #|@supports (corner-shape: superellipse(1.5)) { :root { --smooth:superellipse(1.5) } }
    #|div{box-sizing:border-box;width:140px;height:90px;border:6px solid #643f88;
    #|border-radius:40px;corner-shape:var(--shape)}
  let dl = render_html_to_display_list(html, [css], 180, 110)
  for (x, y) in [(70.5, 1.5), (10.5, 10.5), (1.5, 45.5), (129.5, 79.5)] {
    assert_eq(border_pixels_at(dl.cmds, x, y), [0x643f88ffU])
  }
  for (x, y) in [(70.5, 6.5), (70.5, 45.5), (0.5, 0.5), (20.5, 20.5)] {
    assert_eq(border_pixels_at(dl.cmds, x, y), [])
  }
}

///|
// Electron clips a normal flow child to the parent's superellipse. A
// separately painted child keeps the rectangular padding clip instead.
// The parent itself, and circular ancestor clips, are unaffected.
test "noncircular overflow clips distinguish normal flow and positioned content" {
  let page = LiveDomLayout::new(260, 230)
  let html =
    #|<main id="rear" data-crater-domid="11"></main><main id="front" data-crater-domid="12"><div id="page" data-crater-domid="13"></div></main>
  let css =
    #|body{margin:0}main{position:absolute;left:20px;top:20px;box-sizing:border-box;
    #|width:220px;height:150px;overflow:auto;scrollbar-width:none}
    #|#front{border-radius:64px 0 64px 0;border:5px solid transparent}
    #|div{height:238px}
  for
    (shape, child, hit) in [
      ("bevel", "position:static", false),
      ("bevel", "position:relative", true),
      ("bevel", "position:absolute;width:210px", true),
      ("bevel", "opacity:.75", true),
      ("bevel", "position:relative;pointer-events:none", false),
      ("round", "position:relative", false),
      ("superellipse(1.5)", "position:static", false),
      ("superellipse(1.5)", "position:relative", true),
    ] {
    page.set_document(html, css=[
      css + "#front{corner-shape:" + shape + "}div{" + child + "}",
    ])
    let dl = page.ensure_layout()
    assert_eq(dl.hit_test_id(21, 21), Some("rear"))
    assert_eq(dl.hit_test_id(28, 28), Some(if hit { "page" } else { "rear" }))
    assert_eq(page.wheel_target(28, 28), if hit { 13 } else { 11 })
  }
}

///|
test "equal superellipse fill spans share a quad across the centre and rows" {
  let html = "<main></main>"
  let css =
    #|body{margin:0}main{width:257px;height:49px;border-radius:12px;
    #|background:rgba(30,90,180,.5);corner-shape:superellipse(1.5)}
  let dl = render_html_to_display_list(html, [css], 300, 100)
  let panels = dl.cmds.filter(c => c.op == 1 && c.rgba == 0x1e5ab480U)
  assert_true(panels.any(c => c.y == 0 && c.x < 12 && c.x + c.w > 245))
  assert_true(panels.any(c => c.x == 0 && c.w == 257 && c.h > 25))
  // The fully covered centre never receives alpha twice.
  for y in 0..<49 {
    for x in [127.5, 128.5, 129.5] {
      assert_eq(border_pixels_at(dl.cmds, x, y.to_double() + 0.5), [0x1e5ab480U])
    }
  }
}

///|
test "coalescing preserves stroke gaps and independent asymmetric corners" {
  let html = "<main></main>"
  let css =
    #|body{margin:0}main{box-sizing:border-box;width:113px;height:55px;
    #|border-radius:0 15px 26px 0;corner-shape:bevel;border:4px solid #103050}
  let dl = render_html_to_display_list(html, [css], 160, 120)
  let panels = dl.cmds.filter(c => c.op == 1 && c.rgba == 0x103050ffU)
  assert_true(panels.any(c => c.x == 0 && c.w == 4 && c.h >= 47))
  for y in 0..<55 {
    let cy = y.to_double() + 0.5
    assert_eq(border_pixels_at(dl.cmds, 0.5, cy), [0x103050ffU])
    let center = border_pixels_at(dl.cmds, 56.5, cy)
    assert_eq(center, if y < 4 || y >= 51 { [0x103050ffU] } else { [] })
  }
  assert_eq(border_pixels_at(dl.cmds, 112.5, 0.5), [])
  assert_eq(border_pixels_at(dl.cmds, 112.5, 54.5), [])
}

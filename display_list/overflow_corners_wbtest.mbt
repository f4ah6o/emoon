///|
test "solid rows in a rounded scrollport use the stationary padding arc" {
  let page = LiveDomLayout::new(220, 170)
  let html =
    #|<main id="pane" data-crater-domid="10"><div id="row" data-crater-domid="11"></div></main>
  page.set_document(html, css=[
    "body{margin:0}main{position:absolute;left:10px;top:8px;width:130px;height:84px;overflow:auto;scrollbar-width:none;border:4px solid #17364d;border-radius:29px}",
    "div{height:184px;background:#10637b}",
  ])
  fn check(dl : DisplayList) -> Unit raise {
    guard dl.cmds.filter(c => c.op == 1 && c.rgba == 0x10637bffU) is [fill] else {
      fail("expected a single native rounded quad")
    }
    assert_eq(
      (fill.x, fill.y, fill.w, fill.h, fill.radius),
      (14.0, 12.0, 130.0, 84.0, 25.0),
    )
    assert_eq(dl.hit_test_id(16, 14), None)
    assert_eq(dl.hit_test_id(32, 28), Some("row"))
  }
  check(page.ensure_layout())
  assert_eq(page.wheel(52, 32, 0, 120), Some(10))
  check(page.ensure_layout())
  assert_eq(page.reflow_count(), 1)
}

///|
test "rows use separate scissor rectangles for a shared rounded pane" {
  let html =
    #|<section><div id="first"></div><div id="second"></div></section>
  let css =
    #|body{margin:0}section{width:120px;height:80px;overflow:hidden;border-radius:30px}
    #|#first{height:16px;background:#143258}#second{height:100px;background:#f9cb73}
  let dl = render_html_to_display_list(html, [css], 160, 130)
  let clips : Array[DrawCmd] = []
  let mut rows = 0
  for c in dl.cmds {
    if c.op == 3 {
      clips.push(c)
    }
    if c.op == 4 {
      ignore(clips.pop())
    }
    if c.op == 1 && c.rgba is (0x143258ffU | 0xf9cb73ffU) {
      assert_eq((c.x, c.y, c.w, c.h, c.radius), (0.0, 0.0, 120.0, 80.0, 30.0))
      let band = clips[clips.length() - 1]
      let top = if rows == 0 { 0.0 } else { 16.0 }
      assert_eq(band.y, top)
      assert_eq(band.h, if rows == 0 { 16.0 } else { 64.0 })
      rows += 1
    }
  }
  assert_eq(rows, 2)
  assert_true(clips.is_empty())
}

///|
test "a positioned child keeps the visual bevel even with a rectangular input clip" {
  let html =
    #|<section id="front"><div id="page"><main id="inner"></main></div></section>
  let css =
    #|body{margin:0}section{width:120px;height:80px;border-radius:32px;corner-shape:bevel;overflow:hidden}
    #|div{position:relative}main{height:100px;background:#163259}
  let dl = render_html_to_display_list(html, [css], 160, 140)
  assert_eq(dl.hit_test_id(6, 6), Some("inner"))
  assert_eq(border_pixels_at(dl.cmds, 6.5, 6.5), [])
  assert_eq(border_pixels_at(dl.cmds, 20.5, 20.5), [0x163259ffU])
  assert_eq(border_pixels_at(dl.cmds, 112.5, 76.5), [])
}

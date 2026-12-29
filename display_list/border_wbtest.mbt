///|
test "hairline borders take a device pixel in content-box layout" {
  let layout = LiveDomLayout::new(200, 200)
  let html =
    #|<div id="box"></div>
  layout.set_document(
    html,
    css=["div{width:48px;height:48px;border:.5px solid red;border-top-width:0;border-bottom-width:2.6px}"],
  )
  guard layout.ensure_layout().bounding_rect_by_id("box") is Some(box) else { fail("box") }
  assert_eq(box.width, 50.0)
  assert_eq(box.height, 50.0)
}

///|
test "thin borders resolve scoped sRGB mixes without losing width" {
  let sheet =
    #|:root{--light:rgb(255 255 255);--ink:var(--light)}
    #|body{margin:0}
    #|div{box-sizing:border-box;width:42px;height:24px;background:#102030;
    #|    border-left:.5px solid color-mix(in srgb, var(--ink) 30%, transparent)}
    #|.alternate{--ink:#ec8926}
  let html =
    #|<div id="a"></div><div class="alternate"></div><div style="border-left-color:#449977"></div>
  let dl = render_html_to_display_list(html, [sheet], 220, 140)
  let columns = dl.cmds.filter(c => c.op == 1 && c.w == 1 && c.h == 24)
  assert_eq(columns.map(c => c.rgba), [0xffffff4dU, 0xec89264dU, 0x449977ffU])
  guard dl.bounding_rect_by_id("a") is Some(box) else { fail("missing a") }
  assert_eq(box.width, 42.0)
}

///|
test "border shorthands preserve spaces in color functions and per-side overrides" {
  let css =
    #|body{margin:0}
    #|div{box-sizing:border-box;width:96px;height:46px}
    #|#a{border:4px solid rgba(83, 149, 17, .5)}
    #|#b{border:3px solid color-mix(in srgb, #246a97 80%, transparent)}
    #|#c{border:3px solid color-mix(in srgb, var(--accent) 40%, transparent);border-bottom-color:#bce012}
    #|:root{--accent:#1576d8}
  let html =
    #|<div id="a"></div><div id="b"></div><div id="c"></div>
  let dl = render_html_to_display_list(html, [css], 200, 200)
  assert_eq(dl.cmds.filter(c => c.op == 2).map(c => c.rgba), [
    0x53951180U, 0x246a97ccU,
  ])
  assert_eq(border_pixels_at(dl.cmds, 48, 93), [0x1576d866U])
  assert_eq(border_pixels_at(dl.cmds, 1, 115), [0x1576d866U])
  assert_eq(border_pixels_at(dl.cmds, 94, 115), [0x1576d866U])
  assert_eq(border_pixels_at(dl.cmds, 48, 136), [0xbce012ffU])
}

///|
test "live border-color changes resolve inherited values, longhands and inline declarations" {
  let css =
    #|body{margin:0;--accent:rgb(221,40,60)}
    #|.next{--accent:#2290c0}
    #|div{box-sizing:border-box;width:65px;height:42px;border:4px solid transparent;
    #|  border-top-color:color-mix(in srgb, var(--accent) 75%, transparent)}
  let page = LiveDomLayout::new(210, 155)
  for
    (context, color) in [
      ("", 0xdd283cbfU),
      ("next", 0x2290c0bfU),
      ("", 0xdd283cbfU),
    ] {
    let html = "<section class='" +
      context +
      "'><div style='border-bottom: 4px solid color-mix(in srgb, transparent, var(--accent) 75%)'></div></section>"
    page.set_document(html, css=[css])
    let dl = page.ensure_layout()
    for y in [0.5, 3.5, 38.5, 41.5] {
      assert_eq(border_pixels_at(dl.cmds, 32.5, y), [color])
    }
    for y in [4.5, 37.5] {
      assert_eq(border_pixels_at(dl.cmds, 32.5, y), [])
    }
  }
}

///|
// A point on a translucent seam must be drawn at most once.
fn border_pixels_at(
  cmds : Array[DrawCmd],
  x : Double,
  y : Double,
) -> Array[UInt32] {
  cmds
  .filter(c => {
    c.op == 1 && c.x <= x && x < c.x + c.w && c.y <= y && y < c.y + c.h
  })
  .map(c => c.rgba)
}

///|
test "colored edges taper against transparent neighbors at all four corners" {
  let dl = render_html_to_display_list(
    "<div></div>",
    [
      "body{margin:0}div{box-sizing:border-box;width:40px;height:24px;border:4px solid transparent;border-top-color:#de2040;border-bottom-color:#309590}",
    ],
    100,
    100,
  )
  for x in [0.5, 39.5] {
    assert_eq(border_pixels_at(dl.cmds, x, 0.5), [0xde204080U])
    assert_eq(border_pixels_at(dl.cmds, x, 23.5), [0x30959080U])
    assert_eq(border_pixels_at(dl.cmds, x, 1.5), [])
    assert_eq(border_pixels_at(dl.cmds, x, 22.5), [])
  }
  assert_eq(border_pixels_at(dl.cmds, 1.5, 0.5), [0xde2040ffU])
  assert_eq(border_pixels_at(dl.cmds, 38.5, 23.5), [0x309590ffU])
  assert_eq(border_pixels_at(dl.cmds, 4.5, 4.5), [])
}

///|
test "unequal widths and translucent sides partition each corner once" {
  let dl = render_html_to_display_list(
    "<div></div>",
    [
      "body{margin:0}div{box-sizing:border-box;width:40px;height:24px;border:2px solid #ff000080;border-left:4px solid #0000ff80;border-right:4px solid #ff000080}",
    ],
    100,
    100,
  )
  for y in [0.5, 23.5] {
    assert_eq(border_pixels_at(dl.cmds, 0.5, y), [0x4000bf80U])
    assert_eq(border_pixels_at(dl.cmds, 1.5, y), [0xbf004080U])
    assert_eq(border_pixels_at(dl.cmds, 2.5, y), [0xff000080U])
    assert_eq(border_pixels_at(dl.cmds, 39.5, y), [0xff000080U])
  }
  assert_eq(border_pixels_at(dl.cmds, 0.5, 1.5), [0x0000ff80U])
  assert_eq(border_pixels_at(dl.cmds, 0.5, 3.5), [0x0000ff80U])
  assert_eq(border_pixels_at(dl.cmds, 19.5, 1.5), [0xff000080U])
  assert_eq(border_pixels_at(dl.cmds, 19.5, 2.5), [])
}

///|
test "fully transparent borders add no paint or image data" {
  let dl = render_html_to_display_list(
    "<div></div>",
    ["body{margin:0}div{width:80px;height:50px;border:5px solid transparent}"],
    120,
    80,
  )
  assert_false(dl.cmds.any(c => c.op == 1 || c.op == 2 || c.op == 6))
}

///|
test "a later higher-specificity color can replace or clear a side shorthand" {
  let css =
    #|body{margin:0}
    #|main.selected #chip{border-left-color:#18c2f9;border-top-color:transparent}
    #|#chip{box-sizing:border-box;width:80px;height:50px;
    #|  border-top:4px solid #d83230;border-left:4px solid #705ab1}
  let page = LiveDomLayout::new(180, 100)
  for selected in [false, true, false] {
    let state = if selected { "selected" } else { "" }
    page.set_document(
      "<main class='" + state + "'><div id='chip'></div></main>",
      css=[css],
    )
    let dl = page.ensure_layout()
    assert_eq(
      border_pixels_at(dl.cmds, 0.5, 15.5),
      if selected {
        [0x18c2f9ffU]
      } else {
        [0x705ab1ffU]
      },
    )
    assert_eq(
      border_pixels_at(dl.cmds, 40.5, 0.5),
      if selected {
        []
      } else {
        [0xd83230ffU]
      },
    )
  }
}

///|
test "inline side colors win only when their shorthand has lower priority" {
  let css =
    #|body{margin:0}
    #|div{box-sizing:border-box;width:80px;height:50px;border:5px solid #556677}
    #|#other{border:5px solid #d83230!important}
  let dl = render_html_to_display_list(
    "<div style='border-left-color:#18c2f9'></div><div id='other' style='border-left-color:#18c2f9'></div>",
    [css],
    160,
    160,
  )
  assert_eq(border_pixels_at(dl.cmds, 1.5, 16.5), [0x18c2f9ffU])
  assert_true(dl.cmds.any(c => c.op == 2 && c.y == 50 && c.rgba == 0xd83230ffU))
}

///|
test "an unresolved or compound color is not a transparent override" {
  for
    value in [
      "", "currentColor", "inherit", "var(--missing)", "#badbad red", "#xyz", "#abc #def",
      "not-a-color", "hsl(20 60% 70%)",
    ] {
    assert_true(border_value_color(value, Map([]), true) is None)
  }
  for value in ["transparent", "#abc0", "#f7f6f500"] {
    guard border_value_color(value, Map([]), true) is Some(color) else {
      fail(value)
    }
    assert_true(color.is_transparent())
  }
}

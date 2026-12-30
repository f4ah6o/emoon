///|
test "a native button reserves two border pixels and paints a single outline" {
  let page = LiveDomLayout::new(320, 200)
  let css =
    #|body{margin:0;color:#123456}
    #|button{position:absolute;left:12px;top:10px;width:120px;height:42px}
  for hovered in [false, true] {
    let state = if hovered { " data-emoon-hover" } else { "" }
    let html = "<button id=\"b\" data-crater-domid=\"1\"\{state}>Ready</button>"
    page.set_document(html, css=[css])
    let dl = page.ensure_layout()
    guard page.committed_geometry(1) is Some(g) else { fail("missing button") }
    assert_eq((g.client_width, g.client_height), (116.0, 38.0))
    assert_eq((g.content_width, g.content_height), (104.0, 36.0))
    let face = if hovered { 0xe5e5e5ffU } else { 0xefefefffU }
    let edge = if hovered { 0x4f4f4fffU } else { 0x767676ffU }
    assert_true(dl.cmds.any(c => c.op == 1 && c.rgba == face && c.radius == 2))
    assert_true(dl.cmds.any(c => c.op == 2 && c.rgba == edge && c.border_width == 1))
    assert_true(dl.cmds.any(c => c.op == 5 && c.rgba == 0x000000ffU))
    assert_eq(dl.hit_test_id(72, 31), Some("b"))
    assert_eq(page.wheel_target(72, 31), 1)
  }
}

///|
test "CSS button faces retain outset edges until the author resets them" {
  let html =
    #|<button id="b" data-crater-domid="1" data-emoon-hover>Ready</button>
  let css =
    #|body{margin:0}button{position:absolute;left:12px;top:10px;width:120px;height:42px}
  let page = LiveDomLayout::new(330, 190)
  for style in ["background:transparent", "border-radius:0", "appearance:none"] {
    page.set_document(html, css=[css + "button{\{style}}"])
    let dl = page.ensure_layout()
    assert_true(dl.cmds.any(c => c.op == 1 && c.rgba == 0xa8a8a8ffU && c.h == 2))
    assert_true(dl.cmds.any(c => c.op == 1 && c.rgba == 0x545454ffU && c.w == 2))
    assert_false(dl.cmds.any(c => c.op == 2 && c.border_width == 1))
    assert_eq(
      dl.cmds.any(c => c.op == 1 && c.rgba == 0xefefefffU),
      style != "background:transparent",
    )
  }
  page.set_document(html, css=[
    css + "#b{color:#123456;padding:0;border:0;background:none;font-size:16px}",
  ])
  let dl = page.ensure_layout()
  guard page.committed_geometry(1) is Some(g) else { fail("missing reset button") }
  assert_eq((g.content_width, g.content_height), (120.0, 42.0))
  assert_false(dl.cmds.any(c => c.op == 2 || (c.op == 1 && c.w == 120)))
  assert_true(dl.cmds.any(c => c.op == 5 && c.rgba == 0x123456ffU && c.font_size == 16))
}

///|
test "an inline button reset preserves subsequent sizes and padding overrides" {
  let page = LiveDomLayout::new(320, 200)
  let html =
    #|<button data-crater-domid="1" style="all:unset;width:86px;height:24px;padding:0;background:#103355">Ready</button>
  let css =
    #|body{margin:0}button{position:absolute;left:10px;width:120px;height:42px}
  page.set_document(html, css=[css])
  let dl = page.ensure_layout()
  guard page.committed_geometry(1) is Some(g) else { fail("missing button") }
  assert_eq((g.content_width, g.content_height), (86.0, 24.0))
  assert_true(dl.cmds.any(c => c.op == 1 && c.rgba == 0x103355ffU))
  assert_false(dl.cmds.any(c => c.op == 2))
}

///|
test "fieldset disabledness exempts the first legend and preserves author colors" {
  let page = LiveDomLayout::new(500, 230)
  let css =
    #|body{margin:0}button{position:absolute;top:20px;width:90px;height:36px}
    #|#a{left:15px}#b{left:120px}#c{left:240px}#d{left:350px;background:#563212;color:white;border:0}
  let html =
    #|<fieldset disabled><legend><button id="a">A</button></legend><button id="b" data-emoon-hover>B</button><legend><button id="c">C</button></legend><button id="d">D</button></fieldset>
  page.set_document(html, css=[css])
  let dl = page.ensure_layout()
  assert_true(dl.cmds.any(c => c.op == 1 && c.x == 15 && c.rgba == 0xefefefffU))
  for x in [120.0, 240.0] {
    assert_true(dl.cmds.any(c => c.op == 1 && c.x == x && (c.rgba & 255U) < 255U))
  }
  assert_true(dl.cmds.any(c => c.op == 1 && c.x == 350 && c.rgba == 0x563212ffU))
}

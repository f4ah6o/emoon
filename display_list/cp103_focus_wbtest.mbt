///|
test "focus outlines obey inherited visibility and effective opacity without blocking visible descendants" {
  let page = LiveDomLayout::new(260, 180)
  let html =
    #|<main><input id="field" data-crater-domid="2" data-emoon-focus value="sample"></main>
  let css =
    #|body{margin:0}main{width:200px;height:100px}input{width:120px;height:30px;font:14px/18px Arial}
  for (parent, child, visible) in [
    ("visibility:hidden", "visibility:inherit", false),
    ("visibility:hidden", "visibility:visible", true),
    ("opacity:0", "visibility:visible", false),
    ("opacity:1", "opacity:0.0001", false),
    ("visibility:visible", "visibility:visible", true),
  ] {
    page.set_document(html, css=[css + "main{\{parent}}input{\{child}}"])
    let dl = page.ensure_layout()
    assert_eq(dl.cmds.any(c => c.op == 2 && c.rgba == 0xe59700ffU), visible)
  }
}

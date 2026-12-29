///|
test "clicks and pointer targets see the same curved edge as a solid box" {
  let page = LiveDomLayout::new(320, 210)
  let html =
    #|<div id="behind" data-crater-domid="1"></div><div id="card" data-crater-domid="2"></div>
  page.set_document(html, css=[
    "body{margin:0}div{position:absolute;left:20px;top:20px;width:160px;height:120px;background:blue}",
    "#card{background:red;border-radius:48px 0 48px 0}",
  ])
  let list = page.ensure_layout()
  for (x, y, id, uid) in [
    (23.0, 23.0, "behind", 1),
    (175.0, 135.0, "behind", 1),
    (23.0, 135.0, "card", 2),
    (175.0, 23.0, "card", 2),
    (44.0, 44.0, "card", 2),
    (31.0, 31.0, "behind", 1),
  ] {
    assert_eq(list.hit_test_id(x, y), Some(id))
    assert_eq(page.wheel_target(x, y), uid)
  }
  let box = scrolled_box(page, "card")
  assert_eq((box.x, box.y, box.width, box.height), (20.0, 20.0, 160.0, 120.0))
}

///|
test "a clipped child cannot take the wheel in the cutout of a rounded panel" {
  let view = LiveDomLayout::new(320, 230)
  let html =
    #|<main id="rear" data-crater-domid="10"><div id="a" data-crater-domid="11"></div></main>
    #|<main id="front" data-crater-domid="20"><div id="b" data-crater-domid="21"></div></main>
  view.set_document(html, css=[
    "body{margin:0}main{position:absolute;left:20px;top:20px;width:220px;height:150px;overflow:auto;scrollbar-width:none}div{height:238px}",
    "#front{border-radius:64px 0 64px 0}",
  ])
  assert_eq(view.ensure_layout().hit_test_id(24, 24), Some("a"))
  let count = view.reflow_count()
  assert_eq(view.wheel(24, 24, 0, 120), Some(10))
  assert_eq(view.wheel(118, 80, 0, 120), Some(20))
  assert_eq(view.ensure_layout().hit_test_id(235, 165), Some("a"))
  assert_eq(view.wheel_target(235, 165), 11)
  assert_eq(view.wheel_target(232, 24), 21)
  assert_eq(view.committed_scroll(10), Some((220.0, 238.0, 0.0, 88.0)))
  assert_eq(view.committed_scroll(20), Some((220.0, 238.0, 0.0, 88.0)))
  assert_eq(view.reflow_count(), count)
}

///|
test "visible overflow may receive hits outside a rounded parent" {
  let page = LiveDomLayout::new(220, 140)
  let html =
    #|<section id="base" data-crater-domid="11"></section><section id="disc" data-crater-domid="12"><div id="tab" data-crater-domid="13"></div></section>
  let css = "body{margin:0}section{position:absolute;left:10px;top:10px;width:100px;height:100px}#disc{border-radius:50%}#tab{width:110px;height:20px}"
  page.set_document(html, css=[css])
  assert_eq(page.ensure_layout().hit_test_id(13, 13), Some("tab"))
  assert_eq(page.wheel_target(13, 13), 13)
  page.set_document(html, css=[css + "#disc{overflow:hidden}"])
  assert_eq(page.ensure_layout().hit_test_id(13, 13), Some("base"))
  assert_eq(page.wheel_target(13, 13), 11)
  assert_eq(page.ensure_layout().hit_test_id(60, 13), Some("tab"))
  assert_eq(page.wheel_target(60, 13), 13)
}

///|
test "rectangular clipping never changes the origin of a rounded edge" {
  let page = LiveDomLayout::new(180, 180)
  let html =
    #|<div id="tray" data-crater-domid="22"><main id="ball" data-crater-domid="23"></main></div>
  page.set_document(html, css=[
    "body{margin:0}#tray{width:130px;height:65px;overflow:hidden}#ball{width:120px;height:120px;border-radius:60px}",
  ])
  assert_eq(page.ensure_layout().hit_test_id(4, 2), Some("tray"))
  page.request_scroll(22, 0, 55)
  let scrolled = page.ensure_layout()
  assert_eq(scrolled.hit_test_id(4, 2), Some("ball"))
  assert_eq(page.wheel_target(4, 2), 23)
  assert_eq(scrolled.hit_test_id(4, 61), Some("tray"))
  assert_eq(page.wheel_target(4, 61), 22)
}

///|
fn scrolled_box(layout : LiveDomLayout, id : String) -> LayoutBox raise {
  guard layout.get_bounding_client_rect(id) is Some(box) else {
    fail("missing " + id)
  }
  box
}

///|
test "committed bounds follow scroll without clipping or forcing layout" {
  let page = LiveDomLayout::new(320, 200)
  let html =
    #|<main data-crater-domid="40"><div data-crater-domid="41"></div><div data-crater-domid="42"></div><div data-crater-domid="43"></div></main>
  page.set_document(html, css=[
    "body{margin:0}main{overflow-y:auto;width:120px;height:100px}div{height:80px}div:first-child{pointer-events:none}",
  ])
  assert_true(page.committed_bounds(41) is None)
  ignore(page.ensure_layout())
  guard page.committed_bounds(43) is Some(last) else { fail("last") }
  assert_eq(last.y, 160.0)
  assert_eq(page.wheel(60, 60, 0, 120), Some(40))
  assert_eq(page.committed_bounds(43).map(b => b.y), Some(160.0))
  ignore(page.ensure_layout())
  let count = page.layout_pass_count()
  guard page.committed_bounds(41) is Some(first) else { fail("first") }
  guard page.committed_bounds(42) is Some(second) else { fail("second") }
  assert_eq(first.y, -120.0)
  assert_eq(second.y, -40.0)
  assert_eq(second.height, 80.0)
  assert_eq(page.layout_pass_count(), count)
  page.set_document("<div></div>")
  ignore(page.ensure_layout())
  assert_true(page.committed_bounds(41) is None)
}

///|
test "hidden and transparent elements retain layout before first paint" {
  let page = LiveDomLayout::new(320, 200)
  let html =
    #|<div id="tip" data-crater-domid="61"></div><div id="veil" data-crater-domid="62"></div>
  page.set_document(html, css=[
    "body{margin:0}div{width:90px;height:32px}#tip{visibility:hidden}#veil{opacity:0}",
  ])
  let painted = page.ensure_layout()
  guard page.committed_bounds(61) is Some(tip) else { fail("hidden") }
  guard page.committed_bounds(62) is Some(veil) else { fail("transparent") }
  assert_eq((tip.width, tip.height), (90.0, 32.0))
  assert_eq(veil.y, 32.0)
  assert_true(painted.hit_test_id(32, 16) != Some("tip"))
}

///|
test "wheel changes one clipped pane and hit testing follows content" {
  let page = LiveDomLayout::new(360, 240)
  let html =
    #|<header id="head"></header><div id="list" data-crater-domid="51"><div id="one"></div><div id="two"></div><div id="three"></div></div>
  page.set_document(html, css=[
    "body{margin:0}header{height:40px}#list{overflow-y:auto;width:160px;height:100px;border:2px solid}#list div{height:80px}",
  ])
  let dl = page.ensure_layout()
  assert_eq(dl.hit_test_id(80, 60), Some("one"))
  assert_eq(scrolled_box(page, "one").width, 145.0)
  assert_eq(page.wheel(200, 60, 0, 120), None)
  assert_eq(page.wheel(80, 60, 0, 120), Some(51))
  assert_eq(page.scroll_y, 0.0)
  assert_eq(scrolled_box(page, "two").y, 2.0)
  assert_eq(scrolled_box(page, "head").y, 0.0)
  assert_eq(scrolled_box(page, "list").y, 40.0)
  assert_eq(page.ensure_layout().hit_test_id(80, 60), Some("two"))
  assert_eq(page.ensure_layout().hit_test_id(80, 12), Some("head"))
  assert_eq(page.wheel(80, 60, 0, 120), Some(51))
  assert_eq(scrolled_box(page, "three").y, 62.0)
  assert_eq(page.wheel(80, 60, 0, 120), None)
  assert_eq(page.wheel(80, 60, 120, 0), None)
  assert_eq(page.wheel(80, 60, 0, -300), Some(51))
  assert_eq(scrolled_box(page, "one").y, 42.0)
  assert_eq(page.wheel(80, 60, 0, -120), None)
}

///|
test "nested scrollers chain only to ancestors on the next tick" {
  for stop in [false, true] {
    let page = LiveDomLayout::new(400, 300)
    let overscroll = if stop { "overscroll-behavior:contain" } else { "" }
    let html =
      #|<div data-crater-domid="11" id="outer"><div data-crater-domid="22" id="inner"><div id="item"></div></div><div id="tail"></div></div>
    page.set_document(html, css=[
      "body{margin:0}#outer{width:240px;height:150px;overflow:auto}#inner{height:84px;overflow-y:auto;" +
      overscroll +
      "}#item{height:100px}#tail{height:120px}",
    ])
    assert_eq(page.wheel(40, 40, 0, 120), Some(22))
    assert_eq(scrolled_box(page, "item").y, -16.0)
    assert_eq(scrolled_box(page, "tail").y, 84.0)
    assert_eq(page.wheel(40, 40, 0, 120), if stop { None } else { Some(11) })
    assert_eq(scrolled_box(page, "inner").y, if stop { 0.0 } else { -54.0 })
    assert_eq(page.scroll_y, 0.0)
  }
}

///|
test "viewport-height shell excludes clipped flex overflow from root bounds" {
  let page = LiveDomLayout::new(340, 200)
  let html =
    #|<main><div data-crater-domid="8" id="view"><header id="pin"></header><div id="row"></div></div></main>
  let css =
    #|body{margin:0;height:100%}main{display:flex;height:100%;overflow:hidden}#view{flex:1;overflow:hidden auto;box-sizing:border-box;padding-bottom:26px}#pin{position:sticky;top:0;height:32px}#row{height:200px}
  page.set_document(html, css=[css])
  assert_eq(page.wheel(20, 95, 0, 120), Some(8))
  assert_eq(scrolled_box(page, "pin").y, 0.0)
  assert_eq(scrolled_box(page, "row").y, -26.0)
  assert_eq(page.wheel(20, 95, 0, 120), None)
  assert_eq(page.scroll_y, 0.0)
  page.set_viewport(340, 300)
  assert_eq(scrolled_box(page, "row").y, 32.0)
  assert_eq(page.wheel(20, 95, 0, 120), None)
}

///|
test "horizontal container, JS offsets, hidden and stable DOM identity" {
  let page = LiveDomLayout::new(400, 200)
  let html =
    #|<aside data-crater-domid="83"><div id="wide"></div></aside>
  let css = [
    "body{margin:0}aside{width:100px;height:80px;overflow:auto hidden;scrollbar-width:none}#wide{width:280px;height:100px}",
  ]
  page.set_document(html, css~)
  assert_eq(page.wheel(40, 40, 120, 0), Some(83))
  assert_eq(scrolled_box(page, "wide").x, -120.0)
  assert_eq(page.wheel(40, 40, 0, 120), None)
  page.set_document("<header></header>" + html, css~)
  assert_eq(scrolled_box(page, "wide").x, -120.0)
  page.request_scroll(83, 280, 50)
  assert_eq(scrolled_box(page, "wide").x, -180.0)
  assert_eq(scrolled_box(page, "wide").y, -20.0)
  page.set_document(html.replace_all(old="83", new="84"), css~)
  assert_eq(scrolled_box(page, "wide").x, 0.0)
  page.reset_scroll()
  assert_eq(page.wheel(40, 40, -120, 0), None)
}

///|
test "root scrolling clamps at the document end and retains a fixed overlay" {
  let page = LiveDomLayout::new(280, 160)
  let html =
    #|<div id="flow"></div><div id="fixed"></div>
  page.set_document(html, css=[
    "body{margin:0}#flow{height:215px}#fixed{position:fixed;top:10px;left:5px;width:30px;height:20px}",
  ])
  assert_eq(page.wheel(60, 30, 0, 120), Some(-1))
  assert_eq(scrolled_box(page, "flow").y, -55.0)
  assert_eq(scrolled_box(page, "fixed").y, 10.0)
  assert_eq(page.wheel(60, 30, 0, 120), None)
  page.set_viewport(280, 300)
  assert_eq(scrolled_box(page, "flow").y, 0.0)
  assert_eq(page.scroll_y, 0.0)
}

///|
test "a horizontal bar can induce vertical overflow, with different custom sizes" {
  let page = LiveDomLayout::new(400, 240)
  let html =
    #|<div data-crater-domid="9" id="area"><div id="wide"></div></div>
  let css =
    #|body{margin:0}#area{box-sizing:border-box;width:200px;height:100px;overflow:auto}#wide{width:260px;height:96px}#area::-webkit-scrollbar{height:8px;width:12px}
  page.set_document(html, css=[css])
  ignore(page.ensure_layout())
  guard page.scroll.ports.get(9) is Some(p) else { fail("missing pane") }
  assert_eq(p.rect.width, 188.0)
  assert_eq(p.rect.height, 92.0)
  assert_eq(p.max_x, 72.0)
  assert_eq(p.max_y, 4.0)
  let count = page.reflow_count()
  assert_eq(page.wheel(60, 60, 120, 0), Some(9))
  assert_eq(scrolled_box(page, "wide").x, -72.0)
  assert_eq(page.wheel(60, 60, 0, 120), Some(9))
  assert_eq(scrolled_box(page, "wide").y, -4.0)
  assert_eq(page.reflow_count(), count)
  page.reset_scroll()
  assert_eq(scrolled_box(page, "wide").x, 0.0)
  assert_eq(scrolled_box(page, "wide").y, 0.0)
}

///|
test "clipped descendants and fixed layers do not create auto scrollbars" {
  let page = LiveDomLayout::new(400, 240)
  let html =
    #|<div id="area" data-crater-domid="4"><div id="clip"><div id="large"></div></div><div id="overlay"></div></div>
  let css =
    #|body{margin:0}#area{box-sizing:border-box;overflow:auto;width:180px;height:110px}#clip{overflow:hidden;height:60px}#large{width:500px;height:500px}#overlay{position:fixed;top:90px;left:90px;width:120px;height:140px}
  page.set_document(html, css=[css])
  ignore(page.ensure_layout())
  guard page.scroll.ports.get(4) is Some(p) else { fail("missing pane") }
  assert_eq(p.rect.width, 180.0)
  assert_eq(p.rect.height, 110.0)
  assert_eq(p.max_y, 0.0)
  assert_eq(p.max_x, 0.0)
}

///|
test "a full-bleed child reaches the trailing edge despite negative margins" {
  let page = LiveDomLayout::new(400, 240)
  let html =
    #|<div id="area" data-crater-domid="8"><div id="bar"></div><div id="flow"></div></div>
  let css =
    #|body{margin:0}#area{box-sizing:border-box;overflow:hidden auto;display:flex;flex-direction:column;padding:0 20px;width:200px;height:100px}#area::-webkit-scrollbar{width:5px}#bar{align-self:flex-start;flex:none;margin-inline:-20px;box-sizing:border-box;width:calc(100% + 45px);height:40px}#flow{height:100px;flex:none}
  page.set_document(html, css=[css])
  assert_eq(scrolled_box(page, "bar").width, 200.0)
  guard page.scroll.ports.get(8) is Some(p) else { fail("missing pane") }
  assert_eq(p.max_y, 40.0)
  assert_eq(p.max_x, 5.0)
}

///|
test "a sticky element with positive z index owns wheel hits over scrolled content" {
  let page = LiveDomLayout::new(300, 250)
  let html =
    #|<main id="area" data-crater-domid="1"><header id="pin" data-crater-domid="2"></header><div id="list" data-crater-domid="3"><div id="item"></div></div><footer></footer></main>
  let css =
    #|body{margin:0}main{overflow:hidden auto;width:240px;height:160px}header{height:44px;position:sticky;top:0;z-index:1}#list{height:120px;overflow-y:auto}#item{height:300px}footer{height:200px}
  page.set_document(html, css=[css])
  page.request_scroll(1, 60, 60)
  assert_eq(page.ensure_layout().hit_test_id(40, 20), Some("pin"))
  assert_eq(page.wheel_target(40, 20), 2)
  assert_eq(page.wheel(40, 20, 0, 120), Some(1))
  assert_eq(scrolled_box(page, "pin").y, 0.0)
  assert_eq(scrolled_box(page, "list").y, -136.0)
}

///|
test "content, client and border rectangles use the same clipped placement" {
  let page = LiveDomLayout::new(400, 240)
  let html =
    #|<main><div id="card" data-crater-domid="72"></div></main>
  page.set_document(html, css=[
    "body{margin:0}main{width:100px;height:40px;overflow:hidden}div{box-sizing:border-box;border:2px solid;padding:10px 14px;width:224px;height:88px;visibility:hidden}",
  ])
  ignore(page.ensure_layout())
  guard page.committed_geometry(72) is Some(m) else { fail("card") }
  assert_eq((m.border.width, m.border.height), (224.0, 88.0))
  assert_eq((m.client_width, m.client_height), (220.0, 84.0))
  assert_eq((m.content_x, m.content_y), (14.0, 10.0))
  assert_eq((m.content_width, m.content_height), (192.0, 64.0))
  assert_false(m.vertical)
  page.set_document(html, css=["#card{display:none}"])
  ignore(page.ensure_layout())
  if page.committed_geometry(72) is Some(hidden) {
    assert_eq((hidden.border.width, hidden.border.height), (0.0, 0.0))
  }
}

///|
test "observer content does not count a reserved gutter twice" {
  let page = LiveDomLayout::new(360, 240)
  let html =
    #|<div id="pane" data-crater-domid="73"><aside></aside></div>
  for (direction, both, available) in [
    ("ltr", "stable", 215.0),
    ("rtl", "stable", 215.0),
    ("ltr", "stable both-edges", 210.0),
  ] {
    let css =
      "body{margin:0}div{box-sizing:border-box;width:224px;height:88px;border:2px solid;padding:10px 14px;overflow:scroll;direction:" +
      direction + ";scrollbar-gutter:" + both +
      "}div::-webkit-scrollbar{width:5px;height:6px}aside{width:480px;height:320px}"
    page.set_document(html, css=[css])
    ignore(page.ensure_layout())
    guard page.committed_geometry(73) is Some(m) else { fail("pane") }
    let inset = if direction == "rtl" || available == 210.0 { 7.0 } else { 2.0 }
    assert_eq((m.client_left, m.client_top), (inset, 2.0))
    assert_eq((m.client_width, m.client_height), (available, 78.0))
    assert_eq((m.content_x, m.content_y), (14.0, 10.0))
    assert_eq((m.content_width, m.content_height), (available - 28, 58.0))
  }
}

///|
test "visible overflow contributes to metrics but never captures a wheel" {
  let page = LiveDomLayout::new(560, 320)
  let html =
    #|<main data-crater-domid="71"><div id="panel" data-crater-domid="72"><div id="badge" data-crater-domid="73"></div></div><footer></footer></main>
  let css = "body{margin:0}main{overflow:auto;width:410px;height:150px}#panel{position:relative;width:224px;height:80px;border:2px solid;overscroll-behavior:contain}#badge{position:absolute;left:224px;top:0;width:124px;height:90px}footer{height:270px}"
  page.set_document(html, css=[css])
  ignore(page.ensure_layout())
  guard page.scroll.ports.get(72) is Some(box) else { fail("no overflow metrics") }
  assert_eq((box.rect.width, box.rect.height), (224.0, 80.0))
  assert_eq((box.max_x, box.max_y), (124.0, 10.0))
  assert_false(box.wheel_x || box.wheel_y)
  assert_eq(page.wheel(50, 50, 0, 60), Some(71))
  page.request_scroll(72, 90, 10)
  ignore(page.ensure_layout())
  assert_eq(scrolled_box(page, "badge").x, 226.0)
  assert_eq(scrolled_box(page, "badge").y, -58.0)
  page.set_document(html, css=[css + "#badge{display:none}"])
  ignore(page.ensure_layout())
  assert_false(page.scroll.ports.contains(72))
}

///|
test "passive overflow stops at clips and excludes fixed descendants" {
  let page = LiveDomLayout::new(540, 300)
  let html =
    #|<main data-crater-domid="81"><div data-crater-domid="82"><section></section></div><aside></aside></main>
  let css = "body{margin:0}main{width:170px;height:150px}div{width:148px;height:130px}section{width:250px;height:240px}aside{position:fixed;width:450px;height:450px}"
  page.set_document(html, css=[css])
  ignore(page.ensure_layout())
  guard page.scroll.ports.get(81) is Some(p) else { fail("no ancestor metrics") }
  assert_eq((p.max_x, p.max_y), (80.0, 90.0))
  page.set_document(html, css=[css + "div{overflow:clip}"])
  ignore(page.ensure_layout())
  assert_false(page.scroll.ports.contains(81))
  guard page.scroll.ports.get(82) is Some(clip) else { fail("no clip metrics") }
  assert_eq((clip.max_x, clip.max_y), (102.0, 110.0))
  assert_eq(page.wheel(50, 50, 0, 120), None)
}

///|
test "navigation clears committed geometry before reusing a document UID" {
  let page = LiveDomLayout::new(320, 200)
  page.set_document("<div data-crater-domid='41' style='width:80px;height:32px'></div>")
  ignore(page.ensure_layout())
  assert_true(page.committed_geometry(41) is Some(_))
  page.reset_scroll()
  assert_true(page.committed_geometry(41) is None)
  page.set_document("<div data-crater-domid='41' style='width:20px;height:12px'></div>")
  assert_true(page.committed_geometry(41) is None)
  ignore(page.ensure_layout())
  assert_eq(page.committed_bounds(41).map(b => b.width), Some(20.0))
}

///|
test "wide sticky children stop at the scrollport for paint and hits" {
  let page = LiveDomLayout::new(420, 296)
  let html =
    #|<main id="pane" data-crater-domid="31"><header id="pin" data-crater-domid="32"></header><div id="wide"></div></main>
  let css =
    #|body{margin:0}main{box-sizing:border-box;margin:14px;width:392px;height:268px;border:2px solid;overflow:hidden auto}main::-webkit-scrollbar{width:24px}header{position:sticky;top:0;z-index:7;width:410px;height:96px;background:#204f70}#wide{width:390px;height:300px;background:#b2d9fc}
  page.set_document(html, css=[css])
  for y in [0.0, 120.0, 132.0] {
    page.request_scroll(31, 0, y)
    let list = page.ensure_layout()
    assert_eq(list.hit_test_id(379, 42), Some("pin"))
    assert_eq(page.wheel_target(379, 42), 32)
    assert_eq(page.wheel_target(380, 42), 31)
    assert_eq(list.hit_test_id(380, 42), Some("pane"))
    assert_eq(list.hit_test_id(390, 235), Some("pane"))
    assert_eq(scrolled_box(page, "pin").width, 410.0)
    assert_eq(scrolled_box(page, "pin").y, 16.0)
    assert_eq(scrolled_box(page, "wide").y, 112.0 - y)
    let mut depth = 0
    let mut seen = 0
    for cmd in list.cmds {
      if cmd.op == 3 {
        depth += 1
        if cmd.x == 16 && cmd.y == 16 && cmd.w == 364 && cmd.h == 264 {
          seen += 1
        }
      } else if cmd.op == 4 {
        depth -= 1
      }
      assert_true(depth >= 0)
    }
    assert_eq(depth, 0)
    assert_eq(seen, 1)
  }
}

///|
test "clip excludes left, right and bottom gutters without shrinking DOM boxes" {
  let page = LiveDomLayout::new(300, 180)
  let html =
    #|<div id="pane" data-crater-domid="85"><section id="wide" data-crater-domid="86"></section></div>
  for (direction, reserve, left, right) in [
    ("ltr", "stable", 2.0, 204.0),
    ("rtl", "stable", 18.0, 220.0),
    ("ltr", "stable both-edges", 18.0, 204.0),
  ] {
    let css = "body{margin:0}div{box-sizing:border-box;width:222px;height:112px;border:2px solid;overflow:scroll;direction:" +
      direction + ";scrollbar-gutter:" + reserve +
      "}div::-webkit-scrollbar{width:16px;height:12px}section{margin-left:-60px;margin-right:-60px;width:320px;height:200px}"
    page.set_document(html, css=[css])
    let list = page.ensure_layout()
    assert_eq(scrolled_box(page, "wide").width, 320.0)
    assert_eq(list.hit_test_id(left + 1, 97), Some("wide"))
    assert_eq(list.hit_test_id(right - 1, 97), Some("wide"))
    for (x, y) in [(left - 1, 34.0), (right, 34.0), (120.0, 98.0)] {
      assert_eq(page.wheel_target(x, y), 85)
      assert_eq(list.hit_test_id(x, y), Some("pane"))
    }
  }
}

///|
test "generated content after a combinator belongs only to matching children" {
  let page = LiveDomLayout::new(540, 290)
  let html =
    #|<main><p id="plain" data-crater-domid="61">One line</p><div class="group"><p id="match" data-crater-domid="63">Inside</p></div></main>
  let css =
    #|body{margin:0}p{margin:0;position:relative;font-size:14px;line-height:22px}.group>:before{position:absolute;content:"";top:22px;left:3px;width:10px;height:11px;background:#32587d}
  page.set_document(html, css=[css])
  let list = page.ensure_layout()
  assert_eq(scrolled_box(page, "plain").height, 22.0)
  assert_true(page.scroll.ports.get(61) is None)
  guard page.scroll.ports.get(63) is Some(box) else { fail("matching pseudo-element") }
  assert_eq((box.rect.height, box.max_y), (22.0, 11.0))
  assert_eq(list.cmds.filter(c => c.rgba == 0x32587dffU).length(), 1)
}

///|
test "an unrelated generated box cannot lengthen the active scroll range" {
  let page = LiveDomLayout::new(320, 180)
  let html =
    #|<main data-crater-domid="60"><p id="row" data-crater-domid="61">One line</p></main>
  let css =
    #|body{margin:0}main{height:22px;width:220px;overflow:auto}p{margin:0;line-height:22px;position:relative}.step > ::after{position:absolute;content:"";left:0;top:22px;height:11px;width:2px;opacity:0}
  page.set_document(html, css=[css])
  ignore(page.ensure_layout())
  guard page.scroll.ports.get(60) is Some(scroller) else { fail("missing port") }
  assert_eq((scroller.rect.width, scroller.max_y), (220.0, 0.0))
  assert_true(page.scroll.ports.get(61) is None)
  assert_eq(page.wheel(40, 10, 0, 120), None)
}

///|
test "rotating a card changes visual bounds but not the observed CSS boxes" {
  let page = LiveDomLayout::new(410, 300)
  let html =
    #|<main><div id="card" data-crater-domid="82"></div></main>
  let css =
    #|body{margin:0}#card{position:absolute;left:30px;top:68px;box-sizing:border-box;width:116px;height:48px;border:2px solid;padding:6px}
  for angle in [0, 90, -90, 180] {
    page.set_document(html, css=[css + "#card{transform:rotate(\{angle}deg)}"])
    ignore(page.ensure_layout())
    guard page.committed_geometry(82) is Some(card) else { fail("missing card") }
    let rotated = angle == 90 || angle == -90
    let expected = if rotated { (64.0, 34.0, 48.0, 116.0) } else { (30.0, 68.0, 116.0, 48.0) }
    let b = card.border
    assert_eq((b.x, b.y, b.width, b.height), expected)
    assert_eq((card.client_width, card.client_height), (112.0, 44.0))
    assert_eq((card.content_width, card.content_height), (100.0, 32.0))
    assert_true(page.scroll.ports.get(82) is None)
  }
}

///|
test "a rotated SVG does not gain horizontal overflow from its own viewport" {
  let page = LiveDomLayout::new(260, 200)
  let html =
    #|<svg id="icon" data-crater-domid="93" width="80" height="44" viewBox="0 0 80 44"><rect width="80" height="44" fill="#0044ff"></rect></svg>
  page.set_document(html, css=["body{margin:0}svg{display:block;transform:rotate(90deg)}"])
  ignore(page.ensure_layout())
  guard page.committed_geometry(93) is Some(icon) else { fail("missing icon") }
  assert_eq((icon.border.width, icon.border.height), (44.0, 80.0))
  assert_eq((icon.client_width, icon.client_height), (80.0, 44.0))
  if page.scroll.ports.get(93) is Some(p) {
    assert_eq((p.max_x, p.max_y), (0.0, 0.0))
  }
}

///|
test "in-flow trailing margins belong only to their own active scrollport" {
  let page = LiveDomLayout::new(460, 300)
  let html =
    #|<main data-crater-domid="71"><div data-crater-domid="72"><section></section></div></main>
  let css =
    #|body{margin:0}main{width:106px;height:62px;overflow:hidden}div{position:relative;box-sizing:content-box;width:96px;height:52px;padding:5px}section{width:112px;height:66px;margin:0 11px 13px 0}
  for mode in ["visible", "clip", "hidden", "auto"] {
    page.set_document(html, css=[css + "div{overflow:\{mode};scrollbar-width:none}"])
    ignore(page.ensure_layout())
    guard page.scroll.ports.get(72) is Some(p) else { fail("missing extent") }
    let active = mode == "hidden" || mode == "auto"
    assert_eq((p.max_x, p.max_y), if active { (27.0, 27.0) } else { (11.0, 9.0) })
    guard page.scroll.ports.get(71) is Some(outer) else { fail("missing parent") }
    assert_eq((outer.max_x, outer.max_y), if mode == "visible" { (11.0, 9.0) } else { (0.0, 0.0) })
  }
}

///|
test "positioned overflow reaches its border edge without margins or end padding" {
  let page = LiveDomLayout::new(360, 240)
  let html =
    #|<main data-crater-domid="74"><aside></aside></main>
  let css =
    #|body{margin:0}main{position:relative;overflow:hidden;box-sizing:content-box;width:96px;height:52px;padding:5px}aside{position:absolute;left:0;top:0;width:112px;height:66px;margin:0 11px 13px 0}
  page.set_document(html, css=[css])
  ignore(page.ensure_layout())
  guard page.scroll.ports.get(74) is Some(p) else { fail("missing extent") }
  assert_eq((p.max_x, p.max_y), (6.0, 4.0))
}

///|
test "fixed grid tracks set the scrollable area independently of trailing margins" {
  let page = LiveDomLayout::new(360, 240)
  let html =
    #|<main data-crater-domid="77"><section></section></main>
  let css =
    #|body{margin:0}main{display:grid;overflow:hidden;box-sizing:content-box;width:96px;height:52px;padding:5px;grid-template-columns:120px;grid-template-rows:72px}section{width:112px;height:66px;margin:0 11px 13px 0}
  page.set_document(html, css=[css])
  ignore(page.ensure_layout())
  guard page.scroll.ports.get(77) is Some(p) else { fail("missing grid") }
  assert_eq((p.max_x, p.max_y), (24.0, 20.0))
}

///|
test "out-of-flow block margins stay inside their independent formatting context" {
  let page = LiveDomLayout::new(360, 240)
  let html =
    #|<main id="parent" data-crater-domid="77"><section id="child"></section></main>
  let css = "body{margin:0}main{top:4px;left:4px;width:96px}section{height:66px;margin:7px 0 13px}"
  for position in ["absolute", "fixed"] {
    page.set_document(html, css=[css + "main{position:\{position}}"])
    assert_eq(scrolled_box(page, "parent").height, 86.0)
    assert_eq(scrolled_box(page, "child").y, 11.0)
    assert_false(page.scroll.ports.contains(77))
  }
}

///|
test "grid scrolling follows aligned fixed tracks with gaps and empty cells" {
  let page = LiveDomLayout::new(340, 220)
  let html =
    #|<main data-crater-domid="75"><section id="child"></section></main>
  let css =
    #|body{margin:0}main{display:grid;box-sizing:content-box;width:96px;height:52px;overflow:auto;scrollbar-width:none;padding:4px;border:1px solid;grid-template-columns:52px 60px;grid-template-rows:36px 30px;gap:8px}section{grid-column:2;grid-row:2;width:41px;height:22px;margin:0 11px 13px 0}
  for (alignment, x, y, mx, my) in [
    ("start", 65.0, 49.0, 24.0, 22.0),
    ("center", 53.0, 38.0, 12.0, 11.0),
    ("end", 41.0, 27.0, 0.0, 0.0),
  ] {
    page.set_document(html, css=[css + "main{justify-content:\{alignment};align-content:\{alignment}}"])
    let child = scrolled_box(page, "child")
    assert_eq((child.x, child.y), (x, y))
    guard page.scroll.ports.get(75) is Some(p) else { fail("missing grid") }
    assert_eq((p.max_x, p.max_y), (mx, my))
  }
  page.set_document("<main data-crater-domid=\"75\"></main>", css=[css])
  ignore(page.ensure_layout())
  guard page.scroll.ports.get(75) is Some(empty) else { fail("missing empty grid") }
  assert_eq((empty.max_x, empty.max_y), (24.0, 22.0))
}

///|
test "center a grid once even when a child protrudes beyond its track" {
  let page = LiveDomLayout::new(360, 240)
  let html =
    #|<main data-crater-domid="78"><section id="child"></section></main>
  let css =
    #|body{margin:0}main{display:grid;align-content:center;justify-content:center;overflow:hidden;box-sizing:content-box;width:96px;height:52px;padding:4px;border:1px solid;grid-template-columns:88px;grid-template-rows:50px}section{width:112px;height:66px;margin:0 11px 13px 0}
  page.set_document(html, css=[css])
  let child = scrolled_box(page, "child")
  assert_eq((child.x, child.y), (9.0, 6.0))
  guard page.scroll.ports.get(78) is Some(p) else { fail("missing centered grid") }
  assert_eq((p.max_x, p.max_y), (16.0, 11.0))
  page.request_scroll(78, 100, 100)
  let moved = scrolled_box(page, "child")
  assert_eq((moved.x, moved.y), (-7.0, -5.0))
}

///|
test "empty editing hosts reserve a caret line before script or wheel input" {
  let page = LiveDomLayout::new(520, 390)
  let html =
    #|<main data-crater-domid="92"><div id="normal" contenteditable="true"></div><div id="tall" contenteditable=""></div><div id="floor" contenteditable="plaintext-only"></div><div id="full" contenteditable="true">First line</div><div id="off" contenteditable="false"></div></main>
  let css =
    #|body{margin:0}main{margin:20px}div{border:2px solid;padding:4px 9px;font:14px/22px sans-serif;margin-bottom:10px}#tall:empty{line-height:34px}#floor{min-height:64px}
  page.set_document(html, css=[css])
  for (key, height) in [
    ("normal", 34.0),
    ("tall", 46.0),
    ("floor", 76.0),
    ("full", 34.0),
    ("off", 12.0),
  ] {
    assert_eq(scrolled_box(page, key).height, height)
  }
  assert_false(page.scroll.ports.contains(92))
}

///|
test "reusing an edited sheet array still invalidates the previous layout" {
  let page = LiveDomLayout::new(320, 200)
  let html = "<div id='box' data-crater-domid='109'></div>"
  let sheets = ["#box{width:81px;height:19px}"]
  page.set_document(html, css=sheets)
  assert_eq(scrolled_box(page, "box").width, 81.0)
  sheets[0] = "#box{width:87px;height:22px}"
  page.set_document(html, css=sheets)
  let b = scrolled_box(page, "box")
  assert_eq((b.width, b.height), (87.0, 22.0))
  assert_eq(page.reflow_count(), 2)
}

///|
test "repeated sheets still honor inline variables descendants and viewport changes" {
  let page = LiveDomLayout::new(320, 200)
  let css = [
    "main{height:12px;width:50vw}main:has(.selected){height:27px}#box{width:var(--size, 80px);height:12px}",
  ]
  fn show(attrs : String, name : String) -> (Double, Double, Double) raise {
    let html = "<main id='bar' \{attrs}><div id='box' class='\{name}'></div></main>"
    page.set_document(html, css~)
    let bar = scrolled_box(page, "bar")
    (bar.width, bar.height, scrolled_box(page, "box").width)
  }
  assert_eq(show("", "item"), (160.0, 12.0, 80.0))
  assert_eq(show("", "selected"), (160.0, 27.0, 80.0))
  assert_eq(show("style='--size:93px'", "selected"), (160.0, 27.0, 93.0))
  assert_eq(show("style='--size:81px'", "item"), (160.0, 12.0, 81.0))
  assert_eq(show("", "item"), (160.0, 12.0, 80.0))
  page.set_viewport(400, 200)
  assert_eq(show("", "item"), (200.0, 12.0, 80.0))
}

///|
test "a baseline-aligned image contributes the descent of its parent's line" {
  guard @linux_text.require_grayscale_raster() is Ok(_) else { return }
  let page = LiveDomLayout::new(340, 240)
  let html =
    #|<div id="tall"><img id="photo" width="48" height="48" src="photo.svg"></div>
    #|<div id="tiny"><svg id="badge" width="48" height="6"></svg></div>
    #|<div id="next"></div>
  page.set_document(html, css=[
    "body{margin:0;font:16px/23px Arial}div{width:80px}#next{height:1px}",
  ])
  let tall = scrolled_box(page, "tall")
  let tiny = scrolled_box(page, "tiny")
  let photo = scrolled_box(page, "photo")
  let badge = scrolled_box(page, "badge")
  assert_eq((tall.height, tiny.height), (54.0, 23.0))
  assert_eq((photo.y, photo.height), (0.0, 48.0))
  assert_eq((badge.y - tiny.y, badge.height), (11.0, 6.0))
  assert_eq(scrolled_box(page, "next").y, 77.0)
}

///|
test "media line bounds affect passive overflow and clamp the wheel at the line edge" {
  guard @linux_text.require_grayscale_raster() is Ok(_) else { return }
  let page = LiveDomLayout::new(300, 200)
  let html =
    #|<div data-crater-domid="241"><img width="48" height="48" src="photo.svg"></div>
    #|<div data-crater-domid="242" id="pane"><svg width="48" height="48" id="art"></svg></div>
  page.set_document(html, css=[
    "body{margin:0}div{width:64px;height:48px;font:16px/23px Arial}#pane{overflow:auto;scrollbar-width:none}",
  ])
  let start = scrolled_box(page, "art")
  for id in [241, 242] {
    guard page.scroll.ports.get(id) is Some(port) else { fail("line overflow") }
    assert_eq(port.max_y, 6.0)
  }
  assert_eq(page.wheel(8, 54, 0, 100), Some(242))
  assert_eq(scrolled_box(page, "art").y, start.y - 6)
  assert_eq(page.wheel(8, 54, 0, 100), None)
  assert_eq(page.scroll_y, 0.0)
}

///|
test "a block, flex item or top-aligned image gets no extra baseline space" {
  let page = LiveDomLayout::new(320, 240)
  for item in ["svg{display:block}", "div{display:flex}", "svg{vertical-align:top}",
               "div{font-size:0;line-height:0}"] {
    page.set_document("<div id='row'><svg width='48' height='48'></svg></div>",
      css=["body{margin:0}div{font:16px/23px Arial}" + item])
    assert_eq(scrolled_box(page, "row").height, 48.0)
  }
}

///|
test "embedded SVG gets a local viewport unless the author allows overflow" {
  let page = LiveDomLayout::new(300, 200)
  let html =
    #|<section><svg data-crater-domid="260" width="60" height="30"></svg>
    #|<svg data-crater-domid="261" style="overflow:visible" width="60" height="30"></svg>
    #|<svg data-crater-domid="262" class="wide" width="60" height="30"></svg>
    #|<svg data-crater-domid="263" overflow="visible" width="60" height="30"></svg></section>
  page.set_document(html, css=["body{margin:0}svg{display:block}.wide{overflow:visible}"])
  ignore(page.ensure_layout())
  guard page.scroll.ports.get(260) is Some(p) else { fail("SVG viewport") }
  assert_eq((p.rect.width, p.rect.height, p.max_x, p.max_y), (60.0, 30.0, 0.0, 0.0))
  assert_false(p.wheel_x || p.wheel_y)
  for id in [261, 262, 263] {
    assert_true(page.committed_geometry(id) is Some(_))
    assert_true(page.scroll.ports.get(id) is None)
  }
}

///|
test "a style bundle lives for one page and never caches DOM matches" {
  let page = LiveDomLayout::new(320, 200)
  let css = ["div{width:125px;height:24px}div:empty{height:16px}"]
  page.set_document("<div id='bar'></div>", css~)
  assert_eq(scrolled_box(page, "bar").height, 16.0)
  let first = page.sheets.unwrap()
  page.set_document("<div id='bar'>Text</div>", css=css.copy())
  assert_eq(scrolled_box(page, "bar").height, 24.0)
  let second = page.sheets.unwrap()
  assert_true(physical_equal(first.normalized, second.normalized))
  assert_true(physical_equal(first.bundle.stylesheets, second.bundle.stylesheets))
  page.reset_scroll()
  assert_true(page.sheets is None)
  assert_eq(scrolled_box(page, "bar").height, 24.0)
  assert_false(physical_equal(first.normalized, page.sheets.unwrap().normalized))
}

///|
test "SVG graphics use drawing coordinates, never HTML scroll dimensions" {
  let page = LiveDomLayout::new(320, 300)
  let html =
    #|<div data-crater-domid="270"><svg id="badge" data-crater-domid="271" width="108" height="60">
    #|  <rect x="80" y="40" width="82" height="56"></rect>
    #|  <rect width="202" height="124"></rect>
    #|</svg></div>
  for overflow in ["hidden", "auto", "scroll", "visible", "clip"] {
    page.set_document(html, css=[
      "body{margin:0}div{width:114px;height:72px;overflow:auto}svg{display:block;overflow:" +
      overflow + ";scrollbar-width:none}",
    ])
    page.request_scroll(271, 55, 38)
    ignore(page.ensure_layout())
    guard page.scroll.ports.get(270) is Some(parent) else { fail("container") }
    assert_eq((parent.max_x, parent.max_y), (0.0, 0.0))
    if overflow is ("visible" | "clip") {
      assert_true(page.scroll.ports.get(271) is None)
    } else {
      guard page.scroll.ports.get(271) is Some(p) else { fail("viewport") }
      assert_eq((p.rect.width, p.rect.height), (108.0, 60.0))
      assert_eq((p.max_x, p.max_y, p.x, p.y), (0.0, 0.0, 0.0, 0.0))
    }
    assert_eq(page.wheel(16, 20, 0, 120), None)
  }
}

///|
test "box rewrites do not mutate cached external declarations for the next DOM" {
  let page = LiveDomLayout::new(320, 180)
  let css = [
    "body{margin:0}div{border:1.5px solid red;padding:0;margin:4px 8px;margin-block:6px;width:52px;height:16px}",
  ]
  let first = "<div id='item'>A</div>"
  let second = "<style>body{direction:rtl}</style><div id='item'>B</div>"
  let fresh = LiveDomLayout::new(320, 180)
  fresh.set_document(second, css~)
  let expected = scrolled_box(fresh, "item")
  page.set_document(first, css~)
  let before = scrolled_box(page, "item")
  let sheets = page.sheets.unwrap()
  page.set_document(second, css~)
  let after = scrolled_box(page, "item")
  assert_eq((after.x, after.y, after.width, after.height),
    (expected.x, expected.y, expected.width, expected.height))
  assert_true(physical_equal(page.sheets.unwrap().bundle.stylesheets, sheets.bundle.stylesheets))
  // Crater caches parsed external bundles globally. Parse the authored
  // stylesheet independently so we cannot compare the same shared array.
  let original = @css.parse_stylesheet(sheets.rewritten[1])
  let cached = sheets.bundle.stylesheets[1].rules
  assert_eq(original.rules.length(), 2)
  for i, rule in original.rules {
    let current = cached[i].declarations
    assert_eq(current.length(), rule.declarations.length())
    for j, d in rule.declarations {
      assert_eq(current[j].property, d.property)
      if d.value is Value(value) {
        guard current[j].value is Value(raw) else { fail("missing declaration") }
        assert_eq(raw, value)
      }
    }
  }
  page.set_document(first, css~)
  let again = scrolled_box(page, "item")
  assert_eq((again.x, again.y, again.width, again.height),
    (before.x, before.y, before.width, before.height))
}

///|
test "isolated measurements inherit nested offsets, clamp locally and preserve live geometry" {
  let live = LiveDomLayout::new(400, 280)
  let scratch = LiveDomLayout::new(400, 280)
  let html =
    #|<div data-crater-domid="310"><section data-crater-domid="311">
    #|<div data-crater-domid="312"><main data-crater-domid="313"></main></div>
    #|</section></div>
  let css = [
    "body{margin:0}div{width:100px;height:80px;overflow:auto;scrollbar-width:none}" +
    "section{width:180px;height:140px}main{width:160px;height:100px}",
  ]
  live.set_document(html, css~)
  live.request_scroll(310, 23, 38)
  live.request_scroll(312, 8, 17)
  ignore(live.ensure_layout())
  let count = live.layout_pass_count()
  let visible = live.scroll_metrics().stringify()
  scratch.set_document(html, css~)
  scratch.copy_scroll_from(live)
  ignore(scratch.ensure_layout())
  assert_eq(scratch.committed_scroll(310), Some((180.0, 140.0, 23.0, 38.0)))
  assert_eq(scratch.committed_scroll(312), Some((160.0, 100.0, 8.0, 17.0)))
  assert_eq(scratch.committed_scroll(313), Some((160.0, 100.0, 0.0, 0.0)))
  assert_eq(scratch.committed_bounds(313).map(b => (b.x, b.y)), Some((-31.0, -55.0)))
  scratch.request_scroll(310, 999, 999)
  scratch.request_scroll(312, 999, 999)
  ignore(scratch.ensure_layout())
  assert_eq(scratch.committed_scroll(310), Some((180.0, 140.0, 80.0, 60.0)))
  assert_eq(scratch.committed_scroll(312), Some((160.0, 100.0, 60.0, 20.0)))
  assert_eq(scratch.committed_bounds(313).map(b => (b.x, b.y)), Some((-140.0, -80.0)))
  assert_eq(live.layout_pass_count(), count)
  assert_eq(live.scroll_metrics().stringify(), visible)
  assert_eq(live.committed_bounds(313).map(b => (b.x, b.y)), Some((-31.0, -55.0)))
  scratch.copy_scroll_from(live)
  scratch.request_scroll(312, 0, 0)
  ignore(scratch.ensure_layout())
  assert_eq(scratch.committed_bounds(313).map(b => (b.x, b.y)), Some((-23.0, -38.0)))
}

///|
test "a temporary port absent from the live tree cannot retain a previous offset" {
  let live = LiveDomLayout::new(400, 280)
  let scratch = LiveDomLayout::new(400, 280)
  live.set_document("<div></div>")
  ignore(live.ensure_layout())
  scratch.set_document(
    "<main data-crater-domid='320'><div data-crater-domid='321'></div></main>",
    css=["body{margin:0}main{width:80px;height:50px;overflow:hidden}div{width:100px;height:90px}"])
  scratch.copy_scroll_from(live)
  scratch.request_scroll(320, 14, 35)
  ignore(scratch.ensure_layout())
  assert_eq(scratch.committed_scroll(320), Some((100.0, 90.0, 14.0, 35.0)))
  assert_true(live.committed_scroll(320) is None)
  scratch.copy_scroll_from(live)
  ignore(scratch.ensure_layout())
  assert_eq(scratch.committed_scroll(320), Some((100.0, 90.0, 0.0, 0.0)))
  assert_eq(scratch.committed_bounds(321).map(b => (b.x, b.y)), Some((0.0, 0.0)))
}

///|
test "grid indentation does not allocate tracks or displace painted labels" {
  let page = LiveDomLayout::new(400, 300)
  let html =
    #|<section data-crater-domid="350"><nav id="row">
    #|  <button id="first">A</button>
    #|  <button id="second">BB</button>
    #|  <button id="third">CCC</button>
    #|  <button id="fourth">DDDD</button>
    #|</nav></section>
  for kind in ["grid", "inline-grid"] {
    page.set_document(html, css=[
      "body{margin:0}section{width:240px;height:84px;overflow:auto;scrollbar-width:none}" +
      "nav{display:" + kind + ";grid-template-columns:100px 100px;gap:8px;width:208px}" +
      "button{width:100px;height:36px;border:none;padding:0;font:14px/20px Arial}",
    ])
    let dl = page.ensure_layout()
    let row = scrolled_box(page, "row")
    assert_eq(row.height, 80.0)
    assert_eq(scrolled_box(page, "second").x, 108.0)
    assert_eq(scrolled_box(page, "fourth").y, 44.0)
    let text = dl.cmds.filter(fn(cmd) { cmd.op == 5 })
    assert_eq(text.map(cmd => cmd.text_len), [1U, 2U, 3U, 4U])
    assert_true(text[1].x >= 108.0 && text[2].x < 100.0 && text[2].y >= 44.0)
    guard page.scroll.ports.get(350) is Some(port) else { fail("port") }
    assert_eq(port.max_y, 0.0)
    assert_eq(page.wheel(54, 28, 0, 120), None)
  }
}

///|
test "grid gaps exclude only whitespace, retaining real anonymous items" {
  let page = LiveDomLayout::new(360, 200)
  for (text, expected) in [(" \n\t ", 62.0), ("X", 124.0), ("\u{a0}", 124.0)] {
    page.set_document("<div><span>A</span>" + text + "<span id='end'>B</span></div>",
      css=["body{margin:0}div{display:grid;grid-template-columns:repeat(3,54px);gap:8px}"])
    assert_eq(scrolled_box(page, "end").x, expected)
  }
}

///|
test "button labels center in the content area without overriding explicit flex layout" {
  guard @linux_text.require_grayscale_raster() is Ok(_) else { return }
  let page = LiveDomLayout::new(420, 200)
  let html =
    #|<section><button id="one">A</button><button><span id="two">B</span></button><button id="three">C</button></section>
  page.set_document(html, css=[
    "body{margin:0}section{display:grid;grid-template-columns:repeat(3,110px)}" +
    "button{width:104px;height:36px;border:none;padding:0;font:14px/20px Arial}" +
    "#three{display:flex;align-items:flex-start}",
  ])
  let dl = page.ensure_layout()
  let label = scrolled_box(page, "two")
  assert_eq((label.y, label.height), (10.0, 16.0))
  let text = dl.cmds.filter(fn(cmd) { cmd.op == 5 })
  assert_eq(text.length(), 3)
  assert_eq(text[0].y, text[1].y)
  assert_eq(text[0].y - text[2].y, 8.0)
}

///|
test "discrete wheel displacement is bounded separately by each client axis" {
  let page = LiveDomLayout::new(400, 300)
  let html =
    #|<section data-crater-domid="80"><div id="plane"></div></section>
  page.set_document(html, css=[
    "body{margin:0}section{width:60px;height:80px;border:3px solid;overflow:auto;scrollbar-width:none}div{width:500px;height:500px}",
  ])
  assert_eq(page.wheel(25, 25, 120, 120, discrete=true), Some(80))
  let first = scrolled_box(page, "plane")
  assert_eq((first.x, first.y), (-57.0, -77.0))
  assert_eq(page.wheel(25, 25, 120, 120), Some(80))
  let pixels = scrolled_box(page, "plane")
  assert_eq((pixels.x, pixels.y), (-177.0, -197.0))
  assert_eq(page.wheel(25, 25, -120, -120, discrete=true), Some(80))
  let reverse = scrolled_box(page, "plane")
  assert_eq((reverse.x, reverse.y), (-117.0, -117.0))
}

///|
test "a discrete notch chains at the edge with the receiving port's limit" {
  let page = LiveDomLayout::new(300, 240)
  let html =
    #|<main data-crater-domid="90"><section data-crater-domid="91"><div id="line"></div></section><footer></footer></main>
  page.set_document(html, css=[
    "body{margin:0}main,section{overflow:auto;scrollbar-width:none}main{height:96px}section{height:40px}div{height:84px}footer{height:300px}",
  ])
  assert_eq(page.wheel(10, 10, 0, 120, discrete=true), Some(91))
  assert_eq(scrolled_box(page, "line").y, -40.0)
  assert_eq(page.wheel(10, 10, 0, 120, discrete=true), Some(91))
  assert_eq(scrolled_box(page, "line").y, -44.0)
  assert_eq(page.wheel(10, 10, 0, 120, discrete=true), Some(90))
  assert_eq(scrolled_box(page, "line").y, -140.0)
  assert_eq(page.scroll_y, 0.0)
}

///|
test "an unwrapped two-word label aligns the same with and without an inline wrapper" {
  guard @linux_text.require_grayscale_raster() is Ok(_) else { return }
  let page = LiveDomLayout::new(420, 310)
  for align in ["center", "right", "left"] {
    for tag in ["button", "div"] {
      let html = "<" + tag + " id='first'>Far corner</" + tag + "><" + tag +
        " id='second'><span id='label'>Far corner</span></" + tag + ">"
      page.set_document(html, css=[
        "body{margin:0;width:200px}" + tag +
        "{width:176px;height:40px;padding:0 4px 0 8px;border:0;font:16px/20px Arial;text-align:" +
        align + "}",
      ])
      let text = page.ensure_layout().cmds.filter(fn(cmd) { cmd.op == 5 })
      assert_eq(text.length(), 2)
      let first = text[0].x - scrolled_box(page, "first").x
      let second = text[1].x - scrolled_box(page, "second").x
      assert_true((first - second).abs() < 1)
      let space = scrolled_box(page, "first").width - 12 - text[0].w
      let offset = if align == "left" { 0.0 } else if align == "right" { space } else { space / 2 }
      assert_true((first - 8 - offset).abs() < 1)
    }
  }
}

///|
test "auto grid width fills the block after both margins and preserves authored constraints" {
  let page = LiveDomLayout::new(440, 200)
  let html =
    #|<section data-crater-domid="351"><nav id="row"><div id="cell"></div></nav></section>
  for (css, x, w, inner) in [
    ("margin:0 12px", 12.0, 312.0, 312.0),
    ("margin:0 20px 0 14px", 14.0, 302.0, 302.0),
    ("margin:0 12px;border:2px solid;padding:0 6px", 12.0, 312.0, 296.0),
    ("margin:0 12px;border:2px solid;padding:0 6px;box-sizing:border-box", 12.0, 312.0, 296.0),
    ("margin:0 10px 0 -6px", -6.0, 332.0, 332.0),
    ("margin:0 8px;width:232px", 8.0, 232.0, 232.0),
    ("margin:0 12px;min-width:316px", 12.0, 316.0, 316.0),
    ("margin:0 12px;max-width:280px", 12.0, 280.0, 280.0),
    ("margin:0 12px;max-width:320px", 12.0, 312.0, 312.0),
    ("margin:0 12.5%", 42.0, 252.0, 252.0),
  ] {
    page.set_document(html, css=[
      "body{margin:0}section{width:336px;height:80px;overflow:auto;scrollbar-width:none}" +
      "nav{display:grid;grid-template-columns:1fr;" + css + "}div{height:32px}",
    ])
    let row = scrolled_box(page, "row")
    assert_eq((row.x, row.width), (x, w))
    assert_eq(scrolled_box(page, "cell").width, inner)
    // With min-width:316px the two margins extend to 340px. The
    // remaining four pixels are real, even though the cell itself fits.
    let moved = page.wheel(28, 24, 120, 0, discrete=true)
    if w == 316 {
      assert_eq(moved, Some(351))
      assert_eq(scrolled_box(page, "row").x, x - 4)
    } else {
      assert_eq(moved, None)
    }
  }
}

///|
test "button default text alignment yields to an author's start or end alignment" {
  guard @linux_text.require_grayscale_raster() is Ok(_) else { return }
  let page = LiveDomLayout::new(440, 200)
  let html =
    #|<button><span id="one">Line</span></button><button style="text-align:start"><span id="two">Line</span></button><button id="last"><span id="three">Line</span></button>
  page.set_document(html, css=[
    "body{margin:0}button{display:block;width:168px;height:36px;padding:0;border:none;font:14px/20px Arial}#last{text-align:right}",
  ])
  let first = scrolled_box(page, "one")
  assert_true((first.x * 2 + first.width - 168).abs() < 0.01)
  assert_eq(scrolled_box(page, "two").x, 0.0)
  let last = scrolled_box(page, "three")
  assert_true((last.x + last.width - 168).abs() < 0.01)
}

///|
test "a private page reflow clamps native scroll without changing the live viewport" {
  let live = LiveDomLayout::new(320, 200)
  let scratch = LiveDomLayout::new(320, 200)
  let html =
    #|<main id="canvas"></main>
  live.set_document(html, css=["body{margin:0}main{width:520px;height:400px}"])
  live.request_scroll(-1, 999, 999)
  ignore(live.ensure_layout())
  let passes = live.layout_pass_count()
  assert_eq((live.scroll_x, live.scroll_y), (200.0, 200.0))
  scratch.set_document(html, css=["body{margin:0}main{width:370px;height:234px}"])
  scratch.copy_scroll_from(live)
  let rect = scrolled_box(scratch, "canvas")
  assert_eq((rect.x, rect.y), (-50.0, -34.0))
  assert_eq(scratch.committed_scroll(-1), Some((370.0, 234.0, 50.0, 34.0)))
  assert_eq(live.layout_pass_count(), passes)
  assert_eq((live.scroll_x, live.scroll_y), (200.0, 200.0))
  // The rendering API also accepts deliberate offsets outside a page.
  live.set_scroll(20, 80)
  scratch.copy_scroll_from(live)
  ignore(scratch.ensure_layout())
  assert_eq((scratch.scroll_x, scratch.scroll_y), (20.0, 80.0))
}

///|
test "synchronous measurements place scrollports without rasterizing or reading image files" {
  let view = LiveDomLayout::new(360, 210)
  let mut reads = 0
  view.set_icon_reader(_ => {
    reads += 1
    Some("<svg viewBox=\"0 0 8 8\"><rect width=\"8\" height=\"8\" fill=\"#4080ff\"/></svg>")
  })
  let html =
    #|<main data-crater-domid="801"><article data-crater-domid="802"></article></main>
    #|<img width="24" height="24" src="badge.svg">
  let css = [
    "body{margin:0}main{width:108px;height:80px;overflow:auto;scrollbar-width:none}" +
    "article{width:182px;height:139px}img{display:block;width:24px;height:24px}",
  ]
  view.set_document(html, css~)
  view.request_scroll(801, 999, 999)
  view.ensure_geometry()
  assert_eq(view.committed_scroll(801), Some((182.0, 139.0, 74.0, 59.0)))
  assert_eq(view.committed_bounds(802).map(b => (b.x, b.y)), Some((-74.0, -59.0)))
  assert_eq(reads, 0)
  assert_true(view.cached is None)
  assert_eq(view.reflow_count(), 1)
  let passes = view.layout_pass_count()
  view.ensure_geometry()
  assert_eq(view.layout_pass_count(), passes)
  // A later paint still needs a real list, without a second reflow.
  let list = view.ensure_layout()
  assert_true(list.cmds.any(cmd => cmd.op == 6))
  assert_eq(reads, 1)
  assert_eq(view.reflow_count(), 1)
  assert_eq(view.committed_bounds(802).map(b => (b.x, b.y)), Some((-74.0, -59.0)))
  view.ensure_geometry()
  ignore(view.ensure_layout())
  assert_eq(reads, 1)
  view.request_scroll(801, 18, 22)
  view.ensure_geometry()
  assert_true(view.cached is None)
  assert_eq(view.reflow_count(), 1)
  assert_eq(view.committed_bounds(802).map(b => (b.x, b.y)), Some((-18.0, -22.0)))
  assert_eq(reads, 1)
  view.set_document(html, css=css + ["article{width:114px;height:88px}"])
  view.ensure_geometry()
  assert_eq(view.committed_scroll(801), Some((114.0, 88.0, 6.0, 8.0)))
  assert_eq(view.committed_bounds(802).map(b => (b.x, b.y)), Some((-6.0, -8.0)))
  assert_eq(reads, 1)
  assert_eq(view.reflow_count(), 2)
  assert_true(view.ensure_layout().cmds.any(cmd => cmd.op == 6))
  assert_eq(reads, 2)
  assert_eq(view.reflow_count(), 2)
}

///|
test "a blockified inline label centers the entire run inside its flex or grid item" {
  guard @linux_text.require_grayscale_raster() is Ok(_) else { return }
  let page = LiveDomLayout::new(420, 220)
  for display in ["flex", "grid"] {
    for rule in ["", "span{width:122px}"] {
      page.set_document("<section><span id='label'>Far corner</span></section>", css=[
        "body{margin:0}section{display:" + display +
        ";align-items:start;width:176px;height:48px;text-align:center;font:16px/20px Arial}" + rule,
      ])
      let text = page.ensure_layout().cmds.filter(fn(cmd) { cmd.op == 5 })
      assert_eq(text.length(), 1)
      let label = scrolled_box(page, "label")
      let expected = if !rule.is_empty() { 122.0 } else if display == "grid" { 176.0 } else { text[0].w }
      assert_true((label.width - expected).abs() < 1)
      assert_true((text[0].x - label.x - (label.width - text[0].w) / 2).abs() < 1)
    }
  }
}

///|
test "a non-stretched auto grid column uses its one-line item's content width" {
  guard @linux_text.require_grayscale_raster() is Ok(_) else { return }
  let page = LiveDomLayout::new(420, 220)
  // The display command stores the raster's ink width. Grid sizing and
  // text alignment both use the fractional advance, including whitespace.
  let label_text = "Small space here"
  let bytes = @utf8.encode(label_text)
  let family = @utf8.encode(web_family("Arial", label_text))
  let advance = web_measure(bytes, bytes.length(), family, family.length(), 14, 400, -1, 0, 0)
  assert_true(advance > 0 && advance < 176)
  for (rule, factor, fixed) in [
    ("justify-content:start", 0.0, 0.0),
    ("justify-content:center;grid-template-columns:auto", 0.5, 0.0),
    ("justify-content:end;grid-auto-columns:auto", 1.0, 0.0),
    ("justify-content:start;direction:rtl", 1.0, 0.0),
    ("justify-content:start;grid-template-columns:122px", 0.0, 122.0),
    ("justify-content:start;grid-auto-columns:108px", 0.0, 108.0),
    ("justify-content:stretch", 0.0, 176.0),
    ("", 0.0, 176.0),
  ] {
    page.set_document("<section><span id='label'>Small space here</span></section>", css=[
      "body{margin:0}section{display:grid;align-items:start;width:176px;height:48px;" +
      "padding:0 4px 0 12px;border:2px solid;text-align:center;font:14px/20px Arial;" + rule + "}",
    ])
    let text = page.ensure_layout().cmds.filter(fn(cmd) { cmd.op == 5 })
    let label = scrolled_box(page, "label")
    let w = if fixed > 0 { fixed } else { advance }
    assert_true((label.width - w).abs() < 0.01)
    assert_true((label.x - 14 - factor * (176 - w)).abs() < 0.01)
    if w >= advance {
      assert_eq(text.length(), 1)
      assert_eq(label.height, 20.0)
      assert_true((text[0].x - label.x - (w - advance) / 2).abs() < 0.01)
    } else {
      // The 108px fixed track is narrower than the 108.17px advance
      // with Liberation Sans. The second line must also be painted.
      assert_eq(text.length(), 2)
      assert_eq(text[1].y - text[0].y, 20.0)
      assert_eq(label.height, 40.0)
    }
  }
}

///|
test "universal selector candidates keep functional arguments and the shared stylesheet" {
  let root = @html.parse_document(
    "<main class='on' data-slot=''><div class='row'></div></main>",
  ).root
  let css =
    #|.off > * { height:1px }
    #|[missing] * { height:2px }
    #|.on > * { height:3px }
    #|[data-slot] * { height:4px }
    #|:not(.off) { height:5px }
    #|:is(.off, .row) { height:6px }
    #|[data-emoon-scrollbar] { height:7px }
  let original = @css.IndexedStylesheet::new(@css.parse_stylesheet(css))
  let a = [original]
  let b = [original]
  narrow_style_candidates(root, a)
  narrow_style_candidates(root, b, scrollbars=true)
  assert_eq(original.index.universal.length(), 7)
  assert_eq(a[0].index.universal.length(), 4)
  assert_eq(b[0].index.universal.length(), 5)
  for i in 0..<4 {
    assert_true(physical_equal(a[0].stylesheet.rules[i], original.stylesheet.rules[i + 2]))
  }
  // A stylesheet without avoidable universal candidates needs no new index.
  let first = a[0]
  narrow_style_candidates(root, a)
  assert_true(physical_equal(first, a[0]))
}

///|
test "a later DOM can activate previously absent class and attribute selectors" {
  let page = LiveDomLayout::new(320, 180)
  let css = [
    "body{margin:0}div{height:20px}.wide>*{height:36px}[data-big]>*{height:48px}" +
    "@media (min-width:400px){.wide>*{height:80px}}",
  ]
  let mut previous = None
  for (attr, expected) in [
    ("", 20.0), ("class='wide'", 36.0), ("class='wide' data-big", 48.0),
    ("", 20.0), ("data-big='1'", 48.0),
  ] {
    page.set_document("<main " + attr + "><div id='box'></div></main>", css~)
    assert_eq(scrolled_box(page, "box").height, expected)
    let sheets = page.sheets.unwrap().bundle.stylesheets
    if previous is Some(old) { assert_true(physical_equal(old, sheets)) }
    previous = Some(sheets)
  }
}

///|
test "the plain cascade shares the filtered rules only for matching source sheets" {
  let root = @html.parse_document("<p class='item'></p>").root
  let sheet = @css.parse_stylesheet(
    "[inactive]{counter-reset:n 50}.off>*{display:none}.item{counter-increment:n 2}",
  )
  let other = @css.parse_stylesheet(".item{counter-increment:n 9}")
  let index = @css.IndexedStylesheet::new(sheet)
  let sources = [sheet, other]
  let indexes = [index, index]
  narrow_style_candidates(root, indexes, sources~)
  assert_true(physical_equal(sources[0], indexes[0].stylesheet))
  assert_true(physical_equal(sources[1], other))
  assert_eq(sources[0].rules.length(), 1)
  assert_true(physical_equal(sources[0].rules[0], sheet.rules[2]))
  assert_eq(sheet.rules.length(), 3)
  let p = @css.Element::new("p").add_class("item")
  let first = @css.cascade_element_with_media(p, [sources[0]], [], None)
  assert_eq(first.get_value("counter-increment"), Some("n 2"))
  let result = @css.cascade_element_with_media(p, sources, [], None)
  assert_eq(result.get_value("counter-increment"), Some("n 9"))
}

///|
test "counter content can start and stop matching across cached external styles" {
  let page = LiveDomLayout::new(320, 180)
  let css = [
    "body{margin:0}main{counter-reset:n 3}p{margin:0;counter-increment:n 2}" +
    "[data-step]>*{counter-increment:n 6}p::before{content:counter(n)}",
  ]
  for (attr, expected) in [("", "5"), ("data-step", "9"), ("", "5")] {
    page.set_document("<main " + attr + "><p></p></main>", css~)
    assert_eq(only_painted_run(page), expected)
  }
}

///|
test "flex indentation does not stop centering the labels of buttons" {
  guard @linux_text.require_grayscale_raster() is Ok(_) else { return }
  let page = LiveDomLayout::new(440, 210)
  for display in ["flex", "inline-flex"] {
    for gap in ["", " \n  ", "<i> \t\n </i>"] {
      let body = "<nav>" + gap + "<button>Move</button>" + gap +
        "<button id='next'>Plain</button>" + gap +
        "<button id='edge'>Code</button>" + gap + "</nav>"
      page.set_document(body, css=[
        "body{margin:0;font:16px/24px Arial}nav{display:" + display +
        ";gap:12px}button{width:112px;height:40px;padding:0;border:none;font:inherit}" +
        "i{display:contents}#edge{display:flex;align-items:flex-start}",
      ])
      let text = page.ensure_layout().cmds.filter(fn(c) { c.op == 5 })
      assert_eq(text.length(), 3)
      assert_eq(scrolled_box(page, "next").x, 124.0)
      assert_eq(scrolled_box(page, "edge").x, 248.0)
      assert_eq(text[0].y, text[1].y)
      assert_eq(text[0].y - text[2].y, 8.0)
    }
  }
}

///|
test "a flex row retains real anonymous text including non-breaking spaces" {
  let page = LiveDomLayout::new(360, 200)
  for (text, extra) in [("\t\n ", false), ("X", true), ("\u{a0}", true)] {
    page.set_document(
      "<nav><b>A</b>" + text + "<b id='end'>B</b></nav>",
      css=["body{margin:0}nav{display:flex;gap:8px}b{width:54px}"],
    )
    ignore(page.ensure_layout())
    let last = scrolled_box(page, "end")
    if extra { assert_true(last.x > 62) } else { assert_eq(last.x, 62.0) }
  }
}

///|
test "an intervening text space is not standalone flex indentation" {
  let page = LiveDomLayout::new(360, 200)
  page.set_document("<div>Example</div>")
  ignore(page.ensure_layout())
  let style = page.source.unwrap().root.style
  let measure : @core_layout.MeasureFunc = {
    func: fn(_, _) {
      { min_width: 8, max_width: 8, min_height: 16, max_height: 16 }
    },
  }
  fn text(content : String) -> @node.Node {
    @node.Node::text("#text", style, measure, content)
  }
  let items = [
    text("\r"), text("\t"), @node.Node::leaf("a", style),
    text("A"), text(" "), text("B"), @node.Node::leaf("b", style),
    @node.Node::with_measure("#text", style, measure),
  ]
  strip_container_whitespace(items, true)
  assert_eq(
    items.map(item => item.text.unwrap_or(item.id)),
    ["a", "A", " ", "B", "b", "#text"],
  )
}

///|
test "a suppressed marker paints no extra background or border after scrolling" {
  let page = LiveDomLayout::new(240, 130)
  let html =
    #|<main id="panel" data-crater-domid="50"><ul><li>One</li><li>Two</li><li>Three</li></ul></main>
  page.set_document(html, css=[
    "body{margin:0}main{width:200px;height:80px;overflow:auto;scrollbar-width:none}ul{margin:0;padding:0;list-style:none}li{font:16px/20px Arial;box-sizing:border-box;margin-left:48px;height:40px;background:#cc7755;border:1px solid #315591;border-radius:12px}",
  ])
  for y in [0.0, 40.0, 0.0] {
    page.request_scroll(50, 0, y)
    let list = page.ensure_layout()
    assert_eq(page.committed_scroll(50), Some((200.0, 120.0, 0.0, y)))
    let paint = list.cmds.filter(c => c.rgba == 0xcc7755ffU || c.rgba == 0x315591ffU)
    assert_false(paint.is_empty())
    assert_true(paint.all(c => c.x == 48.0 && c.w == 152.0))
    assert_eq(list.hit_test_id(38, 8), Some("panel"))
    assert_true(list.bounding_rect_by_id("list-marker") is None)
  }
}

///|
test "list marker paint leaves real author IDs and pointer targets unambiguous" {
  let page = LiveDomLayout::new(260, 160)
  let html =
    #|<main id="panel"><ul><li id="row">One</li></ul></main><div id="list-marker">Action</div>
  for list in ["none", "disc"] {
    page.set_document(html, css=[
      "body{margin:0}main{width:210px}ul{padding:0;margin:0;list-style:" + list +
      "}li{height:40px;margin-left:48px;font-size:16px}div{width:90px;height:34px}",
    ])
    let dl = page.ensure_layout()
    assert_eq(dl.hit_test_id(38, 8), Some("panel"))
    assert_eq(dl.hit_test_id(75, 10), Some("row"))
    assert_eq(dl.hit_test_id(12, 55), Some("list-marker"))
    assert_eq(dl.boxes.filter(b => b.id == "list-marker").length(), 1)
    assert_eq(scrolled_box(page, "list-marker").y, 40.0)
  }
}

///|
test "visible markers retain text paint without copying the list item box or probe text" {
  for (tag, marker) in [("ul", "•"), ("ol", "1.")] {
    let page = LiveDomLayout::new(260, 160)
    page.set_document("<" + tag + "><li id='row'>Label</li></" + tag + ">", css=[
      "body{margin:0}ol,ul{margin:0;padding:0}li{color:#306193;margin-left:48px;height:40px;font:16px/20px Arial;border:1px solid #984639;background:#ffd264;border-radius:8px}",
    ])
    let probe = page.prepare_frame_probes(Map([("row", true)]), []).stringify()
    assert_true(probe.contains("\"text\":\"Label\""))
    let dl = page.ensure_layout()
    let ink = dl.cmds.filter(c => c.op == 5 && c.x < 48)
    assert_eq(ink.length(), 1)
    let run = ink[0]
    let i = run.text_offset.reinterpret_as_int()
    let n = run.text_len.reinterpret_as_int()
    assert_eq(@utf8.decode(dl.text_pool[i:i+n]), marker)
    assert_eq(run.rgba, 0x306193ffU)
    assert_eq(run.font_size, 16.0)
    assert_false(dl.cmds.any(c => c.x < 48 && c.op is (1 | 2) &&
      (c.rgba == 0x984639ffU || c.rgba == 0xffd264ffU)))
  }
}

///|
test "ordered list markers follow the element attributes and list boundaries" {
  let page = LiveDomLayout::new(480, 500)
  let advanced =
    #|<ol start="98"><li></li><li></li><li></li><li value="-5"></li><li></li></ol>
    #|<ol reversed><li></li><li></li><li value="21"></li><li></li></ol>
    #|<ol reversed start="0"><li></li><li></li></ol>
  let changed =
    #|<ol><li></li><li></li></ol><ol start="  +4"><li></li><li value="0"></li></ol>
  let css = ["body{margin:0}ol{margin:0;padding-left:90px}li{height:32px;font:16px/32px Arial}"]
  for (html, expected) in [
    (advanced, ["98.","99.","100.","-5.","-4.","4.","3.","21.","20.","0.","-1."]),
    (changed, ["1.","2.","4.","0."]),
    (advanced, ["98.","99.","100.","-5.","-4.","4.","3.","21.","20.","0.","-1."]),
  ] {
    page.set_document(html, css~)
    let dl = page.ensure_layout()
    let labels = dl.cmds.filter(c => c.op == 5).map(c => {
      let i = c.text_offset.reinterpret_as_int()
      let n = c.text_len.reinterpret_as_int()
      @utf8.decode(dl.text_pool[i:i+n])
    })
    assert_eq(labels, expected)
  }
}

///|
test "decimal markers reserve the shaped advance and a trailing space on scroll" {
  if @linux_text.require_grayscale_raster() is Err(_) { return }
  let page = LiveDomLayout::new(280, 200)
  page.set_document(
    "<main data-crater-domid='91'><ol start='9999'><li></li><li></li><li></li></ol></main>",
    css=[
      "body{margin:0}main{height:64px;overflow-y:auto;scrollbar-width:none}ol{margin:0;padding:0 0 0 100px}li{height:32px;font:16px/32px Arial}",
    ],
  )
  for y in [0.0,32.0,0.0] {
    page.request_scroll(91,0,y)
    let dl = page.ensure_layout()
    let runs = dl.cmds.filter(c => c.op == 5)
    assert_eq(runs.length(),3)
    for i, marker in ["9999.", "10000.", "10001."] {
      let text = @utf8.encode(marker + " ")
      let face = @utf8.encode(web_family("Arial", marker))
      let width = web_measure(text, text.length(), face, face.length(), 16, 400, -1, 0, 0)
      assert_true(width > 32)
      assert_true((runs[i].x + width - 100).abs() < 0.02)
    }
  }
  assert_eq(page.reflow_count(),1)
}

///|
test "ordered list HTML numbers accept signed decimal prefixes and reject missing or out of range digits" {
  for (s, n) in [
    (" \t\r\n\u{c}+0009tail", 9),
    ("-002.7", -2),
    ("-2147483648", -2147483648),
    ("2147483647", 2147483647),
    ("1_000", 1),
    ("0x10", 0),
  ] {
    assert_eq(list_integer(Some(s)), Some(n))
  }
  for s in ["", " \t", " + 1", "--4", "\u{a0}1", "2147483648", "-2147483649"] {
    assert_eq(list_integer(Some(s)), None)
  }
  assert_eq(list_integer(None), None)
}

///|
test "reversed counters skip absent boxes and resume after nested lists" {
  let page = LiveDomLayout::new(480, 500)
  let html =
    #|<ol reversed>
    #| <li></li><li style="display:none" value="17"></li>
    #| <li><ol start="8"><li></li><li></li></ol></li>
    #| <li></li>
    #|</ol>
  page.set_document(html, css=[
    "body{margin:0}ol{margin:0;padding-left:52px}li{min-height:24px;font:16px/24px Arial}",
  ])
  let dl = page.ensure_layout()
  let markers = dl.cmds.filter(c => c.op == 5)
  let outer = []
  let inner = []
  for c in markers {
    let i = c.text_offset.reinterpret_as_int()
    let n = c.text_len.reinterpret_as_int()
    let label = @utf8.decode(dl.text_pool[i:i+n])
    if c.x < 52 { outer.push(label) } else { inner.push(label) }
  }
  assert_eq(outer, ["3.", "2.", "1."])
  assert_eq(inner, ["8.", "9."])
}

///|
test "descendant rules keep positioned anonymous inline boxes while scrolling" {
  let page = LiveDomLayout::new(400, 230)
  let html =
    #|<main data-crater-domid="910"><div class="card"><span data-crater-domid="911"></span><strong>Apply</strong></div></main>
  let css =
    #|body{margin:0}
    #|main{width:220px;height:90px;overflow:auto;scrollbar-width:none}
    #|.card{position:relative;width:180px;height:140px}
    #|.card > span{position:absolute;left:12px;top:70px;width:50px;height:40px;background:#bbd5f0}
    #|.card > strong{position:absolute;left:80px;top:70px}
  page.set_document(html, css=[css])
  page.ensure_geometry()
  guard page.committed_bounds(911) is Some(marker) else { fail("no marker") }
  assert_eq((marker.x, marker.y, marker.width, marker.height), (12.0, 70.0, 50.0, 40.0))
  for y in [70.0, 20.0, 70.0] {
    let dl = page.ensure_layout()
    let fill = dl.cmds.filter(c => c.op == 1 && c.rgba == 0xbbd5f0ffU)
    assert_eq(fill.map(c => (c.x, c.y, c.w, c.h)), [(12.0, y, 50.0, 40.0)])
    assert_eq(page.committed_bounds(911).map(b => b.y), Some(y))
    assert_eq(page.wheel(50, 45, 0, if y > 20 { 50 } else { -50 }), Some(910))
  }
}

///|
test "scoped display values preserve plain inline tags without inventing attributes" {
  let page = LiveDomLayout::new(340, 170)
  let css =
    #|body{margin:0}
    #|section > i{display:block;width:54px;height:24px;background:#304560}
    #|section > i[style]{background:#ff0000}
    #|section.off > i{display:none}
    #|section > em{display:inline-block;width:58px;height:18px;background:#234567}
  for hide in [false,true,false] {
    let state = if hide { "off" } else { "" }
    let html = "<section class='" + state + "'><i></i><em></em></section>"
    page.set_document(html, css=[css])
    let dl = page.ensure_layout()
    assert_false(dl.cmds.any(c => c.op == 1 && c.rgba == 0xff0000ffU))
    let bars = dl.cmds.filter(c => c.op == 1 && c.rgba == 0x304560ffU)
    assert_eq(bars.map(c => (c.w,c.h)), if hide { [] } else { [(54.0,24.0)] })
    let icon = dl.cmds.filter(c => c.op == 1 && c.rgba == 0x234567ffU)
    assert_eq(icon.map(c => (c.w,c.h)), [(58.0,18.0)])
  }
}

///|
test "descendant display none suppresses text without changing a local display override" {
  let page = LiveDomLayout::new(320, 150)
  let sheet = "main span{display:none}main i{display:block;width:55px;height:24px;background:#112244}"
  let html = "<main><span>omit</span><span style='display:block'>Hello</span><i style='display:none'></i></main>"
  page.set_document(html, css=[sheet])
  let dl = page.ensure_layout()
  assert_eq(dl.cmds.filter(c => c.op == 5).map(c => c.text_len), [5U])
  assert_false(dl.cmds.any(c => c.op == 1 && c.rgba == 0x112244ffU))
}
///|
test "overlapping paint fades once against an opaque parent during scroll" {
  let page = LiveDomLayout::new(310, 200)
  let html =
    #|<main data-crater-domid="920"><div class="block"><span id="bar"></span><strong>Apply</strong></div></main>
  let sheet =
    #|body{margin:0;background:white}
    #|main{width:220px;height:70px;overflow:auto;scrollbar-width:none}
    #|.block{position:relative;width:185px;height:120px;background:#102030;opacity:.4}
    #|#bar{position:absolute;top:30px;left:12px;width:50px;height:40px;background:#bbd5f0}
    #|strong{position:absolute;top:30px;left:80px;color:white;line-height:40px}
  page.set_document(html, css=[sheet])
  for top in [30.0, 10.0, 30.0] {
    let dl = page.ensure_layout()
    guard dl.bounding_rect_by_id("bar") is Some(box) else { fail("missing bar") }
    assert_eq((box.x, box.y, box.width, box.height), (12.0, top, 50.0, 40.0))
    assert_true(dl.cmds.any(c => c.op == 1 && c.rgba == 0x10203066U))
    assert_true(dl.cmds.any(c => c.op == 1 && c.w == 50.0 && c.rgba == 0xe4eef9ffU))
    assert_eq(dl.cmds.filter(c => c.op == 5).map(c => c.rgba), [0xffffffffU])
    assert_eq(page.wheel(45, 47, 0, if top == 30 {20} else {-20}), Some(920))
  }
}

///|
test "partial opacity on text retains its source alpha over a colored canvas" {
  let html =
    #|<section><div><strong>Label</strong></div></section>
  let css =
    #|body{margin:0;background:#204060}
    #|section{padding:24px}
    #|div{width:160px;height:54px;background:#f0def0;opacity:.5}
    #|strong{line-height:38px;color:rgba(224,64,160,.5)}
  let dl = render_html_to_display_list(html, [css], 248, 142)
  guard dl.cmds.filter(c => c.op == 5) is [text] else { fail("label") }
  assert_eq(text.rgba, 0x80408080U)
}

///|
test "a patterned backdrop cannot be treated as a solid background" {
  let html =
    #|<main><i></i><div><strong>Apply</strong></div></main>
  let sheet =
    #|body{margin:0;background:white}
    #|main{position:relative;width:240px;height:80px}
    #|i{position:absolute;left:0;top:0;width:84px;height:80px;background:#55aa11}
    #|div{position:absolute;left:24px;top:12px;width:165px;height:60px;background:#123456;opacity:.4}
    #|strong{color:white}
  let dl = render_html_to_display_list(html,[sheet],340,200)
  assert_eq(dl.cmds.filter(c => c.op == 5).map(c => c.rgba), [0xffffff66U])
}

///|
test "text in a tall line above a fading tile does not tint its descendants" {
  let html =
    #|<div style="top:20px"><strong>Title</strong></div><div style="top:114px;opacity:.4"><strong>Next</strong></div>
  let sheet =
    #|body{margin:0;background:white;font:16px/32px Arial}
    #|div{position:absolute;left:24px;width:166px;height:64px;color:white;background:#102030;line-height:64px;border-radius:10px}
    #|strong{position:absolute;left:64px;top:0}
  let dl = render_html_to_display_list(html, [sheet], 340, 272)
  assert_eq(dl.cmds.filter(c => c.op == 5).map(c => c.rgba), [
    0xffffffffU, 0xffffffffU,
  ])
}

///|
test "early class pruning keeps late attributes and alternatives in source order" {
  let root = @html.parse_document("<main class='shown'><p class='row'></p></main>").root
  let css =
    #|.gone{position:sticky}.gone .row{height:1px}.row.gone{height:2px}
    #|[data-emoon-scrollbar]{width:6px}.shown .row{height:3px}
    #|:not(.gone){height:4px}:is(.gone,.row){height:5px}
    #|@media (min-width:180px){.shown .row{height:6px}}
  let sheet = @css.parse_stylesheet(css)
  let original = @css.IndexedStylesheet::new(sheet)
  let indexes = [original]
  let sources = [sheet]
  narrow_style_candidates(root, indexes, sources~, classes_only=true)
  assert_eq(sheet.rules.length(), 8)
  assert_eq(sources[0].rules.length(), 5)
  assert_true(physical_equal(sources[0], indexes[0].stylesheet))
  for i, rule in sources[0].rules {
    assert_true(physical_equal(sheet.rules[i + 3], rule))
  }
  let first = indexes[0]
  narrow_style_candidates(root, indexes, sources~, classes_only=true)
  assert_true(physical_equal(first, indexes[0]))
  narrow_style_candidates(root, indexes, sources~)
  assert_eq(sources[0].rules.length(), 4)
  assert_eq(first.stylesheet.rules.length(), 5)
  assert_eq(original.stylesheet.rules.length(), 8)
}

///|
test "class changes restore scrollbars and media rules from the same external sheet" {
  let page = LiveDomLayout::new(320, 160)
  let css = [
    "body{margin:0}main{width:200px;height:100px;overflow:auto;box-sizing:border-box}" +
    ".deck::-webkit-scrollbar{width:12px;height:8px}.deck #item{width:260px;height:96px}" +
    ".list::-webkit-scrollbar{width:7px;height:9px}.list #item{width:120px;height:140px}" +
    "@media(min-width:400px){.list #item{height:165px}}",
  ]
  let mut original = None
  for (name, width, client, max_x, max_y) in [
    ("deck", 320.0, 188.0, 72.0, 4.0), ("list", 320.0, 193.0, 0.0, 40.0),
    ("list", 440.0, 193.0, 0.0, 65.0), ("deck", 320.0, 188.0, 72.0, 4.0),
  ] {
    page.set_viewport(width, 160)
    page.set_document(
      "<main class='\{name}' data-crater-domid='7'><div id='item'></div></main>",
      css~,
    )
    ignore(page.ensure_layout())
    let bundle = page.sheets.unwrap().bundle.stylesheets
    if original is Some(first) && width == 320 && name == "list" {
      assert_true(physical_equal(first, bundle))
    }
    original = Some(bundle)
    guard page.scroll.ports.get(7) is Some(port) else { fail("missing port") }
    assert_eq(port.rect.width, client)
    assert_eq(port.max_x, max_x)
    assert_eq(port.max_y, max_y)
    assert_eq(page.wheel(45, 50, 0, 120), Some(7))
    assert_eq(scrolled_box(page, "item").y, -max_y)
    page.reset_scroll()
  }
}

///|
test "a reused relative selector reads new descendants and later siblings" {
  let page = LiveDomLayout::new(420, 270)
  let css = [
    "section{width:110px;height:24px}section:has(.tag,[data-notice]){height:44px}",
    "section:has(~[data-alert],~[data-row]>*){width:220px}aside:has(.tag,[data-notice]){height:10px}",
  ]
  fn show(content : String, sibling : String) -> (Double, Double) raise {
    page.set_document(
      "<section id='box'>\{content}</section>\{sibling}",
      css=css.copy(),
    )
    let b = scrolled_box(page, "box")
    (b.width, b.height)
  }
  assert_eq(show("<p><i class='tag'></i></p>", "<aside data-row><i></i></aside>"), (220.0, 44.0))
  let first = page.sheets.unwrap().has_probes
  assert_eq(first.length(), 2)
  assert_eq(show("<p></p>", "<aside data-row>text</aside>"), (110.0, 24.0))
  assert_eq(show("<i data-notice></i>", "<aside></aside>"), (110.0, 44.0))
  assert_eq(show("", "<aside data-alert></aside>"), (220.0, 24.0))
  assert_true(physical_equal(first, page.sheets.unwrap().has_probes))
}

///|
test "identical marker names do not alias different relative selectors" {
  let page = LiveDomLayout::new(420, 270)
  let html = "<main id='box'><span class='active'></span></main>"
  fn show(name : String) -> Double raise {
    let css = ["main{height:12px}main:has(.\{name}){height:56px}"]
    page.set_document(html, css~)
    scrolled_box(page, "box").height
  }
  assert_eq(show("active"), 56.0)
  let first = page.sheets.unwrap()
  assert_eq(show("inactive"), 12.0)
  let second = page.sheets.unwrap()
  assert_eq(first.rewritten, second.rewritten)
  assert_true(physical_equal(first.bundle.stylesheets, second.bundle.stylesheets))
  assert_false(physical_equal(first.has_probes, second.has_probes))
  assert_eq(show("active"), 56.0)
  page.set_document(html, css=["main{height:9px}"])
  assert_eq(scrolled_box(page, "box").height, 9.0)
  assert_true(page.sheets.unwrap().has_probes.is_empty())
}

///|
test "a reused has predicate clamps the old scroll offset when content shrinks" {
  let page = LiveDomLayout::new(320, 200)
  let css = [
    "body{margin:0}main{width:180px;height:70px;overflow:auto;scrollbar-width:none}" +
    "section{height:90px}section:has(.expanded){height:170px}i{display:block;height:5px}",
  ]
  fn load(name : String) -> Double raise {
    page.set_document(
      "<main data-crater-domid='6'><section id='part'><i class='\{name}'></i></section></main>",
      css~,
    )
    ignore(page.ensure_layout())
    guard page.scroll.ports.get(6) is Some(p) else { fail("no scroll port") }
    p.max_y
  }
  assert_eq(load("expanded"), 100.0)
  let probes = page.sheets.unwrap().has_probes
  assert_eq(page.wheel(30, 30, 0, 120), Some(6))
  assert_eq(scrolled_box(page, "part").y, -100.0)
  assert_eq(load("folded"), 20.0)
  assert_eq(scrolled_box(page, "part").y, -20.0)
  assert_eq(load("expanded"), 100.0)
  assert_eq(scrolled_box(page, "part").y, -20.0)
  assert_true(physical_equal(probes, page.sheets.unwrap().has_probes))
  page.reset_scroll()
  assert_eq(load("folded"), 20.0)
  assert_eq(scrolled_box(page, "part").y, 0.0)
  assert_false(physical_equal(probes, page.sheets.unwrap().has_probes))
}

///|
test "direct children and adjacent elements control a scrolling section" {
  let page = LiveDomLayout::new(320, 220)
  let css = [
    "body{margin:0}main{width:180px;height:70px;overflow:auto;scrollbar-width:none}" +
    "section{width:80px;height:88px}section:has(> .expanded){height:170px}" +
    "section:has(+ [data-alert]){width:121px}aside{display:none}",
  ]
  fn show(inner : String, next : String) -> (Double, Double, Double) raise {
    page.set_document(
      "<main data-crater-domid='6'><section id='part'>\{inner}</section> \n<!--gap-->\{next}</main>",
      css~,
    )
    let box = scrolled_box(page, "part")
    guard page.scroll.ports.get(6) is Some(port) else { fail("missing port") }
    (box.width, box.height, port.max_y)
  }
  let marker = "<i class='expanded'></i>"
  let alert = "<aside data-alert></aside>"
  assert_eq(show(marker, alert), (121.0, 170.0, 100.0))
  assert_eq(page.wheel(35, 30, 0, 120), Some(6))
  assert_eq(scrolled_box(page, "part").y, -100.0)
  assert_eq(show("<div>\{marker}</div>", "<aside></aside>\{alert}"), (80.0, 88.0, 18.0))
  assert_eq(scrolled_box(page, "part").y, -18.0)
  assert_eq(show(marker, ""), (80.0, 170.0, 100.0))
  assert_eq(show("", alert), (121.0, 88.0, 18.0))
}

///|
test "mixed relative selectors distinguish children, descendants and following siblings" {
  let page = LiveDomLayout::new(320, 220)
  let css = [
    "section{height:12px}section:has(> .a, + .b, .c, ~ [data-slot] > *){height:55px}",
  ]
  fn show(content : String, following : String) -> Double raise {
    page.set_document("<section id='row'>\{content}</section>\{following}", css~)
    scrolled_box(page, "row").height
  }
  assert_eq(show("<i class='a'></i>", ""), 55.0)
  assert_eq(show("", "<p class='b'></p>"), 55.0)
  assert_eq(show("<div><i class='c'></i></div>", ""), 55.0)
  assert_eq(show("", "<p></p><b data-slot><i></i></b>"), 55.0)
  assert_eq(show("<div><i class='a'></i></div>", "<p></p><p class='b'></p>"), 12.0)
  assert_eq(show("", "<b data-slot>text</b>"), 12.0)
  assert_eq(show("", ""), 12.0)
}

///|
test "relative selector alternatives stay local and unsupported branches stay intact" {
  let css = [
    "main:has(> .active,+ [data-ready]){width:80px}",
    "section:has(> .active,+ [data-ready]){height:50px}",
    "section:has(> .active,+ .next .nested){height:70px}",
    "section:has(> .active,>){height:80px}",
    "section:has(+ .next > .nested){height:90px}",
  ]
  let (rewritten, probes) = prepare_descendant_lists(css)
  assert_eq(probes.length(), 1)
  assert_eq(rewritten[0], "main[data-emoon-has-0]{width:80px}")
  assert_eq(rewritten[1], "section[data-emoon-has-0]{height:50px}")
  for i in 2..<5 { assert_eq(rewritten[i], css[i]) }
  let page = LiveDomLayout::new(400, 200)
  let doc =
    #|<main id="outer"><section id="left"></section>
    #|  <section id="middle"></section><section id="right" data-ready></section></main>
    #|<main id="other"><section id="only"><span class="active"></span></section></main>
  page.set_document(doc, css=[
    "main{width:150px}section{height:12px}", css[0], css[1],
  ])
  assert_eq(scrolled_box(page, "middle").height, 50.0)
  for id in ["left", "right"] {
    assert_eq(scrolled_box(page, id).height, 12.0)
  }
  assert_eq(scrolled_box(page, "only").height, 50.0)
  for id in ["outer", "other"] {
    assert_eq(scrolled_box(page, id).width, 150.0)
  }
}

///|
test "relative alternatives exclude only required names in the current document" {
  let root = @html.parse_document(
    "<main class='on'><span data-count='1'></span><i class='live'></i></main>",
  ).root
  let names = SelectorNames::new(root)
  fn possible(args : String) -> Bool raise {
    guard RelativeProbe::parse(args, "data-match") is Some(probe) else {
      fail("invalid relative selector: \{args}")
    }
    probe.possible(names)
  }
  assert_false(possible(".off, > .on[missing], + [absent], ~ .lost > *"))
  assert_true(possible(".on, > .off"))
  assert_true(possible(".off, > [data-count]"))
  assert_true(possible(".off, + .live"))
  assert_true(possible(".off, ~ [data-count] > *"))
  // The cheap name check cannot rule out mismatched values or names
  // that appear on different elements. Leave those to the matcher.
  assert_true(possible(".on[data-count=two]"))
  assert_true(RelativeProbe::parse("[data-count=2]", "data-match") is None)
  assert_true(possible(".live:not([data-emoon-css-empty])"))
  assert_false(possible("[data-count][missing]"))
}

///|
test "absent relative tests clear colliding markers and reactivate on a DOM change" {
  let page = LiveDomLayout::new(320, 200)
  let css = [
    "main{width:90px;height:24px}" +
    "main:has(> .open, + [data-next], [data-size=big]){width:130px}" +
    "main:has(~ .after > *){height:60px}",
  ]
  fn load(inner : String, tail : String, attrs : String) -> (Double, Double) raise {
    page.set_document(
      "<main id='panel' \{attrs}>\{inner}</main><!--gap-->\{tail}",
      css~,
    )
    let box = scrolled_box(page, "panel")
    (box.width, box.height)
  }
  assert_eq(load("", "", ""), (90.0, 24.0))
  let parsed = page.sheets.unwrap().has_probes
  assert_eq(parsed.length(), 2)
  assert_eq(load("", "", "data-emoon-has-0 data-emoon-has-1"), (90.0, 24.0))
  assert_eq(load("<i class='open'></i>", "", ""), (130.0, 24.0))
  assert_eq(load("<b data-size='small'></b>", "", ""), (90.0, 24.0))
  let next = "<aside data-next></aside><div class='after'><i></i></div>"
  assert_eq(load("", next, ""), (130.0, 60.0))
  assert_eq(load("<b><i data-size='big'></i></b>", "", ""), (130.0, 24.0))
  assert_eq(load("", "", ""), (90.0, 24.0))
  assert_true(physical_equal(parsed, page.sheets.unwrap().has_probes))
}

///|
test "unrelated quads do not separate a fading label from its backdrop" {
  let marks = StringBuilder()
  for i in 0..<640 {
    marks.write_string("<i style='left:\{i % 4}px;top:\{i / 4}px'></i>")
  }
  let dots = marks.to_string()
  let page = LiveDomLayout::new(320, 210)
  let css =
    #|body { margin:0; background:white }
    #|i { position:absolute; width:1px; height:1px; background:#123456 }
    #|button { position:absolute; left:50px; top:26px; width:114px; height:36px;
    #|  border:0; border-radius:7px; background:#102030; color:white; opacity:.4 }
    #|.strip { position:absolute; left:70px; top:12px; width:48px; height:60px; background:#37c288 }
  for (under, expected) in [
    ("", 0xffffffffU),
    ("<div class='strip'></div>", 0xffffff66U),
    ("", 0xffffffffU),
  ] {
    page.set_document(
      under + dots + "<button>Apply</button>", css=[css],
    )
    let dl = page.ensure_layout()
    assert_true(dl.cmds.length() > 640)
    guard dl.cmds.filter(c => c.op == 5) is [label] else { fail("label") }
    assert_eq(label.rgba, expected)
  }
}

///|
test "a long painted list preserves partially transparent ink on a colored canvas" {
  let marks = StringBuilder()
  for _ in 0..<544 {
    marks.write_string("<i></i>")
  }
  let css =
    #|body { margin:0; background:#204060 }
    #|i { position:absolute; left:20px; top:10px; width:1px; height:2px; background:#458 }
    #|div { position:absolute; left:40px; top:26px; width:160px; height:54px;
    #|  background:#f0def0; opacity:.5 }
    #|strong { line-height:38px; color:rgba(224,64,160,.5) }
  let dl = render_html_to_display_list(
    marks.to_string() + "<div><strong>Label</strong></div>", [css], 248, 142,
  )
  guard dl.cmds.filter(c => c.op == 5) is [text] else { fail("label") }
  assert_eq(text.rgba, 0x80408080U)
}

///|
test "backdrop runs keep clip boundaries and a single overlapping primitive" {
  let canvas : LayoutBox = {
    id: "base", tag: "main", x: 0, y: 0, width: 220, height: 160,
  }
  let fill = { ..clip_cmd(canvas, 1), rgba: 0xffffffffU }
  let small = { ..fill, w: 3, h: 3, rgba: 0x00aa00ffU }
  for mode in ["clear", "paint", "clip"] {
    let cmds = [fill]
    if mode == "clip" {
      // A full-size child outside its closed parent clip cannot serve
      // as proof of a constant backdrop under the later label.
      cmds.push({ ..small, op: 3 })
      cmds.push({ ..fill, rgba: 0x3366aaffU })
      cmds.push({ ..small, op: 4 })
    }
    for i in 0..<768 {
      if mode == "paint" && i == 92 {
        cmds.push({ ..small, x: 78, y: 72 })
      } else {
        cmds.push(small)
      }
    }
    let index : BackdropIndex = { runs: Map([]) }
    for y in [62.0, 106.0] {
      let start = cmds.length()
      cmds.push({ ..fill, x: 40, y, w: 130, h: 32, rgba: 0x10203066U })
      cmds.push({ ..fill, x: 70, y: y + 5, w: 50, h: 18, op: 5, font_size: 14, rgba: 0xffffff66U })
      flatten_opacity(cmds, start, canvas, 0.4, index)
      let blocked = mode == "clip" || (mode == "paint" && y == 62.0)
      assert_eq(cmds[start + 1].rgba, if blocked { 0xffffff66U } else { 0xffffffffU })
    }
  }
}

///|
test "baseline leading is not counted again below a single line of ink" {
  let family = web_family("Arial", "Sample")
  guard ink_measure("Sample", family, 22, 700) is Some(m) else {
    fail("missing test font")
  }
  let baseline = (m.baseline + 0.5).floor()
  let (x, y, w, h) = text_ink(3.25, 20, 140, 52, 52, family, "Sample", 22, 700, baseline=baseline + 12)
  assert_eq((x, y, w), (3.25, 32.0, 140.0))
  assert_true(h >= m.logical_height + 1.0)
  assert_true(y + h <= 72)
  // A line that is too small must retain the entire measured run.
  let (_, y, _, h) = text_ink(3.25, 20, 140, 10, 10, family, "Sample", 22, 700, baseline=baseline - 5)
  assert_eq(y, 15.0)
  assert_true(h >= m.logical_height + 1.0)
}

///|
test "centered controls with generous line height stay inside their opaque backing" {
  let css =
    #|body { margin:0; background:#243 }
    #|section { position:absolute; left:28px; top:32px; width:166px; height:64px; background:white }
    #|div, button { position:absolute; left:12px; top:12px; box-sizing:border-box; width:142px; height:40px;
    #|  display:block; appearance:none; padding:0; border:0; border-radius:7px; text-align:center;
    #|  font:bold 22px/40px Arial; color:white; background:#102030; opacity:.4 }
  for tag in ["button", "div"] {
    for text in ["Apply", "<span>Apply</span>"] {
      let html = "<section><\{tag}>\{text}</\{tag}></section>"
      let dl = render_html_to_display_list(html, [css], 300, 128)
      guard dl.cmds.filter(c => c.op == 5) is [label] else { fail("label") }
      assert_eq(label.rgba, 0xffffffffU)
      let (_, _, _, bottom) = paint_extent(label)
      assert_true(bottom <= 96)
    }
  }
}

///|
test "viewport growth can temporarily clamp a vertical reading position" {
  let page = LiveDomLayout::new(320, 200)
  page.set_document("<main id='page'></main>", css=[
    "body{margin:0}main{width:480px;height:420px}",
  ])
  page.request_scroll(-1, 138, 204)
  page.ensure_geometry()
  assert_eq((page.scroll_x, page.scroll_y), (138.0, 204.0))
  page.set_viewport(400, 260)
  page.ensure_geometry()
  assert_eq((page.scroll_x, page.scroll_y), (80.0, 160.0))
  page.set_viewport(320, 200)
  assert_eq(scrolled_box(page, "page").y, -204.0)
  assert_eq(page.committed_scroll(-1), Some((480.0, 420.0, 80.0, 204.0)))
  // Starting at the end is not enough to follow it on further shrink.
  page.request_scroll(-1, 80, 999)
  page.ensure_geometry()
  page.set_viewport(320, 160)
  page.ensure_geometry()
  assert_eq(page.scroll_y, 220.0)
}

///|
test "a resize callback can measure and publish a clamped page without losing its position" {
  let live = LiveDomLayout::new(320, 200)
  let scratch = LiveDomLayout::new(320, 260)
  let html = "<main id='page'></main>"
  let css = ["body{margin:0}main{width:480px;height:420px}"]
  live.set_document(html, css~)
  scratch.set_document(html, css~)
  live.request_scroll(-1, 98, 220)
  live.ensure_geometry()
  live.set_viewport(320, 260)
  scratch.copy_scroll_from(live)
  scratch.ensure_geometry()
  assert_eq(scratch.scroll_y, 160.0)
  assert_eq(live.scroll_y, 220.0)
  // The DOM reports the private result back in its next snapshot.
  live.request_scroll(-1, scratch.scroll_x, scratch.scroll_y)
  live.ensure_geometry()
  assert_eq(live.scroll_y, 160.0)
  live.set_viewport(320, 200)
  scratch.set_viewport(320, 200)
  scratch.copy_scroll_from(live)
  scratch.ensure_geometry()
  assert_eq(scratch.scroll_y, 220.0)
  assert_eq(live.scroll_y, 160.0)
  live.ensure_geometry()
  assert_eq(live.scroll_y, 220.0)
}

///|
test "a new page position or a different scroll extent cancels viewport restoration" {
  let html = "<main id='page'></main>"
  for mode in 0..<6 {
    let page = LiveDomLayout::new(320, 200)
    page.set_document(html, css=["body{margin:0}main{height:420px}"])
    page.request_scroll(-1, 0, 204)
    page.ensure_geometry()
    page.set_viewport(320, 260)
    page.ensure_geometry()
    assert_eq(page.scroll_y, 160.0)
    let expected = match mode {
      0 => {
        page.request_scroll(-1, 0, 120)
        120.0
      }
      1 => {
        assert_eq(page.wheel(40, 40, 0, -30), Some(-1))
        130.0
      }
      2 => {
        page.set_document(html, css=["body{margin:0}main{height:450px}"])
        160.0
      }
      3 => {
        page.set_viewport(320, 420)
        0.0
      }
      4 => {
        page.reset_scroll()
        0.0
      }
      _ => {
        page.set_scroll(0, 92)
        92.0
      }
    }
    page.ensure_geometry()
    page.set_viewport(320, 200)
    page.ensure_geometry()
    assert_eq(page.scroll_y, expected)
  }
}

///|
fn clamped_page(
  css : String,
  body? : String = "",
) -> LiveDomLayout {
  let page = LiveDomLayout::new(320, 200)
  page.set_document(
    "<html><body \{body}><main id='page'></main></body></html>",
    css=["body{margin:0}main{width:480px;height:420px}" + css],
  )
  page.request_scroll(-1, 138, 204)
  page.ensure_geometry()
  page.set_viewport(400, 260)
  page.ensure_geometry()
  page
}

///|
test "horizontal motion cancels pending vertical restoration but a clamped write does not" {
  for x in [25.0, 80.0, 999.0] {
    let page = clamped_page("")
    assert_eq((page.scroll_x, page.scroll_y), (80.0, 160.0))
    page.request_scroll(-1, x, 160)
    page.ensure_geometry()
    page.set_viewport(320, 200)
    page.ensure_geometry()
    let expected = if x == 25 { (25.0, 160.0) } else { (80.0, 204.0) }
    assert_eq((page.scroll_x, page.scroll_y), expected)
  }
}

///|
test "a changed overflowing width invalidates a saved page position" {
  for width in [450, 580] {
    let page = clamped_page("")
    page.set_document(
      "<html><body><main id='page'></main></body></html>",
      css=["body{margin:0}main{width:\{width}px;height:420px}"],
    )
    page.ensure_geometry()
    page.set_viewport(320, 200)
    page.ensure_geometry()
    assert_eq(page.scroll_y, 160.0)
  }
}

///|
test "a body with overflow anchoring disabled keeps the clamped viewport position" {
  for page in [
    clamped_page("body { overflow-anchor:none }"),
    clamped_page(":root { --pos: none } body { overflow-anchor:var(--pos) }"),
    clamped_page("", body="style='overflow-anchor:none'"),
  ] {
    assert_eq(page.scroll_y, 160.0)
    page.set_viewport(320, 200)
    page.ensure_geometry()
    assert_eq(page.scroll_y, 160.0)
  }
}

///|
test "resizing in steps recovers only the applied position when anchoring is enabled" {
  for rule in ["", "main { overflow-anchor:none }", "body { overflow-anchor:none; overflow-anchor:auto }"] {
    let page = clamped_page(rule)
    page.set_viewport(320, 240)
    page.ensure_geometry()
    assert_eq((page.scroll_x, page.scroll_y), (80.0, 180.0))
    page.set_viewport(320, 200)
    page.ensure_geometry()
    assert_eq(page.scroll_y, 204.0)
  }
}

///|
fn page_after_resize(extra : String, html? : String = "") -> Double raise {
  let page = LiveDomLayout::new(520, 340)
  page.set_document(
    "<html \{html}><body><main><i id='mark'></i></main></body></html>",
    css=[
      "body{margin:0}main{width:730px;height:570px}" +
      "i{display:block;position:absolute;left:288px;top:290px;width:54px;height:4px}" + extra,
    ],
  )
  page.request_scroll(-1, 200, 224)
  page.ensure_geometry()
  assert_eq((page.scroll_x, page.scroll_y), (200.0, 224.0))
  page.set_viewport(660, 400)
  page.ensure_geometry()
  assert_eq((page.scroll_x, page.scroll_y), (70.0, 170.0))
  page.set_viewport(520, 340)
  page.ensure_geometry()
  assert_eq(page.scroll_x, 70.0)
  page.scroll_y
}

///|
test "a root opt-out excludes ordinary flow without disabling a viewport-positioned anchor" {
  let off = "html{overflow-anchor:none}"
  assert_eq(page_after_resize(off + "i{position:static}"), 170.0)
  assert_eq(page_after_resize(off + "i{display:none}"), 170.0)
  assert_eq(page_after_resize(off + "i{position:fixed}"), 170.0)
  assert_eq(page_after_resize(off + "i{overflow-anchor:none}"), 170.0)
  assert_eq(page_after_resize("i{position:static}", html="style='overflow-anchor:none'"), 170.0)
  assert_eq(page_after_resize(off), 224.0)
  assert_eq(page_after_resize(off + "i{visibility:hidden}"), 224.0)
  assert_eq(page_after_resize(off + "main{overflow-anchor:none}"), 224.0)
  assert_eq(page_after_resize(off + "body{overflow-anchor:none}"), 170.0)
}

///|
test "a containing block separates an absolute child from viewport anchoring" {
  let off = "html{overflow-anchor:none}"
  for rule in [
    "main{position:relative}", "body{position:relative}",
    "main{transform:translate(0,0)}",
  ] {
    assert_eq(page_after_resize(off + rule), 170.0)
  }
  assert_eq(page_after_resize(off + "main{overflow:hidden}"), 224.0)
}

///|
test "the original viewport must overlap a nonempty anchor before either offset clamps" {
  let off = "html{overflow-anchor:none}"
  for rule in ["top:212px", "top:564px", "left:100px", "height:0"] {
    assert_eq(page_after_resize(off + "i{\{rule}}"), 170.0)
  }
  for rule in ["top:223px", "top:563px", "left:158px"] {
    assert_eq(page_after_resize(off + "i{\{rule}}"), 224.0)
  }
}

///|
test "scroll limits subtract the separately rounded client and content sizes" {
  let page = LiveDomLayout::new(400, 360)
  let html =
    #|<section data-crater-domid="31"><div data-crater-domid="32"></div></section>
  for (client, extent, inset, expected) in [
    (80.25, 200.5, 0.0, 121.0),
    (80.5, 200.25, 0.0, 119.0),
    (80.75, 200.75, 0.0, 120.0),
    (80.0, 200.25, 0.25, 120.0),
    (80.25, 200.75, 0.25, 120.0),
    (80.5, 200.0, 0.5, 119.0),
  ] {
    let style =
      "body{margin:0}section{position:absolute;left:.25px;top:.75px;border:1px solid;" +
      "overflow:auto;scrollbar-width:none;width:\{client}px;height:\{client}px;padding:\{inset}px}" +
      "div{width:\{extent}px;height:\{extent}px}"
    page.set_document(html, css=[style])
    page.request_scroll(31, 900, 900)
    page.ensure_geometry()
    guard page.committed_geometry(31) is Some(box) else { fail("scroller") }
    guard page.committed_bounds(32) is Some(child) else { fail("content") }
    guard page.committed_scroll(31) is Some((w, h, x, y)) else { fail("scroll") }
    assert_eq((x, y), (expected, expected))
    assert_eq((w + 0.5).floor(), (extent + inset * 2 + 0.5).floor())
    assert_eq((h + 0.5).floor(), (extent + inset * 2 + 0.5).floor())
    assert_eq((child.x, child.y), (1.25 + inset - expected, 1.75 + inset - expected))
    assert_eq((box.client_width, box.client_height), (client + inset * 2, client + inset * 2))
    assert_eq((child.width, child.height), (extent, extent))
  }
}

///|
test "a fraction crossing the half pixel reserves a gutter and moves one pixel" {
  let page = LiveDomLayout::new(300, 200)
  let html =
    #|<section data-crater-domid="40"><div></div></section>
  for horizontal in [true, false] {
    for (client, content, limit) in [(80.375, 80.5, 1.0), (80.5, 81.0, 0.0), (80.0, 80.25, 0.0)] {
      let axis = if horizontal { "width" } else { "height" }
      page.set_document(html, css=[
        "body{margin:0}section{overflow:auto;width:\{client}px;height:\{client}px}" +
        "section::-webkit-scrollbar{width:5px;height:5px}" +
        "div{width:60px;height:60px;\{axis}:\{content}px}",
      ])
      page.request_scroll(40, 4, 4)
      page.ensure_geometry()
      guard page.committed_geometry(40) is Some(box) else { fail("scroller") }
      guard page.committed_scroll(40) is Some((_, _, x, y)) else { fail("scroll") }
      if horizontal {
        assert_eq((box.client_width, box.client_height), (client, client - 5 * limit))
        assert_eq((x, y), (limit, 0.0))
      } else {
        assert_eq((box.client_width, box.client_height), (client - 5 * limit, client))
        assert_eq((x, y), (0.0, limit))
      }
    }
  }
}

///|
test "page and nested scrolling expose the same integral limits without snapping the layout" {
  let page = LiveDomLayout::new(320, 200)
  for (size, limit) in [(500.25, 500.0), (500.5, 501.0), (500.75, 501.0)] {
    page.set_document("<main data-crater-domid='80'></main>", css=[
      "body{margin:0}main{width:\{size}px;height:\{size}px}",
    ])
    page.request_scroll(-1, 500, 500)
    page.ensure_geometry()
    assert_eq((page.scroll_x, page.scroll_y), (limit - 320, limit - 200))
    guard page.committed_bounds(80) is Some(box) else { fail("document") }
    assert_eq((box.width, box.height), (size, size))
    assert_eq((box.x, box.y), (320 - limit, 200 - limit))
  }
}

///|
test "a displaced absolute body does not move the fixed controls or their hit targets" {
  let page = LiveDomLayout::new(660, 400)
  let html =
    #|<!doctype html><html><body><main></main><div id="back" data-crater-domid="51"></div><aside id="corner"></aside></body></html>
  page.set_document(
    html,
    css=[
      "html{margin:30px 44px;height:200%;scrollbar-width:none}" +
      "body{margin:0;position:absolute;top:35px;left:90px;width:280px;height:130px}" +
      "main{width:1500px;height:1300px}" +
      "div,aside{position:fixed;width:64px;height:32px;background:green}" +
      "div{left:10px;top:10px}aside{right:12px;bottom:12px}",
    ],
  )
  for (x, y) in [(0.0, 0.0), (930.0, 935.0)] {
    page.request_scroll(-1, x, y)
    let dl = page.ensure_layout()
    assert_eq((page.scroll_x, page.scroll_y), (x, y))
    guard page.committed_bounds(51) is Some(b) else { fail("back") }
    assert_eq((b.x, b.y), (10.0, 10.0))
    let corner = scrolled_box(page, "corner")
    assert_eq((corner.x, corner.y), (584.0, 356.0))
    assert_eq(dl.hit_test_id(11, 11), Some("back"))
    assert_eq(dl.hit_test_id(634, 375), Some("corner"))
  }
}

///|
test "fixed size and anchor percentages use the viewport through nested layout contexts" {
  let page = LiveDomLayout::new(660, 400)
  for rule in [
    "main{position:absolute;top:35px;left:90px}",
    "main{display:grid}",
    "main{position:fixed;left:80px;top:50px}",
    "body{display:grid}",
  ] {
    page.set_document(
      "<main><section><div id='pane'></div><div id='badge'></div><div id='fill'></div></section></main>",
      css=[
        "body{margin:0}main{width:280px;height:130px}div{position:fixed}" +
        "#pane{left:10%;top:5%;width:50%;height:20%}" +
        "#badge{left:50%;top:50%;width:64px;height:32px;transform:translate(-50%,-50%)}" +
        "#fill{left:48px;right:20px;top:120px;bottom:80px}" + rule,
      ],
    )
    for (w, h) in [(660.0, 400.0), (520.0, 340.0)] {
      page.set_viewport(w, h)
      let pane = scrolled_box(page, "pane")
      assert_eq((pane.x, pane.y), (w * 0.1, h * 0.05))
      assert_eq((pane.width, pane.height), (w / 2, h * 0.2))
      let badge = scrolled_box(page, "badge")
      assert_eq((badge.x, badge.y), (w / 2 - 32, h / 2 - 16))
      let fill = scrolled_box(page, "fill")
      assert_eq((fill.x, fill.y, fill.width, fill.height), (48.0, 120.0, w - 68, h - 200))
    }
  }
}

///|
fn resize_after_edit(
  versions : Array[String],
  root? : String = "",
  before? : String = "",
  after? : String = "",
  replace? : Bool = false,
  anonymous? : Bool = false,
) -> Array[Double] {
  let page = LiveDomLayout::new(520, 340)
  for i, version in versions {
    let uid = if replace && i > 0 { 12 } else { 11 }
    let key = if anonymous { "" } else { " data-crater-domid='\{uid}'" }
    page.set_document(
      "<html><body><main>\{before}<i id='target'\{key}></i>\{after}</main></body></html>",
      css=[
        "body{margin:0}main{width:730px;height:570px}" +
        "i{position:absolute;display:block;top:290px;left:288px;width:54px;height:4px}" +
        "#target{\{version}}" + root,
      ],
    )
    page.ensure_geometry()
  }
  let positions = []
  for _ in 0..<2 {
    page.request_scroll(-1, 200, 224)
    page.ensure_geometry()
    positions.push(page.scroll_y)
    for (w, h) in [(660.0, 400.0), (660.0, 380.0), (520.0, 340.0)] {
      page.set_viewport(w, h)
      page.ensure_geometry()
      positions.push(page.scroll_y)
    }
  }
  positions
}

///|
test "editing the visible viewport anchor suppresses vertical restoration on later resizes" {
  let clamped = [224.0, 170.0, 170.0, 170.0, 224.0, 170.0, 170.0, 170.0]
  for root in ["", "html{overflow-anchor:none}"] {
    for versions in [
      ["top:180px", ""],
      ["left:285px", ""],
      ["transform:translateX(4px)", "transform:translateX(12px)"],
      ["translate:2px 0", "translate:4px 0"],
      ["scale:1.001", "scale:1.002"],
      ["top:265px", "top:280px", "top:280px;color:blue"],
    ] {
      assert_eq(resize_after_edit(versions, root~), clamped)
    }
  }
}

///|
test "only the first visible eligible box controls viewport restoration" {
  let other = "<i data-crater-domid='18' style='top:246px'></i>"
  let versions = ["top:230px", "top:300px"]
  let moved = resize_after_edit(versions, after=other)
  assert_eq(moved[3], 170.0)
  assert_eq(resize_after_edit(versions, before=other)[3], 224.0)
  let off = "#target{overflow-anchor:none}"
  assert_eq(resize_after_edit(versions, root=off, after=other)[3], 224.0)
  assert_eq(resize_after_edit(["top:181px", "top:200px"], after=other)[3], 224.0)
}

///|
test "a replacement, remount or new size cannot inherit a moved box's suppression" {
  let restored = [224.0, 170.0, 190.0, 224.0, 224.0, 170.0, 190.0, 224.0]
  for versions in [
    ["top:230px", "", "display:none", ""],
    ["top:230px", "", "width:88px"],
    ["color:red", "color:blue"],
    ["position:fixed", ""],
  ] {
    assert_eq(resize_after_edit(versions), restored)
  }
  assert_eq(resize_after_edit(["top:230px", ""], replace=true), restored)
  assert_eq(resize_after_edit(["top:230px", ""], anonymous=true), restored)
}

///|
test "position edits in document flow affect restoration, but layout changes establish a new box" {
  let relative = ["position:relative;top:280px", "position:relative;top:290px"]
  assert_eq(resize_after_edit(relative)[3], 170.0)
  let transformed = ["transform:translateX(0)", "transform:translateY(0)"]
  assert_eq(resize_after_edit(transformed)[3], 170.0)
  let new_context = ["transform:none", "transform:translateX(5px)"]
  assert_eq(resize_after_edit(new_context)[3], 224.0)
  assert_eq(resize_after_edit(["top:280px", "top:290px;margin-left:12px"])[3], 224.0)
}

///|
test "a resize clamp preserves the original anchor until its configuration changes" {
  for (edit, expected) in [
    ("color:blue", 224.0), ("top:300px", 170.0), ("display:none", 170.0),
    ("overflow-anchor:none", 170.0),
  ] {
    let page = LiveDomLayout::new(520, 340)
    let markup = "<main><i data-crater-domid='7'></i></main>"
    let rules = "body{margin:0}main{width:730px;height:570px}" +
      "i{position:absolute;left:288px;top:290px;width:54px;height:4px}"
    page.set_document(markup, css=[rules])
    page.request_scroll(-1, 200, 224)
    page.ensure_geometry()
    page.set_viewport(660, 400)
    page.ensure_geometry()
    assert_eq(page.scroll_y, 170.0)
    page.set_document(markup, css=[rules + "i{\{edit}}"])
    page.ensure_geometry()
    page.set_viewport(520, 340)
    page.ensure_geometry()
    assert_eq(page.scroll_y, expected)
  }
}

///|
test "a scratch layout never changes the live restoration history" {
  let live = LiveDomLayout::new(520, 340)
  let scratch = LiveDomLayout::new(520, 340)
  let markup = "<main><i data-crater-domid='7'></i></main>"
  let css = "body{margin:0}main{width:730px;height:570px}" +
    "i{position:absolute;left:288px;top:290px;width:54px;height:4px}"
  live.set_document(markup, css=[css])
  live.request_scroll(-1, 200, 224)
  live.ensure_geometry()
  scratch.copy_scroll_from(live)
  scratch.set_document(markup, css=[css + "i{left:300px}"])
  scratch.ensure_geometry()
  for page in [live, scratch] {
    page.set_viewport(660, 400)
    page.ensure_geometry()
    assert_eq(page.scroll_y, 170.0)
    page.set_viewport(520, 340)
    page.ensure_geometry()
  }
  assert_eq(live.scroll_y, 224.0)
  assert_eq(scratch.scroll_y, 170.0)
}

///|
test "viewport-fixed controls escape nested rounded overflow and the scrollbar gutter" {
  let page = LiveDomLayout::new(440, 260)
  let html =
    #|<main><section id="port" data-crater-domid="30"><aside id="pin" data-crater-domid="31"></aside><article id="wide" data-crater-domid="32"></article></section></main>
  let css =
    #|body{margin:0}main{margin:60px;width:230px;height:150px;overflow:hidden;border-radius:30px}
    #|section{width:190px;height:100px;overflow:auto}article{width:520px;height:400px;background:#765410}
    #|aside{position:fixed;left:10px;top:8px;width:112px;height:36px;background:#238472}
  page.set_document(html, css=[css])
  for y in [0.0, 135.0] {
    page.request_scroll(30, 0, y)
    let list = page.ensure_layout()
    assert_eq(list.hit_test_id(22, 20), Some("pin"))
    assert_eq(page.wheel_target(22, 20), 31)
    assert_eq(scrolled_box(page, "wide").y, 60.0 - y)
    assert_eq(list.hit_test_id(105, 95), Some("wide"))
    assert_false(list.hit_test_id(315, 95) == Some("wide"))
    let mut depth = 0
    let mut controls = 0
    let mut content = 0
    for cmd in list.cmds {
      if cmd.op == 3 { depth += 1 }
      if cmd.op == 4 { depth -= 1 }
      assert_true(depth >= 0)
      if cmd.rgba == 0x238472ffU {
        // Only the initial viewport clip remains active.
        assert_eq(depth, 1)
        controls += 1
      }
      if cmd.rgba == 0x765410ffU {
        assert_true(depth >= 3)
        content += 1
      }
    }
    assert_eq((depth, controls, content), (0, 1, 1))
  }
}

///|
test "an inset clip on a scroller can extend outside its overflow for fixed content" {
  let page = LiveDomLayout::new(400, 220)
  let html =
    #|<main data-crater-domid="1"><section><aside id="pin" data-crater-domid="2"></aside></section></main>
  let css =
    #|body{margin:0}main{width:90px;height:105px;overflow:hidden;clip-path:inset(0 -132px 0 0)}
    #|section{width:320px;height:160px}
    #|aside{position:fixed;top:14px;left:188px;width:80px;height:30px;background:#466793}
  page.set_document(html, css=[css])
  let list = page.ensure_layout()
  assert_eq(scrolled_box(page, "pin").width, 80.0)
  assert_eq(list.hit_test_id(221, 28), Some("pin"))
  assert_eq(page.wheel_target(221, 28), 2)
  assert_false(list.hit_test_id(222, 28) == Some("pin"))
  assert_false(page.wheel_target(222, 28) == 2)
  let widths = []
  let mut seen = false
  for cmd in list.cmds {
    if cmd.op == 3 { widths.push(cmd.w) }
    if cmd.op == 4 { assert_true(widths.pop() is Some(_)) }
    if cmd.rgba == 0x466793ffU {
      assert_eq(widths, [400.0, 222.0])
      seen = true
    }
  }
  assert_true(widths.is_empty() && seen)
}

///|
test "a fixed panel clips ordinary children while its own viewport-fixed child can escape" {
  let page = LiveDomLayout::new(400, 220)
  let html =
    #|<main><aside id="panel"><i id="inner" data-crater-domid="7"></i><div id="bar" data-crater-domid="8"></div></aside></main>
  let css =
    #|body{margin:0}main{width:44px;height:44px;overflow:clip}
    #|aside{position:fixed;left:60px;top:30px;width:80px;height:80px;overflow:hidden}
    #|div{width:160px;height:30px}i{position:fixed;left:284px;top:140px;width:40px;height:30px}
  page.set_document(html, css=[css])
  let list = page.ensure_layout()
  assert_eq(list.hit_test_id(300, 155), Some("inner"))
  assert_eq(page.wheel_target(300, 155), 7)
  assert_eq(list.hit_test_id(120, 40), Some("bar"))
  assert_eq(page.wheel_target(120, 40), 8)
  assert_false(list.hit_test_id(145, 40) == Some("bar"))
  assert_false(page.wheel_target(145, 40) == 8)
}

///|
test "identity transforms, effects and containment move fixed controls with their ancestor" {
  let page = LiveDomLayout::new(660, 400)
  let html =
    #|<!doctype html><html><head></head><body><main><aside id="pin" data-crater-domid="41"></aside></main><div></div></body></html>
  let rules =
    #|body{margin:0}main{margin:16px 24px;width:320px;height:240px}div{width:1500px;height:1300px}
    #|aside{position:fixed;left:10px;top:10px;width:64px;height:32px}
  for prop in [
    "transform:translate(0,0)", "transform:scale(1)", "rotate:0deg", "translate:0 0",
    "filter:blur(0px)", "perspective:500px", "will-change:opacity, transform",
    "contain:layout", "contain:paint",
  ] {
    page.set_document(html, css=[rules + "main{\{prop}}"])
    for (x, y) in [(0.0, 0.0), (260.0, 235.0)] {
      page.request_scroll(-1, x, y)
      let list = page.ensure_layout()
      let pin = scrolled_box(page, "pin")
      assert_eq((pin.x, pin.y), (34.0 - x, 26.0 - y))
      if x == 0 {
        assert_eq(list.hit_test_id(35, 28), Some("pin"))
        assert_eq(page.wheel_target(35, 28), 41)
      }
      assert_false(list.hit_test_id(11, 11) == Some("pin"))
    }
  }
  for prop in ["transform:none", "will-change:scroll-position", "opacity:.8", "position:relative"] {
    page.set_document(html, css=[rules + "main{\{prop}}"])
    page.request_scroll(-1, 260, 235)
    let list = page.ensure_layout()
    assert_eq(list.hit_test_id(11, 11), Some("pin"))
    assert_eq(page.wheel_target(11, 11), 41)
  }
}

///|
test "fixed percentages use the nearest transformed box across positioned intermediaries" {
  let page = LiveDomLayout::new(660, 400)
  let html =
    #|<main><section><aside id="panel"></aside></section></main><aside id="peer"></aside>
  let rules =
    #|body{margin:0}main{margin:16px 24px;width:320px;height:240px;transform:translate(30px,20px)}
    #|section{margin:6px 18px;width:210px;height:154px}
    #|aside{position:fixed;left:10%;top:5%;width:50%;height:20%}
  for prop in [
    "position:relative;left:24px;top:33px", "position:absolute;left:20px;top:25px",
    "position:fixed;left:40px;top:35px", "display:grid", "display:flex",
  ] {
    page.set_document(html, css=[rules + "section{\{prop}}"])
    let p = scrolled_box(page, "panel")
    assert_eq((p.x, p.y, p.width, p.height), (86.0, 48.0, 160.0, 48.0))
    let other = scrolled_box(page, "peer")
    assert_eq((other.x, other.y, other.width, other.height), (66.0, 20.0, 330.0, 80.0))
  }
  page.set_document(html, css=[rules + "section{transform:translateY(0)}"])
  let nested = scrolled_box(page, "panel")
  assert_eq((nested.x, nested.y, nested.width, nested.height), (93.0, 43.6875, 105.0, 30.796875))
}

///|
test "local fixed dimensions use the padding box and resolve fractional edges independently" {
  let page = LiveDomLayout::new(660, 400)
  let html = "<main><aside id='lead'></aside><aside id='trail'></aside><aside id='fill'></aside></main>"
  let css =
    #|body{margin:0}main{margin:16px 24px;width:320px;height:240px;padding:12px 20px;border:4px solid;transform:translate(30px,20px)}
    #|aside{position:fixed}#lead{left:10%;top:5%;width:50%;height:20%}
    #|#trail{right:10%;bottom:15%;width:25%;height:10%}#fill{left:48px;right:20px;top:120px;bottom:80px}
  page.set_document(html, css=[css])
  let lead = scrolled_box(page, "lead")
  let trail = scrolled_box(page, "trail")
  let fill = scrolled_box(page, "fill")
  assert_eq((lead.x, lead.y, lead.width, lead.height), (94.0, 53.1875, 180.0, 52.796875))
  assert_eq((trail.x, trail.y, trail.width, trail.height), (292.0, 238.015625, 90.0, 26.390625))
  assert_eq((fill.x, fill.y, fill.width, fill.height), (106.0, 160.0, 292.0, 64.0))
}

///|
test "a translated body supplies both coordinates to a nested fixed box on page scroll" {
  let page = LiveDomLayout::new(660, 400)
  let html =
    #|<!doctype html><html><head></head><body><main><aside id="pin"></aside></main><div></div></body></html>
  let css =
    #|body{margin:0;transform:translate(30px,20px);width:320px;height:240px}
    #|div{width:1500px;height:1300px}aside{position:fixed;left:10%;top:5%;width:50%;height:20%}
  page.set_document(html, css=[css])
  let pin = scrolled_box(page, "pin")
  assert_eq((pin.x, pin.y, pin.width, pin.height), (62.0, 32.0, 160.0, 48.0))
  page.request_scroll(-1, 260, 235)
  let down = scrolled_box(page, "pin")
  assert_eq((down.x, down.y), (-198.0, -203.0))
}

///|
test "a clip path inside overflow inherits the scroller clip for fixed descendants" {
  let page = LiveDomLayout::new(400, 220)
  let html =
    #|<main><section data-crater-domid="1"><aside id="pin" data-crater-domid="2"></aside></section></main>
  let rules =
    #|html,*{scrollbar-width:none}body{margin:0}main{width:90px;height:105px}
    #|section{width:320px;height:160px;clip-path:inset(0 98px 0 32px)}
    #|aside{position:fixed;top:14px;left:0;width:320px;height:30px;background:#466793}
  for overflow in ["auto", "hidden", "clip"] {
    page.set_document(html, css=[rules + "main{overflow:\{overflow}}"])
    let list = page.ensure_layout()
    for x in [31.0, 32.0, 89.0, 90.0, 221.0, 222.0] {
      let within = x >= 32 && x < 90
      assert_eq(list.hit_test_id(x, 28) == Some("pin"), within)
      assert_eq(page.wheel_target(x, 28) == 2, within)
    }
    // The parent's width is 90. The authored left edge is at 32.
    let widths = []
    let mut seen = false
    for cmd in list.cmds {
      if cmd.op == 3 { widths.push(cmd.w) }
      if cmd.op == 4 { assert_true(widths.pop() is Some(_)) }
      if cmd.rgba == 0x466793ffU {
        assert_eq(widths, [400.0, 58.0])
        seen = true
      }
    }
    assert_true(widths.is_empty() && seen)
  }
}

///|
test "the document body keeps its authored clip outside descendant overflow" {
  let page = LiveDomLayout::new(400, 220)
  let html =
    #|<!doctype html><html><head></head><body><main><aside id="pin" data-crater-domid="2"></aside></main></body></html>
  let css =
    #|body{margin:0;height:180px;clip-path:inset(0 178px 0 32px)}
    #|main{width:90px;height:105px;overflow:hidden}
    #|aside{position:fixed;top:14px;left:0;width:320px;height:30px}
  page.set_document(html, css=[css])
  let list = page.ensure_layout()
  for x in [31.0, 32.0, 89.0, 90.0, 221.0, 222.0] {
    let within = x >= 32 && x < 222
    assert_eq(list.hit_test_id(x, 28) == Some("pin"), within)
    assert_eq(page.wheel_target(x, 28) == 2, within)
  }
}

///|
test "a positioned child paints over a later normal box across static ancestors" {
  let html =
    #|<header><main><section id="tile" data-crater-domid="2"></section></main></header><footer id="cover" data-crater-domid="3"></footer>
  let css =
    #|body{margin:0}header{height:0}main{width:90px;height:80px}section{width:100px;height:64px;left:0;top:0;background:#422360}footer{width:68px;height:80px;background:#854525}
  for position in ["fixed", "relative", "absolute", "static"] {
    let page = LiveDomLayout::new(320, 240)
    page.set_document(html, css=[css + "section{position:\{position}}"])
    let dl = page.ensure_layout()
    let front = position != "static"
    assert_eq(dl.hit_test_id(16, 25), Some(if front { "tile" } else { "cover" }))
    assert_eq(page.wheel_target(16, 25), if front { 2 } else { 3 })
    let fills = dl.cmds.filter(fn(c) { c.op == 1 }).map(fn(c) { c.rgba })
    assert_eq(fills, if front {
      [0x854525ffU, 0x422360ffU]
    } else {
      [0x422360ffU, 0x854525ffU]
    })
  }
}

///|
test "a negative descendant stacks below ordinary flow until a parent isolates it" {
  let html =
    #|<main id="parent" data-crater-domid="1"><section id="child" data-crater-domid="2"></section></main>
  let css =
    #|body{margin:0}main{height:80px;width:90px;background:#164737}section{position:fixed;z-index:-1;left:0;top:0;width:100px;height:64px;background:#422360}
  let page = LiveDomLayout::new(320, 240)
  for style in ["position:relative", "position:relative;z-index:0", "isolation:isolate", "will-change:opacity", "transform:translate(0)"] {
    page.set_document(html, css=[css + "main{\{style}}"])
    let dl = page.ensure_layout()
    let scoped = style != "position:relative"
    assert_eq(dl.hit_test_id(16, 25), Some(if scoped { "child" } else { "parent" }))
    assert_eq(page.wheel_target(16, 25), if scoped { 2 } else { 1 })
    // The transparent body still covers an unscoped negative child outside main.
    assert_eq(dl.hit_test_id(94, 25), if scoped { Some("child") } else { None })
  }
}

///|
test "positive levels participate in the nearest stacking context and retain inherited clips" {
  let html =
    #|<header><main><div id="chip" data-crater-domid="2"></div></main></header><footer id="cover" data-crater-domid="3"></footer>
  let css =
    #|body{margin:0}header{height:0}main{position:relative;width:70px;height:60px;overflow:hidden}div{width:120px;height:68px;position:absolute;left:0;top:0;z-index:2;background:#422360}footer{width:125px;height:83px;background:#854525;position:relative;z-index:1}
  let page = LiveDomLayout::new(320, 240)
  for style in ["auto", "0", "1", "3"] {
    page.set_document(html, css=[css + "main{z-index:\{style}}"])
    let dl = page.ensure_layout()
    let front = style == "auto" || style == "3"
    assert_eq(dl.hit_test_id(69, 25), Some(if front { "chip" } else { "cover" }))
    assert_eq(page.wheel_target(69, 25), if front { 2 } else { 3 })
    assert_eq(dl.hit_test_id(70, 25), Some("cover"))
    assert_eq(page.wheel_target(70, 25), 3)
    let stack = []
    for cmd in dl.cmds {
      if cmd.op == 3 { stack.push(cmd.w) }
      if cmd.op == 4 { assert_true(stack.pop() is Some(_)) }
      if cmd.rgba == 0x422360ffU { assert_true(stack.contains(70.0)) }
    }
    assert_true(stack.is_empty())
  }
}

///|
test "sticky insets constrain motion without displacing a box in normal flow" {
  let page = LiveDomLayout::new(660, 400)
  let html =
    #|<main data-crater-domid="1"><header></header><section><aside id="pin" data-crater-domid="2"></aside></section><footer></footer></main>
  let css =
    #|html,*{scrollbar-width:none}body{margin:0}main{margin:14px 24px;width:240px;height:140px;overflow:auto}header{height:34px}footer{width:700px;height:510px}section{margin-left:42px;width:340px;height:240px}aside{position:sticky;left:13px;top:8px;width:46px;height:26px;margin-right:11px;margin-bottom:9px}
  page.set_document(html, css=[css])
  for (x, y, left, top) in [
    (0.0, 0.0, 66.0, 48.0), (90.0, 70.0, 37.0, 22.0),
    (395.0, 365.0, -46.0, -112.0), (0.0, 0.0, 66.0, 48.0),
  ] {
    page.request_scroll(1, x, y)
    let b = scrolled_box(page, "pin")
    assert_eq((b.x, b.y), (left, top))
    if x == 90 { assert_eq(page.wheel_target(38, 23), 2) }
  }
}

///|
test "a sticky element larger than its parent never moves backwards to fit" {
  let page = LiveDomLayout::new(320, 240)
  let html =
    #|<header><section id="large" data-crater-domid="2"></section></header><footer></footer>
  let css =
    #|html,*{scrollbar-width:none}body{margin:0}header{width:90px;height:0}section{position:sticky;top:0;left:0;width:100px;height:80px}footer{width:700px;height:510px}
  page.set_document(html, css=[css])
  for offset in [0.0, 23.0, 0.0] {
    page.request_scroll(-1, offset, offset)
    let b = scrolled_box(page, "large")
    assert_eq((b.x, b.y), (-offset, -offset))
  }
}

///|
test "sticky percentages use the scroll container content size and padding origin" {
  let page = LiveDomLayout::new(660, 400)
  let html =
    #|<main data-crater-domid="1"><header></header><section><aside id="pin" data-crater-domid="2"></aside></section><footer></footer></main>
  let css =
    #|html,*{scrollbar-width:none}body{margin:0}main{margin:14px 24px;width:240px;height:140px;overflow:auto;border:3px solid;padding:7px}header{height:34px}footer{width:700px;height:510px}section{margin-left:42px;width:340px;height:240px}aside{position:sticky;left:12.5%;top:10%;width:46px;height:26px}
  page.set_document(html, css=[css])
  page.request_scroll(1, 90, 70)
  let pin = scrolled_box(page, "pin")
  assert_eq((pin.x, pin.y), (64.0, 38.0))
  guard page.committed_scroll(1) is Some((_, _, x, y)) else { fail("port") }
  assert_eq((x, y), (90.0, 70.0))
}

///|
test "trailing sticky constraints respect the leading edge of the containing block" {
  let page = LiveDomLayout::new(660, 400)
  let html =
    #|<main data-crater-domid="1"><header></header><section><nav></nav><aside id="pin" data-crater-domid="2"></aside></section><footer></footer></main>
  let css =
    #|html,*{scrollbar-width:none}body{margin:0}main{margin:14px 24px;width:240px;height:140px;overflow:auto}header{height:34px}footer{width:700px;height:510px}section{margin-left:42px;width:400px;height:260px;padding:6px;border:4px solid}nav{height:195px}aside{margin-left:320px;position:sticky;right:18px;bottom:16px;width:50px;height:35px}
  page.set_document(html, css=[css])
  for (x, y, left, top) in [
    (0.0, 0.0, 396.0, 103.0), (170.0, 130.0, 226.0, 103.0),
    (285.0, 210.0, 111.0, 43.0),
  ] {
    page.request_scroll(1, x, y)
    let b = scrolled_box(page, "pin")
    assert_eq((b.x, b.y), (left, top))
  }
}

///|
test "a transparent body remains an input target in front of a negative layer" {
  let page = LiveDomLayout::new(320, 240)
  let css =
    #|body{margin:24px 12px;width:120px;height:80px}section{position:fixed;left:0;top:0;width:210px;height:160px;z-index:-1;background:#422360}
  for named in [true, false] {
    let attr = if named { "id=\"base\"" } else { "" }
    let html = "<!doctype html><html><head></head><body data-crater-domid=\"1\" \{attr}><section id=\"tile\" data-crater-domid=\"2\"></section></body></html>"
    page.set_document(html, css=[css])
    let dl = page.ensure_layout()
    assert_eq(dl.hit_test_id(18, 31), if named { Some("base") } else { None })
    assert_eq(page.wheel_target(18, 31), 1)
    assert_eq(dl.hit_test_id(5, 8), Some("tile"))
    assert_eq(page.wheel_target(5, 8), 2)
    assert_eq(dl.hit_test_id(90, 104), Some("tile"))
    assert_true(dl.cmds.any(fn(c) { c.op == 1 && c.rgba == 0x422360ffU }))
  }
}

///|
test "body isolation and pointer policy change hit order without moving a negative layer" {
  let page = LiveDomLayout::new(320, 240)
  let html =
    #|<!doctype html><html><head></head><body id="base" data-crater-domid="1"><section id="tile" data-crater-domid="2"></section></body></html>
  let css =
    #|body{position:relative;margin:24px 12px;width:120px;height:80px}section{position:fixed;left:0;top:0;width:210px;height:160px;z-index:-1;pointer-events:auto}
  for style in ["z-index:0", "isolation:isolate", "pointer-events:none", "z-index:auto"] {
    page.set_document(html, css=[css + "body{\{style}}"])
    let dl = page.ensure_layout()
    let front = style != "z-index:auto"
    assert_eq(dl.hit_test_id(18, 31), Some(if front { "tile" } else { "base" }))
    assert_eq(page.wheel_target(18, 31), if front { 2 } else { 1 })
    assert_eq(dl.hit_test_id(146, 48), Some("tile"))
    assert_eq(page.wheel_target(146, 48), 2)
  }
}

///|
test "an absolute layer bypasses scrolling and overflow between it and its containing block" {
  let html =
    #|<article data-crater-domid="3"><main id="port" data-crater-domid="1"><section><aside id="tile" data-crater-domid="2"></aside></section></main></article>
  let css =
    #|html,*{scrollbar-width:none}body{margin:0}article{position:relative;overflow:hidden;width:155px;height:130px}
    #|main{width:90px;height:105px}section{width:320px;height:190px}
    #|aside{position:absolute;left:24px;top:18px;width:180px;height:46px;background:#422360}
  let page = LiveDomLayout::new(340, 240)
  for overflow in ["hidden", "auto", "clip"] {
    page.set_document(html, css=[css + "main{overflow:\{overflow}}"])
    page.request_scroll(1, 36, 10)
    let dl = page.ensure_layout()
    let box = scrolled_box(page, "tile")
    assert_eq((box.x, box.y), (24.0, 18.0))
    for x in [23.0, 24.0, 89.0, 90.0, 154.0, 155.0] {
      let inside = x >= 24 && x < 155
      assert_eq(dl.hit_test_id(x, 35) == Some("tile"), inside)
      assert_eq(page.wheel_target(x, 35) == 2, inside)
    }
    // The oversized layer belongs to article. Only that scrollport
    // can reveal its leading edge, even with container:nearest.
    assert_eq(page.committed_scroll(3), Some((204.0, 130.0, 0.0, 0.0)))
    for nearest in [true, false] {
      assert_eq(
        page.scroll_into_view_offsets(2, "nearest", "nearest", nearest).stringify(),
        "[[3,24,0]]",
      )
    }
  }
}

///|
test "a positioned scroller clips absolute children but not children fixed to an outer transform" {
  let html =
    #|<article><main id="port" data-crater-domid="1"><section><aside id="tile" data-crater-domid="2"></aside></section></main></article>
  let css =
    #|html,*{scrollbar-width:none}body{margin:0}article{transform:translate(0,0);width:240px;height:130px}
    #|main{position:relative;overflow:auto;width:90px;height:105px}section{width:320px;height:190px}
    #|aside{left:24px;top:18px;width:180px;height:46px}
  let page = LiveDomLayout::new(340, 240)
  for pos in ["fixed", "absolute"] {
    page.set_document(html, css=[css + "aside{position:\{pos}}"])
    page.request_scroll(1, 36, 10)
    let list = page.ensure_layout()
    let box = scrolled_box(page, "tile")
    let fixed = pos == "fixed"
    assert_eq((box.x, box.y), if fixed { (24.0, 18.0) } else { (-12.0, 8.0) })
    assert_eq(list.hit_test_id(124, 35) == Some("tile"), fixed)
    assert_eq(page.wheel_target(124, 35) == 2, fixed)
    assert_eq(list.hit_test_id(5, 35) == Some("tile"), !fixed)
  }
}

///|
test "both inset edges of a nested layer use the containing padding box" {
  let html =
    #|<article><main data-crater-domid="2"><section id="inner"><aside id="tile"></aside><div id="end"></div></section></main></article><footer></footer>
  let css =
    #|html,*{scrollbar-width:none}body{margin:0}
    #|article{margin:28px 30px;width:528px;height:306px;border:4px solid #535e89;padding:12px}
    #|main{overflow:auto;margin:10px 15px;width:180px;height:140px;border:2px solid #bbc1d2;padding:5px}
    #|section{width:480px;height:460px;margin:10px 6px}
    #|aside{position:absolute;top:64px;left:200px;width:80px;height:45px}
    #|div{position:absolute;bottom:12px;right:8px;width:30px;height:25px}
    #|footer{width:950px;height:780px}
  let page = LiveDomLayout::new(660, 400)
  for owner in ["position:relative", "transform:translate(0,0)", "contain:layout"] {
    page.set_document(html, css=[css + "article{\{owner}}"])
    page.request_scroll(2, 78, 66)
    for (x, y) in [(0.0, 0.0), (50.0, 36.0)] {
      page.request_scroll(-1, x, y)
      let _ = page.ensure_layout()
      let inner = scrolled_box(page, "inner")
      let tile = scrolled_box(page, "tile")
      let end = scrolled_box(page, "end")
      assert_eq((inner.x, inner.y), (-4.0 - x, 5.0 - y))
      assert_eq((tile.x, tile.y), (234.0 - x, 96.0 - y))
      assert_eq((end.x, end.y), (548.0 - x, 325.0 - y))
    }
  }
}

///|
test "an escaping descendant contributes its own visible overflow to the right scrollport" {
  let html =
    #|<article data-crater-domid="1"><main data-crater-domid="2"><section data-crater-domid="3"><aside id="tile"><b></b></aside></section></main></article>
  let css =
    #|html,*{scrollbar-width:none}body{margin:0}
    #|article{position:relative;overflow:auto;margin:28px 30px;width:220px;height:160px}
    #|main{margin:11px 8px;width:90px;height:105px;overflow:auto}section{width:120px;height:120px}
    #|aside{position:absolute;left:280px;top:242px;width:42px;height:40px}b{display:block;width:70px;height:68px}
  let page = LiveDomLayout::new(660, 400)
  page.set_document(html, css=[css])
  page.request_scroll(1, 9999, 9999)
  page.request_scroll(2, 9999, 9999)
  let _ = page.ensure_layout()
  assert_eq(page.committed_scroll(1), Some((350.0, 310.0, 130.0, 150.0)))
  assert_eq(page.committed_scroll(2), Some((120.0, 120.0, 30.0, 15.0)))
  assert_eq(page.committed_scroll(3), Some((120.0, 120.0, 0.0, 0.0)))
  let tile = scrolled_box(page, "tile")
  assert_eq((tile.x, tile.y), (180.0, 120.0))
}

///|
test "leaving a clip to paint a positioned layer does not unclip its sibling" {
  let html =
    #|<body id="floor" data-crater-domid="4"><article><main data-crater-domid="1"><section><aside id="tile" data-crater-domid="2"></aside><div id="front" data-crater-domid="3"></div></section></main></article></body>
  let css =
    #|html,*{scrollbar-width:none}body{margin:0}article{position:relative;overflow:hidden;width:155px;height:130px}
    #|main{width:90px;height:105px;overflow:auto}section{width:320px;height:190px}
    #|aside{position:absolute;left:24px;top:18px;width:180px;height:46px;background:#422360}
    #|div{position:relative;z-index:1;width:240px;height:70px;background:#854525}
  let page = LiveDomLayout::new(340, 240)
  for style in ["isolation:isolate", "opacity:0.7"] {
    page.set_document(html, css=[css + "main{\{style}}"])
    let list = page.ensure_layout()
    for x in [40.0, 120.0, 180.0] {
      let stack : Array[Bool] = []
      let mut color = 0U
      for c in list.cmds {
        let inside = x >= c.x && x < c.x + c.w && 35.0 >= c.y && 35.0 < c.y + c.h
        if c.op == 3 {
          stack.push(inside)
        } else if c.op == 4 {
          assert_true(stack.pop() is Some(_))
        } else if c.op == 1 && inside && stack.all(v => v) {
          color = c.rgba >> 8
        }
      }
      assert_true(stack.is_empty())
      assert_eq(color, if x < 90 { 0x854525U } else if x < 155 { 0x422360U } else { 0U })
      assert_eq(
        list.hit_test_id(x, 35),
        if x < 90 { Some("front") } else if x < 155 { Some("tile") } else { Some("floor") },
      )
      assert_eq(page.wheel_target(x, 35), if x < 90 { 3 } else if x < 155 { 2 } else { 4 })
    }
  }
}

///|
test "a generated hit area belongs to its originating control after scrolling" {
  let html =
    #|<main data-crater-domid="1"><div></div><article id="card" data-crater-domid="2"><section><button id="open" data-crater-domid="3"></button></section></article></main>
  let css =
    #|html,*{scrollbar-width:none}body{margin:0}
    #|main{width:300px;height:120px;overflow:auto}div{height:140px}
    #|article{position:relative;width:240px;height:96px}
    #|section{padding:16px}button{display:block;padding:0;border:none;width:64px;height:24px}
  for pseudo in ["before", "after"] {
    let page = LiveDomLayout::new(420, 300)
    page.set_document(html, css=[css + "button::\{pseudo}{content:'';position:absolute;inset:0}"])
    page.request_scroll(1, 0, 100)
    let list = page.ensure_layout()
    assert_eq(page.committed_scroll(1), Some((300.0, 236.0, 0.0, 100.0)))
    let open = scrolled_box(page, "open")
    assert_eq((open.x, open.y, open.width, open.height), (16.0, 56.0, 64.0, 24.0))
    for x in [32.0, 212.0] {
      assert_eq(list.hit_test_id(x, 65), Some("open"))
      assert_eq(page.wheel_target(x, 65), 3)
    }
    assert_eq(list.hit_test_id(212, 130), None)
    assert_false(list.boxes.any(b => b.id == "pseudo::\{pseudo}"))
  }
}

///|
test "pointer transparency on generated boxes is independent of the host" {
  let html =
    #|<article><div id="under" data-crater-domid="1"></div><span id="owner" data-crater-domid="2"></span></article>
  let css =
    #|body{margin:0}article{position:relative;width:240px;height:140px}
    #|div{width:240px;height:100px}span{display:block;width:70px;height:20px}
    #|span:after{content:'';position:absolute;left:30px;top:20px;width:100px;height:50px}
  let page = LiveDomLayout::new(420, 300)
  for (extra, enabled) in [
    ("span:after{pointer-events:none}", false),
    ("span{pointer-events:none}span:after{pointer-events:auto}", true),
    ("span{pointer-events:none}", false),
    ("", true),
  ] {
    page.set_document(html, css=[css + extra])
    let list = page.ensure_layout()
    assert_eq(list.hit_test_id(72, 35), Some(if enabled { "owner" } else { "under" }))
    assert_eq(page.wheel_target(72, 35), if enabled { 2 } else { 1 })
  }
}

///|
test "anonymous generated content occludes lower ids and keeps a stable wheel identity" {
  let html =
    #|<article><div id="under" data-crater-domid="1"></div><span data-crater-domid="2"></span><aside id="pseudo::before" data-crater-domid="3"></aside></article>
  let css =
    #|body{margin:0}article{position:relative;width:240px;height:140px}
    #|div{width:240px;height:100px}span{display:block;width:70px;height:20px}
    #|span::before{content:'';position:absolute;left:30px;top:20px;width:100px;height:50px}
    #|aside{position:absolute;left:140px;top:20px;width:50px;height:50px}
  let page = LiveDomLayout::new(420, 300)
  page.set_document(html, css=[css])
  let list = page.ensure_layout()
  assert_eq(list.hit_test_id(72, 35), None)
  assert_eq(page.wheel_target(72, 35), 2)
  assert_eq(list.hit_test_id(158, 35), Some("pseudo::before"))
  assert_eq(page.wheel_target(158, 35), 3)
}

///|
test "a generated box keeps its origin through display contents and paint reordering" {
  let html =
    #|<article><div id="base" data-crater-domid="1"></div><span id="one" data-crater-domid="2"></span><span id="two" data-crater-domid="3"></span></article>
  let css =
    #|body{margin:0}article{position:relative;width:240px;height:140px}
    #|div{width:240px;height:100px}span{display:contents}
    #|span::before{content:'';position:absolute;left:30px;top:20px;width:100px;height:50px}
    #|#one::before{z-index:2}
  let page = LiveDomLayout::new(420, 300)
  for (extra, first) in [("", true), ("#two::before{z-index:3}", false)] {
    page.set_document(html, css=[css + extra])
    let list = page.ensure_layout()
    assert_eq(list.hit_test_id(72, 35), Some(if first { "one" } else { "two" }))
    assert_eq(page.wheel_target(72, 35), if first { 2 } else { 3 })
  }
}

///|
test "offset SVG graphics retain the clipping and wheel chain of the SVG viewport" {
  let html =
    #|<article><main data-crater-domid="1"><svg id="icon" data-crater-domid="2" width="128" height="88" viewBox="0 0 128 88"><rect x="28" y="20" width="72" height="48" data-crater-domid="3" fill="#475980"></rect></svg></main></article>
  let css =
    #|body{margin:0}article{left:20px;top:18px;width:152px}
    #|main{width:128px;height:56px;overflow:auto;scrollbar-width:none}svg{display:block}
  let page = LiveDomLayout::new(470, 252)
  for pos in ["absolute", "relative", "fixed"] {
    page.set_document(html, css=[css + "article{position:\{pos}}"])
    page.request_scroll(1, 0, 0)
    ignore(page.ensure_layout())
    assert_eq(page.wheel_target(80, 64), 3)
    assert_true(page.wheel_target(80, 78) != 3)
    ignore(page.wheel(80, 64, 0, 120, discrete=true))
    ignore(page.ensure_layout())
    assert_eq(page.committed_scroll(1), Some((128.0, 88.0, 0.0, 32.0)))
    assert_eq(page.scroll_y, 0.0)
    assert_eq(page.wheel_target(80, 45), 3)
    assert_true(page.wheel_target(80, 64) != 3)
  }
}

///|
test "translated descendants extend a scrollport and clamp after their translation changes" {
  let html =
    #|<main data-crater-domid="1"><section id="tile" data-crater-domid="2"></section></main>
  let css =
    #|html,*{scrollbar-width:none}body{margin:0}
    #|main{overflow:auto;width:90px;height:92px}
    #|section{width:160px;height:120px;background:#422360}
  let page = LiveDomLayout::new(660, 400)
  page.set_document(html, css=[css + "section{translate:14px 8px}"])
  page.request_scroll(1, 9999, 9999)
  let list = page.ensure_layout()
  assert_eq(page.committed_scroll(1), Some((174.0, 128.0, 84.0, 36.0)))
  let tile = scrolled_box(page, "tile")
  assert_eq((tile.x, tile.y), (-70.0, -28.0))
  assert_eq(list.hit_test_id(89, 91), Some("tile"))
  assert_eq(page.wheel_target(89, 91), 2)
  page.set_document(html, css=[css + "section{translate:-14px -8px}"])
  ignore(page.ensure_layout())
  assert_eq(page.committed_scroll(1), Some((160.0, 120.0, 70.0, 28.0)))
}

///|
test "percentage translation uses the border box and keeps spaces inside calc" {
  let html =
    #|<main data-crater-domid="1"><section id="tile"></section></main>
  let css =
    #|html,*{scrollbar-width:none}body{margin:0}main{overflow:auto;width:90px;height:92px}
    #|section{width:150px;height:110px;border:5px solid;translate:calc(25% + 8px) calc(10px + 20%)}
  let page = LiveDomLayout::new(660, 400)
  page.set_document(html, css=[css])
  ignore(page.ensure_layout())
  let tile = scrolled_box(page, "tile")
  assert_eq((tile.x, tile.y), (48.0, 34.0))
  assert_eq(page.committed_scroll(1), Some((208.0, 154.0, 0.0, 0.0)))
}

///|
test "a translated absolute child overflows only its actual containing block" {
  let html =
    #|<article data-crater-domid="1"><main data-crater-domid="2"><section><aside id="tile"><b></b></aside></section></main></article>
  let css =
    #|html,*{scrollbar-width:none}body{margin:0}
    #|article{position:relative;overflow:auto;width:200px;height:160px}
    #|main{overflow:auto;width:90px;height:92px}section{width:160px;height:120px}
    #|aside{position:absolute;left:257px;top:195px;width:56px;height:40px;translate:-14px -8px}
    #|b{display:block;width:80px;height:68px}
  let page = LiveDomLayout::new(660, 400)
  page.set_document(html, css=[css])
  for id in [1, 2] { page.request_scroll(id, 9999, 9999) }
  ignore(page.ensure_layout())
  assert_eq(page.committed_scroll(1), Some((323.0, 255.0, 123.0, 95.0)))
  assert_eq(page.committed_scroll(2), Some((160.0, 120.0, 70.0, 28.0)))
  let tile = scrolled_box(page, "tile")
  assert_eq((tile.x, tile.y), (120.0, 92.0))
}

///|
test "a negative transform does not shorten the original in-flow area" {
  let html =
    #|<main data-crater-domid="1"><section id="tile"></section></main>
  let css =
    #|html,*{scrollbar-width:none}body{margin:0}main{overflow:auto;width:90px;height:92px}
    #|section{width:160px;height:120px;transform:translate(-14px,-8px)}
  let page = LiveDomLayout::new(660, 400)
  page.set_document(html, css=[css])
  ignore(page.ensure_layout())
  assert_eq(page.committed_scroll(1), Some((160.0, 120.0, 0.0, 0.0)))
  let tile = scrolled_box(page, "tile")
  assert_eq((tile.x, tile.y), (-14.0, -8.0))
}

///|
test "transparent controls take clicks and wheel input without painting their ink" {
  let page = LiveDomLayout::new(300, 200)
  let html =
    #|<main id="floor" data-crater-domid="1"><aside id="tile" data-crater-domid="2"></aside></main>
  let css =
    #|body{margin:0}main{position:relative;width:200px;height:120px;background:#b4d8ba}
    #|aside{position:absolute;left:24px;top:18px;width:120px;height:40px;background:#422360;border:2px solid #224488}
  for alpha in ["0", "0.0001"] {
    page.set_document(html, css=[css + "aside{opacity:\{alpha}}"])
    let dl = page.ensure_layout()
    assert_eq(dl.hit_test_id(50, 31), Some("tile"))
    assert_eq(page.wheel_target(50, 31), 2)
    assert_eq(dl.hit_test_id(12, 31), Some("floor"))
    assert_true(!dl.cmds.any(fn(c) {
      c.op == 1 && ((c.rgba >> 8) == 0x422360U || (c.rgba >> 8) == 0x224488U)
    }))
  }
  for rule in ["opacity:0;pointer-events:none", "visibility:hidden"] {
    page.set_document(html, css=[css + "aside{\{rule}}"])
    assert_eq(page.ensure_layout().hit_test_id(50, 31), Some("floor"))
    assert_eq(page.wheel_target(50, 31), 1)
  }
}

///|
test "an invisible scrollport still routes wheel input and clips a negative level" {
  let page = LiveDomLayout::new(340, 240)
  let html =
    #|<article id="base" data-crater-domid="1"><main id="port" data-crater-domid="2"><section data-crater-domid="3"><aside id="tile" data-crater-domid="4"></aside></section></main></article>
  let css =
    #|html,*{scrollbar-width:none}body{margin:0}article{width:230px;height:156px}
    #|main{width:90px;height:105px;overflow:auto;opacity:0}section{position:relative;opacity:1;isolation:isolate;width:320px;height:190px}
    #|aside{position:absolute;z-index:-1;left:24px;top:18px;width:180px;height:46px;background:#422360}
  page.set_document(html, css=[css])
  let dl = page.ensure_layout()
  assert_eq(dl.hit_test_id(50, 35), Some("tile"))
  assert_eq(page.wheel_target(50, 35), 4)
  assert_eq(dl.hit_test_id(90, 35), Some("base"))
  assert_eq(page.wheel_target(90, 35), 1)
  assert_true(!dl.cmds.any(fn(c) { c.op == 1 && (c.rgba >> 8) == 0x422360U }))
  assert_eq(page.wheel(50, 35, 0, 38), Some(2))
  assert_true(page.ensure_layout().hit_test_id(50, 35) != Some("tile"))
  assert_eq(page.committed_scroll(2), Some((320.0, 190.0, 0.0, 38.0)))
}

///|
test "a visible descendant can opt back in under a visibility-hidden clip" {
  let page = LiveDomLayout::new(320, 240)
  let html =
    #|<article id="base" data-crater-domid="1"><main id="hidden" data-crater-domid="2"><aside id="tile" data-crater-domid="3"></aside></main></article>
  let css =
    #|body{margin:0}article{width:220px;height:160px}
    #|main{position:relative;width:90px;height:80px;overflow:hidden;visibility:hidden;background:#bf2834}
    #|aside{position:absolute;left:24px;top:18px;width:120px;height:48px;background:#422360}
  for show in [false, true] {
    let extra = if show { "aside{visibility:visible}" } else { "" }
    page.set_document(html, css=[css + extra])
    let dl = page.ensure_layout()
    assert_eq(dl.hit_test_id(48, 35), if show { Some("tile") } else { Some("base") })
    assert_eq(page.wheel_target(48, 35), if show { 3 } else { 1 })
    assert_eq(dl.hit_test_id(12, 35), Some("base"))
    assert_eq(dl.hit_test_id(91, 35), Some("base"))
    assert_true(!dl.cmds.any(fn(c) { c.op == 1 && c.rgba == 0xbf2834ffU }))
    assert_eq(dl.cmds.any(fn(c) { c.op == 1 && c.rgba == 0x422360ffU }), show)
  }
}

///|
test "visible frame probes and transparent hit targets follow different CSS rules" {
  let page = LiveDomLayout::new(340, 240)
  let html =
    #|<main id="outer"><div id="panel">a<span id="child">b</span></div></main>
  let css =
    #|body{margin:0}main{width:260px;height:160px}div{width:160px;height:84px}span{display:block;width:128px;height:40px}
  let keys = Map([("outer", true), ("panel", false), ("child", false)])
  for (parent, child, panel_visible, child_visible, hit) in [
    ("visibility:hidden", "inherit", false, false, false),
    ("visibility:hidden", "visible", false, true, true),
    ("visibility:collapse", "initial", false, true, true),
    ("display:contents;visibility:hidden", "visible", false, true, true),
    ("display:contents;visibility:hidden", "unset", false, false, false),
    ("opacity:0", "visible", false, false, true),
    ("opacity:0.0001", "visible", true, true, true),
  ] {
    page.set_document(html, css=[css + "div{\{parent}}span{visibility:\{child}}"])
    let rows = page.prepare_frame_probes(keys, []).stringify()
    assert_true(rows.contains("\"text\":\"ab\""))
    assert_eq(rows.contains("\"id\":\"panel\""), panel_visible)
    assert_eq(rows.contains("\"id\":\"child\""), child_visible)
    let dl = page.ensure_layout()
    assert_eq(dl.hit_test_id(10, 30) == Some("child"), hit)
  }
}

///|
test "hidden control chrome, input runs and ordered markers leave no visible ink" {
  let page = LiveDomLayout::new(320, 240)
  let css =
    #|body{margin:0}main{width:168px;height:90px;overflow:auto}section{height:180px}
    #|input{display:block;width:130px;height:30px;font:15px/20px sans-serif}
    #|main::-webkit-scrollbar{width:10px;height:10px}
  for (html, selector) in [
    ("<input value='field'>", "input"),
    ("<main><section></section></main>", "main"),
    ("<ol><li>item</li></ol>", "ol"),
    ("<article>plain text<br><div>other</div></article>", "article"),
  ] {
    page.set_document(html, css=[css + selector + "{visibility:hidden}"])
    let dl = page.ensure_layout()
    assert_true(dl.cmds.all(fn(c) { c.op == 3 || c.op == 4 }))
    assert_eq(dl.text_pool.length(), 0)
    assert_true(dl.boxes.all(b => b.tag != "scrollbar"))
  }
}

///|
test "the document canvas stays behind a negative child while a body with its own color covers it" {
  let page = LiveDomLayout::new(320, 240)
  let html =
    #|<!doctype html><html><head></head><body id="base" data-crater-domid="1"><section id="tile" data-crater-domid="2"></section></body></html>
  let css =
    #|body{margin:24px 12px;width:120px;height:80px;background:#813547}
    #|section{position:fixed;left:0;top:0;width:210px;height:160px;z-index:-1;background:#422360}
  for painted in [false, true] {
    let root = if painted { "html{background:#4db6a9}" } else { "" }
    page.set_document(html, css=[css + root])
    let dl = page.ensure_layout()
    let fills = dl.cmds.filter(fn(c) { c.op == 1 })
    assert_eq((fills[0].w, fills[0].h), (320.0, 240.0))
    assert_eq(fills[0].rgba, if painted { 0x4db6a9ffU } else { 0x813547ffU })
    assert_eq(fills[1].rgba, 0x422360ffU)
    if painted {
      assert_eq(fills.length(), 3)
      assert_eq(fills[2].rgba, 0x813547ffU)
      assert_eq((fills[2].x, fills[2].y), (12.0, 24.0))
      assert_eq((fills[2].w, fills[2].h), (120.0, 80.0))
    } else {
      assert_eq(fills.length(), 2)
    }
    assert_eq(dl.hit_test_id(18, 31), Some("base"))
    assert_eq(page.wheel_target(5, 8), 2)
  }
}

///|
test "body background propagates across a transparent html wrapper exactly once" {
  let page = LiveDomLayout::new(320, 240)
  let html =
    #|<!doctype html><html><head></head><body id="card" data-crater-domid="1"></body></html>
  for skin in ["", "border:3px solid transparent", "width:240px"] {
    for mode in ["", "opacity:0", "visibility:hidden"] {
      let css = "html{\{skin}}body{margin:12px;width:120px;height:60px;background:#813547;\{mode}}"
      page.set_document(html, css=[css])
      let dl = page.ensure_layout()
      let fills = dl.cmds.filter(fn(c) { c.op == 1 && c.rgba == 0x813547ffU })
      assert_eq(fills.length(), 1)
      assert_eq((fills[0].x, fills[0].y), (0.0, 0.0))
      assert_eq((fills[0].w, fills[0].h), (320.0, 240.0))
      assert_eq(dl.hit_test_id(20, 23), if mode == "visibility:hidden" { None } else { Some("card") })
    }
  }
}

///|
test "root opacity covers the canvas and content together without disabling input" {
  let page = LiveDomLayout::new(320, 240)
  let html =
    #|<!doctype html><html><head></head><body id="base" data-crater-domid="1"><aside id="tile" data-crater-domid="2"></aside></body></html>
  for bg in ["", "background:#4db6a9"] {
    page.set_document(html, css=[
      "html{opacity:0;\{bg}}body{margin:0;background:#813547}aside{width:120px;height:60px;background:#422360}",
    ])
    let dl = page.ensure_layout()
    assert_true(dl.cmds.all(fn(c) { c.op == 3 || c.op == 4 }))
    assert_eq(dl.hit_test_id(10, 30), Some("tile"))
    assert_eq(page.wheel_target(10, 30), 2)
  }
}

///|
test "pointer hit and wheel use the same inherited value across display contents" {
  let page = LiveDomLayout::new(320, 240)
  let html =
    #|<article id="base" data-crater-domid="1"><section><aside id="tile" data-crater-domid="2"></aside></section></article>
  let css =
    #|body{margin:0}article{--off:none;--on:auto;position:relative;width:210px;height:120px}
    #|section{display:contents}aside{position:absolute;left:20px;top:10px;width:44px;height:65px}
    #|aside::after{content:'';position:absolute;left:55px;top:0;width:75px;height:50px}
  for (rule, box, generated) in [
    ("section{pointer-events:var(--off)}", false, false),
    ("section{pointer-events:none}aside{pointer-events:inherit}", false, false),
    ("section{pointer-events:none}aside{pointer-events:var(--on)}", true, true),
    ("section{pointer-events:none}aside::after{pointer-events:initial}", false, true),
    ("aside{pointer-events:NONE}aside::after{pointer-events:unset}", false, false),
    ("aside::after{pointer-events:var(--missing, none)}", true, false),
  ] {
    page.set_document(html, css=[css + rule])
    let dl = page.ensure_layout()
    for (x, active) in [(40.0, box), (95.0, generated)] {
      assert_eq(dl.hit_test_id(x, 35), Some(if active { "tile" } else { "base" }))
      assert_eq(page.wheel_target(x, 35), if active { 2 } else { 1 })
    }
  }
}

///|
test "a generated box inherits hidden visibility through its host unless it opts in" {
  let page = LiveDomLayout::new(320, 240)
  let html =
    #|<article id="base" data-crater-domid="1"><section><aside id="tile" data-crater-domid="2"></aside></section></article>
  let css =
    #|body{margin:0}article{position:relative;width:210px;height:120px}
    #|section{visibility:hidden}aside{position:absolute;left:20px;top:10px;width:44px;height:65px}
    #|aside::before{content:'';position:absolute;left:55px;top:0;width:75px;height:50px;background:#422360}
  for shown in [false, true] {
    let rule = if shown { "aside:before{visibility:visible}" } else { "" }
    page.set_document(html, css=[css + rule])
    let dl = page.ensure_layout()
    assert_eq(dl.hit_test_id(95, 35), Some(if shown { "tile" } else { "base" }))
    assert_eq(page.wheel_target(95, 35), if shown { 2 } else { 1 })
    assert_eq(dl.cmds.any(fn(c) { c.op == 1 && c.rgba == 0x422360ffU }), shown)
  }
}

///|
test "pointer policy belongs to one layout node even when author ids repeat" {
  let page = LiveDomLayout::new(320, 240)
  let html =
    #|<main id="floor" data-crater-domid="1"><div id="same" data-crater-domid="2" style="pointer-events:none"></div><div id="same" data-crater-domid="3"></div></main>
  page.set_document(html, css=["body{margin:0}main{width:200px;height:100px}div{height:40px}"])
  let dl = page.ensure_layout()
  assert_eq(dl.hit_test_id(35, 20), Some("floor"))
  assert_eq(page.wheel_target(35, 20), 1)
  assert_eq(dl.hit_test_id(35, 60), Some("same"))
  assert_eq(page.wheel_target(35, 60), 3)
}

///|
test "point queries return each clipped layer once in front-to-back order" {
  let page = LiveDomLayout::new(320, 240)
  let html =
    #|<!doctype html><html><body><article data-crater-domid="1"></article><main data-crater-domid="2"><section data-crater-domid="3"></section><aside data-crater-domid="4"></aside></main></body></html>
  page.set_document(html, css=[
    "body{margin:0;height:200px}article{position:absolute;top:0;left:0;width:260px;height:120px;z-index:-1}",
    "main{position:relative;overflow:hidden;width:90px;height:80px}section{height:200px}",
    "aside{position:absolute;left:10px;top:10px;width:190px;height:45px;opacity:0}",
    "aside::after{content:'';position:absolute;top:0;left:0;width:50px;height:30px}",
  ])
  assert_eq(page.committed_point_targets(25, 25, true), [])
  page.ensure_geometry()
  let count = page.layout_pass_count()
  assert_eq(page.committed_point_targets(25, 25, true), [4, 3, 2, -2, 1, -1])
  assert_eq(page.committed_point_targets(25, 25, false), [4])
  assert_eq(page.committed_point_targets(150, 25, true), [-2, 1, -1])
  assert_eq(page.committed_point_targets(90, 25, false), [-2])
  assert_eq(page.committed_point_targets(9, 25, false), [3])
  assert_eq(page.committed_point_targets(9.016, 25, false), [4])
  assert_eq(page.committed_point_targets(319.5, 25, true), [])
  assert_eq(page.committed_point_targets(319, 220, true), [-1])
  assert_eq(page.layout_pass_count(), count)
  page.request_scroll(2, 0, 200)
  page.ensure_geometry()
  assert_eq(page.committed_point_targets(25, 25, true), [3, 2, -2, 1, -1])
}

///|
test "point queries distinguish hidden document roots and transparent hit surfaces" {
  let html =
    #|<!doctype html><html><body><div data-crater-domid="1"></div></body></html>
  let page = LiveDomLayout::new(320, 240)
  for (css, first, stack) in [
    ("html{display:none}", [], [-1]),
    ("body{display:none}", [-1], [-1]),
    ("body{pointer-events:none}", [-1], [-1]),
    ("body{visibility:hidden}div{visibility:visible}", [1], [1, -1]),
    ("div{opacity:0}", [1], [1, -2, -1]),
  ] {
    page.set_document(html, css=["body{margin:0}div{height:50px}", css])
    page.ensure_geometry()
    assert_eq(page.committed_point_targets(12, 12, false), first)
    assert_eq(page.committed_point_targets(12, 12, true), stack)
  }
}

///|
test "document point queries never expose synthetic root or body IDs" {
  let page = LiveDomLayout::new(320, 240)
  let html =
    #|<!doctype html><html><body id="surface"><div data-crater-domid="55"></div></body></html>
  page.set_document(html, css=[
    "html{background:white;pointer-events:auto}body{margin:0;height:140px;pointer-events:auto}",
    "div{height:40px}body::before{content:'';position:absolute;inset:0 auto auto 0;width:40px;height:40px}",
  ])
  page.ensure_geometry()
  assert_eq(page.committed_point_targets(15, 15, false), [-2])
  assert_eq(page.committed_point_targets(15, 15, true), [-2, 55, -1])
  assert_eq(page.committed_point_targets(55, 65, true), [-2, -1])
  assert_eq(page.committed_point_targets(55, 175, true), [-1])
}

///|
test "page bars reflow both axes, pin fixed boxes and release a clamped scroll on shrink" {
  let page = LiveDomLayout::new(660, 400)
  let html =
    #|<!doctype html><html><body><main data-crater-domid="1"></main><aside data-crater-domid="2"></aside><div data-crater-domid="3"></div></body></html>
  let base =
    #|html,body{margin:0}main{height:20px}aside{position:fixed;right:0;top:40px;width:8px;height:20px}
  for (css, x, main, pin, metrics) in [
    ("div{height:381px;width:100px}", 0, 645, 637, "[[-1,0,1,645,400,645,401]]"),
    ("div{height:400px;width:650px}", 0, 645, 637, "[[-1,5,35,645,385,650,420]]"),
    ("body{overflow:auto}div{height:400px;width:650px}", 0, 645, 637, "[[-1,5,35,645,385,650,420]]"),
    ("html{scrollbar-width:thin}div{height:400px;width:650px}", 0, 650, 642, "[[-1,0,20,650,400,650,420]]"),
    ("html{scrollbar-width:none}div{height:410px;width:670px}", 0, 660, 652, "[[-1,10,30,660,400,670,430]]"),
    ("html{overflow:scroll}", 0, 645, 637, "[[-1,0,0,645,385,645,385]]"),
    ("html{scrollbar-gutter:stable both-edges}", 15, 630, 637, "[[-1,0,0,660,400,630,400]]"),
    ("div{height:80px;width:60px}", 0, 660, 652, "[[-1,0,0,660,400,660,400]]"),
  ] {
    page.set_document(html, css=[base, css])
    page.ensure_geometry()
    guard page.committed_bounds(1) is Some(a) else { fail("missing header") }
    assert_eq((a.x + page.scroll_x, a.width), (x.to_double(), main.to_double()))
    page.request_scroll(-1, 4000, 4000)
    page.ensure_geometry()
    guard page.committed_bounds(2) is Some(b) else { fail("missing fixed box") }
    assert_eq((b.x, b.y), (pin.to_double(), 40.0))
    assert_eq(page.scroll_metrics().stringify(), metrics)
  }
}

///|
test "point queries exclude page bars on either axis and use the usable width for stable slots" {
  let page = LiveDomLayout::new(660, 400)
  let html =
    #|<!doctype html><html><body><main data-crater-domid="1"></main></body></html>
  let base = "html,body{margin:0}main{width:670px;height:430px}"
  page.set_document(html, css=[base])
  page.ensure_geometry()
  assert_eq(page.committed_point_targets(644, 384, false), [1])
  assert_eq(page.committed_point_targets(645, 384, false), [])
  assert_eq(page.committed_point_targets(644, 385, true), [])
  page.set_document(html, css=[base, "html{scrollbar-gutter:stable both-edges}"])
  page.ensure_geometry()
  assert_eq(page.committed_point_targets(0, 0, false), [-1])
  assert_eq(page.committed_point_targets(15, 0, false), [1])
  assert_eq(page.committed_point_targets(629, 0, false), [1])
  assert_eq(page.committed_point_targets(630, 0, false), [])
}

///|
test "static and live scrollbar selectors agree without rewriting CSS strings" {
  let html =
    #|<!doctype html><html><head><style>html,body{margin:0}#doc{width:670px;height:420px}html::-webkit-scrollbar{width:6px;height:8px}</style></head><body><main data-crater-domid="1" id="doc"></main></body></html>
  let page = LiveDomLayout::new(660, 400)
  page.set_document(html)
  page.ensure_geometry()
  assert_eq(page.committed_viewport_client(), (654.0, 392.0))
  assert_eq(page.committed_point_targets(653, 391, false), [1])
  assert_eq(page.committed_point_targets(654, 391, false), [])
  let hidden =
    #|<!doctype html><html><head><style>html,body{margin:0}main{width:670px;height:420px}body::-webkit-scrollbar{display:none}</style></head><body><main data-crater-domid="1"></main></body></html>
  page.set_document(hidden)
  page.ensure_geometry()
  assert_eq(page.committed_viewport_client(), (660.0, 400.0))
  assert_eq(page.wheel(45, 42, 0, 120), Some(-1))
  page.ensure_geometry()
  assert_eq(page.scroll_y, 20.0)
  let literal =
    #|<!doctype html><html><head><style>html,body{margin:0}main{height:420px}/* ::-webkit-scrollbar{display:none} */main{--literal:"html::-webkit-scrollbar"}</style><script>const s='html::-webkit-scrollbar{display:none}'</script></head><body><main></main></body></html>
  let doc = parse_layout_document(literal)
  assert_eq(doc.stylesheets, @html.parse_document(literal).stylesheets)
  page.set_document(literal)
  page.ensure_geometry()
  assert_eq(page.committed_viewport_client(), (645.0, 400.0))
}

///|
test "a mirrored gutter offsets native input independently of the DOM query width" {
  let html =
    #|<!doctype html><html><body><main data-crater-domid="1" id="note"></main><aside id="pin" data-crater-domid="2"></aside></body></html>
  let page = LiveDomLayout::new(660, 400)
  page.set_document(html, css=[
    "html,body{margin:0}html{scrollbar-gutter:stable both-edges}main{height:420px}",
    "#pin{position:fixed;top:40px;right:0;width:8px;height:20px;background:red}",
  ])
  let dl = page.ensure_layout()
  assert_eq(page.committed_point_targets(642, 44, false), [])
  assert_eq(dl.hit_test_id(642, 44), Some("pin"))
  assert_eq(page.wheel_target(642, 44), 2)
  assert_eq(page.wheel(642, 44, 0, 120), Some(-1))
  assert_eq(page.ensure_layout().hit_test_id(642, 44), Some("pin"))
  assert_eq(page.scroll_y, 20.0)
}

///|
test "horizontal RTL ports measure positive sizes, hit real children and chain at the left edge" {
  let html =
    #|<!doctype html><html dir="RTL"><body><main data-crater-domid="1"><div id="lane" data-crater-domid="2"><aside id="chip" data-crater-domid="3"></aside></div></main><footer></footer></body></html>
  let css =
    #|html,body{margin:0}main{overflow:auto;width:220px;height:90px}div{width:430px;height:30px}aside{width:40px;height:24px;background:red}footer{width:830px;height:30px}
  let page = LiveDomLayout::new(660, 400)
  page.set_document(html, css=[css])
  let dl = page.ensure_layout()
  assert_eq(page.committed_scroll(-1), Some((830.0, 385.0, 0.0, 0.0)))
  assert_eq(page.committed_scroll(1), Some((430.0, 75.0, 0.0, 0.0)))
  assert_eq(scrolled_box(page, "lane").x, 230.0)
  assert_eq(scrolled_box(page, "chip").x, 620.0)
  assert_eq(dl.hit_test_id(625, 12), Some("chip"))
  let before = page.reflow_count()
  assert_eq(page.wheel(625, 12, -37, 0), Some(1))
  ignore(page.ensure_layout())
  assert_eq(page.committed_scroll(1), Some((430.0, 75.0, -37.0, 0.0)))
  assert_eq(page.wheel_target(625, 12), 2)
  assert_eq(page.wheel_target(659, 12), 3)
  assert_eq(page.wheel(625, 12, -999, 0), Some(1))
  ignore(page.ensure_layout())
  assert_eq(scrolled_box(page, "lane").x, 440.0)
  assert_eq(page.wheel(625, 12, -45, 0), Some(-1))
  ignore(page.ensure_layout())
  assert_eq(page.committed_scroll(-1), Some((830.0, 385.0, -45.0, 0.0)))
  assert_eq(scrolled_box(page, "lane").x, 485.0)
  assert_eq(page.reflow_count(), before)
  page.request_scroll(-1, 1000, 0)
  page.request_scroll(1, 1000, 0)
  ignore(page.ensure_layout())
  assert_eq(scrolled_box(page, "chip").x, 620.0)
}

///|
test "RTL aligns to the right padding edge, tracks left overflow and resets on shrink" {
  let html =
    #|<main data-crater-domid="5" dir="rtl"><article id="strip" data-crater-domid="6"></article></main>
  let css =
    #|body{margin:0}main{border:2px solid red;padding:0 7px 0 13px;overflow:auto;width:220px;height:90px}article{width:430px;height:30px}
  let page = LiveDomLayout::new(660, 400)
  page.set_document(html, css=[css])
  page.request_scroll(5, -999, 0)
  ignore(page.ensure_layout())
  assert_eq(page.committed_scroll(5), Some((450.0, 75.0, -210.0, 0.0)))
  assert_eq(scrolled_box(page, "strip").x, 15.0)
  page.set_document(html, css=[css, "article{width:110px}"])
  ignore(page.ensure_layout())
  assert_eq(page.committed_scroll(5), Some((240.0, 90.0, 0.0, 0.0)))
  assert_eq(scrolled_box(page, "strip").x, 125.0)
  page.set_document(html, css=[css, "main{direction:ltr}"])
  page.request_scroll(5, -500, 0)
  ignore(page.ensure_layout())
  assert_eq(page.committed_scroll(5), Some((450.0, 75.0, 0.0, 0.0)))
  assert_eq(scrolled_box(page, "strip").x, 15.0)
}

///|
test "revealing a negative inline edge uses the signed range of its own port" {
  let html =
    #|<main data-crater-domid="1"><div><aside data-crater-domid="3"></aside></div></main>
  let css =
    #|body{margin:0}main{direction:rtl;overflow:auto;width:220px;height:90px}div{position:relative;width:430px;height:30px}aside{position:absolute;left:2px;width:40px;height:24px}
  let page = LiveDomLayout::new(660, 400)
  page.set_document(html, css=[css])
  let query = page.scroll_into_view_offsets(3, "nearest", "nearest", true)
  assert_eq(query.stringify(), "[[1,-208,0]]")
  page.request_scroll(1, -208, 0)
  assert_eq(page.scroll_into_view_offsets(3, "nearest", "nearest", true).stringify(), "[]")
  assert_eq(page.scroll_into_view_offsets(3, "nearest", "start", true).stringify(), "[[1,-210,0]]")
}

///|
test "direction rules do not disable the physical margin and padding cascade" {
  let html =
    #|<main><div id="row"></div><aside id="next"></aside></main><article id="frame"></article>
  let css =
    #|body{margin:0;--inset:3px}main{width:280px;display:flex;flex-direction:column}div,aside{height:20px}#row{margin:0 calc(var(--inset) + 1px) 6px}#row{margin-block:0 7px}#row{margin-right:11px}article{width:120px;height:40px;border-inline:2px solid red;padding:1px 12px 3px 2px}article{padding-left:4px}
  for rtl in [false, true] {
    let page = LiveDomLayout::new(660, 400)
    page.set_document(html, css=[css, if rtl { "body{direction:rtl}" } else { "body{direction:ltr}" }])
    let row = scrolled_box(page, "row")
    let next = scrolled_box(page, "next")
    let frame = scrolled_box(page, "frame")
    assert_eq(row.x, if rtl { 384.0 } else { 4.0 })
    assert_eq(row.width, 265.0)
    assert_eq(next.y, 27.0)
    assert_eq(frame.x, if rtl { 520.0 } else { 0.0 })
    assert_eq((frame.width, frame.height), (140.0, 44.0))
  }
}

///|
test "reveal aligns to the same physical target edge through opposite-direction ancestors" {
  let html =
    #|<main data-crater-domid="1"><div><aside data-crater-domid="3"></aside></div></main><footer></footer>
  let css =
    #|body{margin:0}main{direction:rtl;overflow:auto;width:220px;height:90px}div{width:430px;height:30px}aside{width:40px;height:24px}footer{width:830px;height:30px}
  let page = LiveDomLayout::new(660, 400)
  page.set_document(html, css=[css])
  assert_eq(page.scroll_into_view_offsets(3, "nearest", "start", false).stringify(), "[]")
  assert_eq(page.scroll_into_view_offsets(3, "nearest", "end", false).stringify(), "[[-1,170,0]]")
  page.set_document(html, css=[css, "html{direction:rtl}main{direction:ltr}"])
  assert_eq(page.scroll_into_view_offsets(3, "nearest", "start", false).stringify(), "[]")
  assert_eq(page.scroll_into_view_offsets(3, "nearest", "end", false).stringify(), "[[-1,-170,0]]")
}

///|
test "row-reverse flips the range independently of the inherited direction" {
  let html =
    #|<main data-crater-domid="1"><div id="lane" data-crater-domid="2"><aside id="mark" data-crater-domid="3"></aside></div></main>
  let css =
    #|body{margin:0}main{width:200px;height:86px;overflow:auto;display:flex;flex-direction:row-reverse}div{flex:none;width:300px;height:40px}aside{width:24px;height:18px;background:red}
  for rtl in [false, true] {
    let page = LiveDomLayout::new(660, 400)
    page.set_document(html, css=[css, if rtl { "html{direction:rtl}" } else { "" }])
    ignore(page.ensure_layout())
    let x = if rtl { 625.0 } else { 15.0 }
    let delta = if rtl { 100.0 } else { -100.0 }
    assert_eq(page.committed_scroll(1), Some((300.0, 71.0, 0.0, 0.0)))
    assert_eq(scrolled_box(page, "lane").x, if rtl { 460.0 } else { -100.0 })
    let reflows = page.reflow_count()
    assert_eq(page.wheel(x, 8, delta * 2, 0), Some(1))
    let dl = page.ensure_layout()
    assert_eq(page.committed_scroll(1), Some((300.0, 71.0, delta, 0.0)))
    assert_eq(scrolled_box(page, "lane").x, if rtl { 360.0 } else { 0.0 })
    let hit = if rtl { 650.0 } else { 8.0 }
    assert_eq(dl.hit_test_id(hit, 8), Some("mark"))
    assert_eq(page.wheel_target(hit, 8), 3)
    assert_eq(page.reflow_count(), reflows)
    page.request_scroll(1, -delta, 0)
    ignore(page.ensure_layout())
    assert_eq(page.committed_scroll(1), Some((300.0, 71.0, 0.0, 0.0)))
  }
}

///|
test "relative positioning preserves the original flow and the shifted border" {
  let html =
    #|<main data-crater-domid="1"><div id="lane" data-crater-domid="2"></div></main>
  let css =
    #|body{margin:0}main{width:200px;height:86px;overflow:auto}div{width:300px;height:40px;position:relative}
  let page = LiveDomLayout::new(660, 400)
  page.set_document(html, css=[css, "main{border:1px solid red;padding:3px 8px 7px 13px}div{left:-18px}"])
  ignore(page.ensure_layout())
  assert_eq(page.committed_scroll(1), Some((321.0, 81.0, 0.0, 0.0)))
  assert_eq(scrolled_box(page, "lane").x, -4.0)
  page.set_document(html, css=[css, "div{right:14px;transform:translateX(-32px)}"])
  ignore(page.ensure_layout())
  assert_eq(page.committed_scroll(1), Some((300.0, 71.0, 0.0, 0.0)))
  assert_eq(scrolled_box(page, "lane").x, -46.0)
  page.set_document(html, css=[css, "html{direction:rtl}div{left:-12px;right:-14px}"])
  ignore(page.ensure_layout())
  assert_eq(page.committed_scroll(1), Some((300.0, 71.0, 0.0, 0.0)))
  assert_eq(scrolled_box(page, "lane").x, 374.0)
}

///|
test "RTL explicit grid columns start at the right and keep empty tracks" {
  let html =
    #|<main data-crater-domid="1"><div id="item" data-crater-domid="2"></div></main>
  let css =
    #|html{direction:rtl}body{margin:0}main{width:200px;height:86px;overflow:auto;display:grid;grid-template-columns:90px 178px;column-gap:8px}div{width:80px;height:40px}
  for (rule, x) in [("", 580.0), ("div{grid-column:2}", 482.0)] {
    let page = LiveDomLayout::new(660, 400)
    page.set_document(html, css=[css, rule])
    ignore(page.ensure_layout())
    assert_eq(page.committed_scroll(1), Some((276.0, 71.0, 0.0, 0.0)))
    assert_eq(scrolled_box(page, "item").x, x)
    page.request_scroll(1, -900.0, 0)
    ignore(page.ensure_layout())
    assert_eq(page.committed_scroll(1), Some((276.0, 71.0, -76.0, 0.0)))
    assert_eq(scrolled_box(page, "item").x, x + 76)
  }
}

///|
test "overflow before a grid track does not shift its contents or extend the far edge" {
  let html =
    #|<main data-crater-domid="1"><div id="item" data-crater-domid="2"></div></main>
  let css =
    #|body{margin:0}main{width:720px;height:86px;overflow:auto;display:grid;grid-template-columns:330px}div{width:860px;height:40px}
  for (rule, x) in [("end", -530.0), ("center", -265.0)] {
    let page = LiveDomLayout::new(900, 400)
    page.set_document(html, css=[css, "div{justify-self:" + rule + "}"])
    ignore(page.ensure_layout())
    assert_eq(page.committed_scroll(1), Some((720.0, 86.0, 0.0, 0.0)))
    assert_eq(scrolled_box(page, "item").x, x)
  }
}

///|
test "a column-reverse port scrolls upward and keeps its own wheel and click targets" {
  let html =
    #|<main data-crater-domid="1"><div id="lane" data-crater-domid="2"><aside id="mark" data-crater-domid="3"></aside></div></main>
  let css =
    #|body{margin:0}main{width:200px;height:164px;overflow:auto;display:flex;flex-direction:column-reverse}div{flex:none;width:144px;height:286px;position:relative}aside{position:absolute;left:4px;top:6px;width:50px;height:24px;background:red}
  let page = LiveDomLayout::new(660, 400)
  page.set_document(html, css=[css])
  ignore(page.ensure_layout())
  assert_eq(page.committed_scroll(1), Some((185.0, 286.0, 0.0, 0.0)))
  assert_eq(scrolled_box(page, "lane").y, -122.0)
  assert_eq(page.scroll_into_view_offsets(3, "nearest", "nearest", true).stringify(), "[[1,0,-116]]")
  let before = page.reflow_count()
  assert_eq(page.wheel(22, 14, 0, 120), None)
  assert_eq(page.wheel(22, 14, 0, -120), Some(1))
  let dl = page.ensure_layout()
  assert_eq(scrolled_box(page, "lane").y, -2.0)
  assert_eq(dl.hit_test_id(22, 14), Some("mark"))
  assert_eq(page.wheel_target(22, 14), 3)
  assert_eq(page.wheel(22, 14, 0, -120), Some(1))
  ignore(page.ensure_layout())
  assert_eq(page.committed_scroll(1), Some((185.0, 286.0, 0.0, -122.0)))
  assert_eq(page.wheel(22, 14, 0, -1), None)
  assert_eq(page.reflow_count(), before)
  page.set_document(html, css=[css, "div{height:70px}"])
  ignore(page.ensure_layout())
  assert_eq(page.committed_scroll(1), Some((200.0, 164.0, 0.0, 0.0)))
  assert_eq(scrolled_box(page, "lane").y, 94.0)
}

///|
test "a reversed flex scroll range preserves the border, relative flow and negative overflow" {
  let html =
    #|<main data-crater-domid="1"><div id="lane" data-crater-domid="2"><aside data-crater-domid="3"></aside></div></main>
  let css =
    #|body{margin:0}main{display:flex;flex-direction:column-reverse;overflow:auto;width:200px;height:164px}div{position:relative;flex:none;width:144px;height:286px}aside{height:18px}
  for (rule, w, h, extent) in [
    ("main{padding:8px 6px 4px 12px;border:2px solid red}",203.0,176.0,298.0),
    ("div{margin:7px 9px 11px 8px}",185.0,164.0,304.0),
    ("div{top:-18px}",185.0,164.0,304.0),
    ("div{bottom:-18px}",185.0,164.0,286.0),
    ("div{transform:translateY(-22px)}",185.0,164.0,308.0),
    ("aside{position:absolute;top:-24px}",185.0,164.0,310.0),
    ("main{flex-direction:row;flex-wrap:wrap-reverse;overflow:hidden}",200.0,164.0,286.0),
  ] {
    let page = LiveDomLayout::new(660,400)
    page.set_document(html, css=[css,rule])
    page.request_scroll(1,0,-500)
    ignore(page.ensure_layout())
    assert_eq(page.committed_scroll(1),Some((w,extent,0.0,h-extent)))
    page.request_scroll(1,0,500)
    ignore(page.ensure_layout())
    assert_eq(page.committed_scroll(1),Some((w,extent,0.0,0.0)))
  }
}

///|
test "the bottom origin stops at the start of a nested column and chains the next wheel" {
  let html =
    #|<section data-crater-domid="1"><main data-crater-domid="2"><div data-crater-domid="3"></div></main><footer></footer></section>
  let css =
    #|body{margin:0}section{width:280px;height:190px;overflow:auto}main{display:flex;flex-direction:column-reverse;overflow:auto;width:200px;height:164px}div{flex:none;width:144px;height:286px}footer{height:360px}
  let page = LiveDomLayout::new(660, 400)
  page.set_document(html, css=[css])
  page.request_scroll(1,0,35)
  ignore(page.ensure_layout())
  assert_eq(page.wheel(12, 18, 0, -200), Some(2))
  ignore(page.ensure_layout())
  assert_eq(page.committed_scroll(2), Some((185.0,286.0,0.0,-122.0)))
  assert_eq(page.committed_scroll(1), Some((265.0,524.0,0.0,35.0)))
  assert_eq(page.wheel(12, 18, 0, -120), Some(1))
  ignore(page.ensure_layout())
  assert_eq(page.committed_scroll(1), Some((265.0,524.0,0.0,0.0)))
}
///|
test "a wrapping flex port reserves the bar inside its declared box on every block pass" {
  let html =
    #|<main><div id="box" data-crater-domid="2"><div id="lane" data-crater-domid="3"></div></div></main>
  let sheet =
    #|body{margin:0}main{width:480px;height:196px;padding:8px;align-items:start}#box{display:flex;flex-wrap:wrap;padding:4px 13px 8px 7px;border:2px solid red;width:200px;height:86px;overflow:auto}#lane{flex:none;width:300px;height:40px}
  for display in ["flex", "grid", "flow-root", "block"] {
    let page = LiveDomLayout::new(660, 400)
    page.set_document(html, css=[sheet, "main{display:\{display}}"])
    ignore(page.ensure_layout())
    let port = scrolled_box(page, "box")
    assert_eq((port.x, port.y, port.width, port.height), (8.0, 8.0, 224.0, 102.0))
    guard page.committed_geometry(2) is Some(b) else { fail("missing geometry") }
    assert_eq((b.client_width, b.client_height), (220.0, 83.0))
    let before = page.reflow_count()
    assert_eq(page.wheel(31, 17, 120, 0), Some(2))
    ignore(page.ensure_layout())
    assert_eq(page.committed_scroll(2), Some((320.0, 83.0, 100.0, 0.0)))
    assert_eq(scrolled_box(page, "lane").x, -83.0)
    assert_eq(page.reflow_count(), before)
  }
}

///|
test "a border-box wrapping column keeps reversed overflow inside both forced bars" {
  let html =
    #|<div id="box" data-crater-domid="2"><div id="lane" data-crater-domid="3"></div></div>
  let css =
    #|body{margin:0}#box{display:flex;flex-direction:column;flex-wrap:wrap-reverse;box-sizing:border-box;padding:4px 13px 8px 7px;border:2px solid red;width:200px;height:86px;overflow:scroll}#lane{flex:none;width:300px;height:40px}
  let page = LiveDomLayout::new(660, 400)
  page.set_document(html, css=[css])
  ignore(page.ensure_layout())
  let port = scrolled_box(page, "box")
  assert_eq((port.width, port.height), (200.0, 86.0))
  guard page.committed_geometry(2) is Some(b) else { fail("missing geometry") }
  assert_eq((b.client_left, b.client_width, b.client_height), (2.0, 181.0, 67.0))
  assert_eq(scrolled_box(page, "lane").x, -130.0)
  page.request_scroll(2, -500, 0)
  ignore(page.ensure_layout())
  assert_eq(page.committed_scroll(2), Some((320.0, 67.0, -139.0, 0.0)))
  assert_eq(scrolled_box(page, "lane").x, 9.0)
}

///|
test "a single space-between item stays at the reversed flex start" {
  let html =
    #|<main data-crater-domid="1"><div id="lane" data-crater-domid="2"></div></main>
  let css =
    #|body{margin:0}main{display:flex;flex-direction:column-reverse;justify-content:space-between;width:200px;height:164px;overflow:auto}div{flex:none;width:144px;height:80px}
  let page = LiveDomLayout::new(660, 400)
  page.set_document(html, css=[css])
  ignore(page.ensure_layout())
  assert_eq(scrolled_box(page, "lane").y, 84.0)
  assert_eq(page.committed_point_targets(10, 120, false), [2])
  assert_eq(page.committed_point_targets(10, 24, false), [1])
}
///|
test "a reversed flex port keeps both endpoints when centered items start between pixels" {
  let html =
    #|<main data-crater-domid="1"><div id="lane" data-crater-domid="2"></div></main>
  let css =
    #|body{margin:0}main{display:flex;flex-direction:column-reverse;justify-content:center;width:200px;height:164px;overflow:scroll}div{flex:none;width:144px;height:286px}
  let page = LiveDomLayout::new(660, 400)
  page.set_document(html, css=[css])
  ignore(page.ensure_layout())
  assert_eq(page.committed_scroll(1), Some((185.0, 218.0, 0.0, 0.0)))
  assert_eq(scrolled_box(page, "lane").y, -68.5)
  let before = page.reflow_count()
  assert_eq(page.wheel(31, 15, 0, 120), Some(1))
  ignore(page.ensure_layout())
  assert_eq(page.committed_scroll(1), Some((185.0, 218.0, 0.0, 1.0)))
  assert_eq(scrolled_box(page, "lane").y, -69.5)
  assert_eq(page.wheel(31, 15, 0, 1), None)
  assert_eq(page.wheel(31, 15, 0, -120), Some(1))
  ignore(page.ensure_layout())
  assert_eq(page.committed_scroll(1), Some((185.0, 218.0, 0.0, -68.0)))
  assert_eq(scrolled_box(page, "lane").y, -0.5)
  assert_eq(page.reflow_count(), before)
}

///|
test "a reversed inline origin can leave a one pixel positive range" {
  let page = LiveDomLayout::new(660, 400)
  let html =
    #|<main data-crater-domid="1"><div id="child" data-crater-domid="2"></div></main>
  let styles =
    #|body{margin:0}main{width:100px;height:100px;overflow:hidden;direction:rtl}div{width:100.5px;height:24px}
  page.set_document(html, css=[styles])
  page.request_scroll(1, 500, 0)
  ignore(page.ensure_layout())
  assert_eq(page.committed_scroll(1), Some((101.0, 100.0, 1.0, 0.0)))
  assert_eq(scrolled_box(page, "child").x, -1.5)
  page.request_scroll(1, -500, 0)
  ignore(page.ensure_layout())
  assert_eq(page.committed_scroll(1), Some((101.0, 100.0, 0.0, 0.0)))
  assert_eq(scrolled_box(page, "child").x, -0.5)
}

///|
test "a fractional viewport origin survives wheel positioning in both directions" {
  let page = LiveDomLayout::new(660, 400)
  let html =
    #|<!doctype html><html><head></head><body><main><div id="child" data-crater-domid="2"></div></main></body></html>
  let css =
    #|html,body{margin:0}html{direction:rtl}main{height:80px;width:660px}div{height:20px;width:700.5px}
  page.set_document(html, css=[css])
  ignore(page.ensure_layout())
  assert_eq(scrolled_box(page, "child").x, -40.5)
  assert_eq(page.wheel(31, 10, 120, 0), Some(-1))
  ignore(page.ensure_layout())
  assert_eq(page.scroll_x, 1.0)
  assert_eq(scrolled_box(page, "child").x, -41.5)
  assert_eq(page.wheel(31, 10, -120, 0), Some(-1))
  ignore(page.ensure_layout())
  assert_eq(page.scroll_x, -40.0)
  assert_eq(scrolled_box(page, "child").x, -0.5)
}

///|
fn layer_sample(parent : String, tile : String) -> LiveDomLayout {
  let page = LiveDomLayout::new(660, 400)
  let html =
    #|<!doctype html><html><head></head><body><header><main id="base" data-crater-domid="1"><section id="tile" data-crater-domid="2"></section></main></header><footer id="cover" data-crater-domid="3"></footer></body></html>
  let css =
    #|html,*{scrollbar-width:none}body{margin:0}header{height:0;width:360px}
    #|main{margin-left:20px;height:80px;width:90px;background:#164737}
    #|section{left:0;top:0;width:120px;height:64px;background:#422360}
    #|footer{width:68px;height:80px;background:#854525}
  page.set_document(html, css=[css + "main{\{parent}}section{\{tile}}"])
  ignore(page.ensure_layout())
  page
}

///|
// The last opaque fill at y = 25 is a paint check independent of hit order.
// A transparent body can cover a negative child for input but not paint.
fn layer_color(page : LiveDomLayout, x : Double) -> UInt {
  let stack : Array[Bool] = []
  let mut color = 0xffffffffU
  for c in page.ensure_layout().cmds {
    let inside = x >= c.x && x < c.x + c.w && 25.0 >= c.y && 25.0 < c.y + c.h
    if c.op == 3 { stack.push(inside) }
    if c.op == 4 { ignore(stack.pop()) }
    if c.op == 1 && inside && stack.all(p => p) && (c.rgba & 255U) == 255U {
      color = c.rgba
    }
  }
  color
}

///|
test "will-change z-index isolates positioned boxes and leaves normal flow alone" {
  let tile = "position:absolute;z-index:-1"
  for (prop, target, id, color) in [
    ("position:relative;will-change:z-index", "tile", 2, 0x422360ffU),
    ("position:relative", "base", 1, 0x164737ffU),
    ("will-change:z-index", "cover", 3, 0x854525ffU),
    ("backface-visibility:hidden", "base", 1, 0x164737ffU),
    ("will-change:mix-blend-mode", "tile", 2, 0x422360ffU),
  ] {
    let page = layer_sample(prop, tile)
    assert_eq(page.ensure_layout().hit_test_id(22, 25), Some(target))
    assert_eq(page.wheel_target(22, 25), id)
    assert_eq(layer_color(page, 22), color)
    if id == 1 {
      assert_eq(layer_color(page, 110), 0x422360ffU)
      assert_false(page.ensure_layout().hit_test_id(110, 25) == Some("tile"))
      assert_false(page.wheel_target(110, 25) == 2)
    }
  }
}

///|
test "paint containment clips a local fixed box while a filter alone does not" {
  for prop in [
    "contain:paint", "contain:strict", "contain:content",
    "filter:blur(0);contain:paint", "content-visibility:auto", "--box:paint;contain:var(--box)",
  ] {
    let page = layer_sample(prop, "position:fixed;z-index:1")
    let list = page.ensure_layout()
    assert_eq(scrolled_box(page, "tile").x, 20.0)
    assert_eq(list.hit_test_id(109, 25), Some("tile"))
    assert_eq(page.wheel_target(109, 25), 2)
    assert_eq(layer_color(page, 109), 0x422360ffU)
    assert_false(list.hit_test_id(110, 25) == Some("tile"))
    assert_false(page.wheel_target(110, 25) == 2)
    assert_eq(layer_color(page, 110), 0xffffffffU)
  }
  for prop in ["contain:layout", "filter:blur(0)", "backdrop-filter:blur(0)"] {
    let page = layer_sample(prop, "position:fixed;z-index:1")
    assert_eq(page.ensure_layout().hit_test_id(124, 25), Some("tile"))
    assert_eq(page.wheel_target(124, 25), 2)
    assert_eq(layer_color(page, 124), 0x422360ffU)
  }
}

///|
test "transform style and containment hints create a local origin without clipping" {
  for prop in ["will-change:contain", "will-change:transform-style", "transform-style:preserve-3d"] {
    let page = layer_sample(prop, "position:fixed;z-index:-1")
    assert_eq(scrolled_box(page, "tile").x, 20.0)
    assert_eq(page.ensure_layout().hit_test_id(124, 25), Some("tile"))
    assert_eq(page.wheel_target(124, 25), 2)
    assert_eq(layer_color(page, 124), 0x422360ffU)
  }
}

///|
test "a CSS mask bounds viewport-fixed descendants without changing their origin" {
  for prop in [
    "mask-image:linear-gradient(black,black)", "mask:linear-gradient(black,black)",
    "mask-image:linear-gradient(black,black);clip-path:inset(0 -10px)",
  ] {
    let page = layer_sample(prop, "position:fixed;z-index:1")
    assert_eq(scrolled_box(page, "tile").x, 0.0)
    assert_eq(page.ensure_layout().hit_test_id(3, 25), Some("cover"))
    assert_eq(page.wheel_target(3, 25), 3)
    assert_eq(layer_color(page, 3), 0x854525ffU)
    assert_eq(page.wheel_target(22, 25), 2)
    assert_false(page.wheel_target(110, 25) == 2)
    assert_eq(layer_color(page, 110), 0xffffffffU)
  }
  for prop in ["will-change:mask", "will-change:mask-image"] {
    let page = layer_sample(prop, "position:absolute;z-index:-1")
    assert_eq(page.ensure_layout().hit_test_id(3, 25), Some("tile"))
    assert_eq(page.wheel_target(3, 25), 2)
    assert_eq(layer_color(page, 3), 0x422360ffU)
  }
}

///|
test "later mask declarations can remove the image and its default clip" {
  let page = layer_sample("mask:linear-gradient(black,black);mask-image:none", "position:fixed;z-index:1")
  assert_eq(page.ensure_layout().hit_test_id(3, 25), Some("tile"))
  assert_eq(page.wheel_target(110, 25), 2)
  assert_eq(layer_color(page, 110), 0x422360ffU)
}

///|
// Compare the opaque paint at the edge with both input paths. The border
// occupies [20,23) and [107,110), the content starts at 29 and ends at 101.
test "a mask can hide paint at an edge without removing the input target" {
  let edge = "box-sizing:border-box;border:3px solid #164737;padding:6px;"
  for (decl, left, right) in [
    ("mask-image:linear-gradient(black,black);mask-clip:padding-box", 23, 107),
    ("mask:linear-gradient(black, black) content-box", 29, 101),
    ("--cover:linear-gradient(black,black) border-box content-box;mask:var(--cover)", 29, 101),
    ("-webkit-mask:linear-gradient(black,black) padding-box!important;mask-clip:border-box", 23, 107),
    ("mask-clip:content-box;mask:linear-gradient(black,black)", 20, 110),
  ] {
    let page = layer_sample(edge + decl, "position:absolute")
    for x in [left.to_double(), right.to_double() - 1] {
      assert_eq(layer_color(page, x), 0x422360ffU)
    }
    assert_eq(layer_color(page, left.to_double() - 1), 0x854525ffU)
    assert_eq(layer_color(page, right.to_double()), 0xffffffffU)
    for x in [20.0, 109.0] {
      assert_eq(page.ensure_layout().hit_test_id(x, 25), Some("tile"))
      assert_eq(page.wheel_target(x, 25), 2)
    }
    assert_eq(page.ensure_layout().hit_test_id(19, 25), Some("cover"))
    assert_false(page.wheel_target(110, 25) == 2)
  }
}

///|
test "mask no-clip keeps positioned overflow and bounds the ordinary flow" {
  let edge = "box-sizing:border-box;border:3px solid #164737;padding:6px;"
  let decl = edge + "mask:linear-gradient(black,black) no-clip;"
  let flow = layer_sample(decl, "")
  assert_eq(layer_color(flow, 109), 0x422360ffU)
  assert_eq(layer_color(flow, 110), 0xffffffffU)
  assert_false(flow.ensure_layout().hit_test_id(110, 25) == Some("tile"))
  assert_false(flow.wheel_target(110, 25) == 2)
  for (repeat, color) in [("repeat", 0x422360ffU), ("no-repeat", 0xffffffffU)] {
    let page = layer_sample(decl + "mask-repeat:" + repeat, "position:absolute")
    assert_eq(page.ensure_layout().hit_test_id(118, 25), Some("tile"))
    assert_eq(page.wheel_target(118, 25), 2)
    assert_eq(layer_color(page, 118), color)
  }
}

///|
test "paint containment retains flow input on the border but clips raised children" {
  let edge = "box-sizing:border-box;border:3px solid #164737;padding:6px;contain:paint"
  for (child, name, id) in [("", "tile", 2), ("position:absolute", "base", 1)] {
    let page = layer_sample(edge, child)
    assert_eq(layer_color(page, 106), 0x422360ffU)
    assert_eq(layer_color(page, 107), 0x164737ffU)
    assert_eq(page.ensure_layout().hit_test_id(107, 25), Some(name))
    assert_eq(page.wheel_target(107, 25), id)
    assert_false(page.wheel_target(110, 25) == 2)
  }
}

///|
test "mask origin and repeat are resolved separately on each axis" {
  let edge = "box-sizing:border-box;border:3px solid #164737;padding:6px;"
  let gradient = "mask:linear-gradient(black,black) "
  for (decl, outside) in [
    ("no-clip repeat-x", true), ("no-clip repeat-y", false),
    ("no-clip;mask-repeat:repeat no-repeat", true),
    ("no-clip;mask-repeat:no-repeat repeat", false),
  ] {
    let page = layer_sample(edge + gradient + decl, "position:absolute")
    assert_eq(layer_color(page, 118) == 0x422360ffU, outside)
    assert_eq(page.ensure_layout().hit_test_id(118, 25), Some("tile"))
    assert_eq(page.wheel_target(118, 25), 2)
  }
  let page = layer_sample(
    edge + gradient + "content-box border-box no-repeat",
    "position:absolute",
  )
  assert_eq(layer_color(page, 100), 0x422360ffU)
  assert_eq(layer_color(page, 101), 0xffffffffU)
  assert_eq(page.wheel_target(101, 25), 2)
  assert_false(page.wheel_target(110, 25) == 2)
}

///|
test "static inline position uses the normal parent even for fixed descendants" {
  let html =
    #|<header></header><main data-crater-domid="1"><section><aside id="tile" data-crater-domid="2"></aside></section></main>
  let css =
    #|html{direction:rtl}body{margin:0}header{height:20px}
    #|main{height:86px;overflow:auto;width:200px}section{position:relative;width:286px;height:40px}
    #|aside{direction:ltr;width:24px;height:18px;top:6px;margin:2px 7px 3px 4px}
  for (position, y) in [("absolute", 28.0), ("fixed", 8.0)] {
    let page = LiveDomLayout::new(660, 400)
    page.set_document(html, css=[css, "aside{position:\{position}}"])
    let list = page.ensure_layout()
    let before = scrolled_box(page, "tile")
    assert_eq((before.x, before.y), (629.0, y))
    assert_eq(list.hit_test_id(639, y + 3), Some("tile"))
    assert_eq(page.wheel_target(639, y + 3), 2)
    page.request_scroll(1, -37, 0)
    let after = page.ensure_layout()
    let fixed = position == "fixed"
    assert_eq(scrolled_box(page, "tile").x, if fixed { 629.0 } else { 666.0 })
    assert_eq(after.hit_test_id(639, y + 3) == Some("tile"), fixed)
    assert_eq(page.wheel_target(639, y + 3) == 2, fixed)
  }
}

///|
test "a fixed static block position follows the previous sibling in normal flow" {
  let html =
    #|<header></header><main data-crater-domid="1"><section><div></div><aside id="tile" data-crater-domid="2"></aside></section></main>
  let css =
    #|html{direction:rtl}body{margin:0}header{height:20px}
    #|main{height:86px;overflow:auto;width:200px}section{width:236px;height:40px}
    #|div{width:54px;height:14px;margin-bottom:4px;position:relative;top:2px;transform:translateY(3px)}
    #|aside{position:fixed;width:24px;height:18px}
  for (decl, x, y, moved) in [
    ("", 636.0, 38.0, 636.0),
    ("aside{left:8px}", 8.0, 38.0, 8.0),
    ("aside{margin:3px 5px;transform:translate(4px,6px)}", 635.0, 47.0, 635.0),
    ("section{transform:translate(0,0)}", 636.0, 38.0, 672.0),
  ] {
    let page = LiveDomLayout::new(660, 400)
    page.set_document(html, css=[css, decl])
    let _ = page.ensure_layout()
    let before = scrolled_box(page, "tile")
    assert_eq((before.x, before.y), (x, y))
    page.request_scroll(1, -37, 0)
    let _ = page.ensure_layout()
    let after = scrolled_box(page, "tile")
    assert_eq((after.x, after.y), (moved, y))
  }
}

///|
test "static alignment uses content edges while insets use the scrollbar-free padding box" {
  let html =
    #|<header></header><main data-crater-domid="1"><aside id="tile" data-crater-domid="2"></aside></main>
  let css =
    #|html{direction:rtl}body{margin:0}header{height:20px}
    #|main{position:relative;overflow:scroll;scrollbar-gutter:stable both-edges;box-sizing:border-box;border:3px solid;padding:6px 11px;width:144px;height:40px}
    #|aside{position:absolute;top:6px;width:24px;height:18px}
  for (decl, x, width) in [
    ("justify-self:normal", 607.0, 24.0),
    ("justify-self:end", 545.0, 24.0),
    ("justify-self:center", 576.0, 24.0),
    ("width:25%;margin-right:6%", 597.53125, 27.0),
    ("right:10px", 608.0, 24.0),
    ("left:17px;right:12px;width:auto", 551.0, 79.0),
    ("left:17px;right:12px", 606.0, 24.0),
  ] {
    let page = LiveDomLayout::new(660, 400)
    page.set_document(html, css=[css, "aside{\{decl}}"])
    let _ = page.ensure_layout()
    let tile = scrolled_box(page, "tile")
    assert_eq((tile.x, tile.y, tile.width), (x, 29.0, width))
  }
}

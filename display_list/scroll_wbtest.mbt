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

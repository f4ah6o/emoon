///|
fn scrolled_box(layout : LiveDomLayout, id : String) -> LayoutBox raise {
  guard layout.get_bounding_client_rect(id) is Some(box) else {
    fail("missing " + id)
  }
  box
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

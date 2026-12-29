///|
fn reveal_page(extra : String) -> LiveDomLayout {
  let page = LiveDomLayout::new(660, 400)
  let html =
    #|<main><section id="outer" data-crater-domid="21"><div id="wrap"><div id="inner" data-crater-domid="22"><div id="content"><i id="goal" data-crater-domid="23"></i></div></div></div></section></main>
  let css =
    #|html,*{scrollbar-width:none}body{margin:0}
    #|main{width:1500px;height:1300px;position:relative}
    #|#outer{position:absolute;left:740px;top:520px;width:240px;height:180px;overflow:auto;border:4px solid}
    #|#wrap{position:relative;width:720px;height:680px}
    #|#inner{position:absolute;left:310px;top:290px;width:160px;height:108px;overflow:auto;border:3px solid}
    #|#content{width:580px;height:540px;position:relative}
    #|#goal{position:absolute;left:260px;top:246px;display:block;width:62px;height:32px}
  page.set_document(html, css=[css + extra])
  page
}

///|
fn reveal_test(
  page : LiveDomLayout,
  block : String,
  horizontal : String,
  nearest? : Bool = false,
) -> String {
  page.scroll_into_view_offsets(23, block, horizontal, nearest).stringify()
}

///|
test "scrollIntoView aligns a target from inner client edges to the viewport" {
  let p = reveal_page("")
  assert_eq(reveal_test(p, "start", "nearest"), "[[22,162,246],[21,233,293],[-1,324,524]]")
  assert_eq(reveal_test(p, "center", "center"), "[[22,211,208],[21,273,257],[-1,534,414]]")
  assert_eq(reveal_test(p, "end", "end"), "[[22,162,170],[21,233,221],[-1,324,304]]")
  assert_eq(reveal_test(p, "start", "start"), "[[22,260,246],[21,313,293],[-1,744,524]]")
  // Planning cannot apply an offset or consume a later explicit request.
  assert_eq((p.scroll_x, p.scroll_y), (0.0, 0.0))
  assert_eq(p.committed_scroll(22), Some((580.0,540.0,0.0,0.0)))
  p.request_scroll(22, 255, 226)
  p.request_scroll(21, 260, 220)
  p.request_scroll(-1, 490, 405)
  assert_eq(reveal_test(p, "nearest", "nearest"), "[]")
}

///|
test "the nearest box stops propagation even if it cannot move" {
  let p = reveal_page("")
  assert_eq(reveal_test(p, "start", "nearest", nearest=true), "[[22,162,246]]")
  let empty = reveal_page("#content{width:150px;height:100px}#goal{left:56px;top:44px}")
  assert_eq(reveal_test(empty, "start", "nearest", nearest=true), "[]")
  assert_eq(reveal_test(empty, "start", "nearest"), "[[21,191,337],[-1,324,524]]")
  let clipped = reveal_page("#inner{overflow:clip}")
  assert_eq(reveal_test(clipped, "start", "nearest", nearest=true), "[[21,395,500]]")
}

///|
test "reveal respects fixed ancestry, hidden scrollports and absent targets" {
  let p = reveal_page("#outer{position:fixed;left:680px;top:455px}")
  assert_eq(reveal_test(p, "start", "nearest"), "[[22,162,246],[21,233,293]]")
  let inner = reveal_page("#inner{position:fixed;left:800px;top:530px}")
  assert_eq(reveal_test(inner, "start", "nearest"), "[[22,162,246]]")
  for rule in ["#goal{display:none}", "#goal{position:fixed}"] {
    assert_eq(reveal_test(reveal_page(rule), "start", "nearest"), "[]")
  }
  for rule in ["#goal{opacity:0}", "#goal{visibility:hidden}", "#inner{overflow:hidden}"] {
    assert_eq(reveal_test(reveal_page(rule), "nearest", "nearest"), "[[22,162,170],[21,233,221],[-1,324,304]]")
  }
}

///|
test "nearest uses the revealed fragment of an oversized target and the applied clamp" {
  let big = reveal_page("#goal{width:240px;height:180px}")
  assert_eq(reveal_test(big, "nearest", "nearest"), "[[22,260,246],[21,233,221],[-1,324,304]]")
  big.request_scroll(22, 300, 280)
  assert_eq(reveal_test(big, "nearest", "nearest"), "[[21,233,221],[-1,324,304]]")
  let near = reveal_page("#goal{left:540px;top:506px;width:25px;height:19px}")
  assert_eq(reveal_test(near, "nearest", "nearest"), "[[22,405,417],[21,233,221],[-1,324,304]]")
  let clipped = reveal_page("#inner{overflow:clip}")
  assert_eq(reveal_test(clipped, "start", "nearest"), "[[21,395,500],[-1,324,563]]")
}

///|
test "each scrollport resolves its own padding around the target margin" {
  let p = reveal_page(
    "#goal{scroll-margin:11px 12px 13px 14px}" +
    "#inner{scroll-padding:7px 8px 9px 10px}" +
    "#outer{scroll-padding:17px 18px 19px 20px}" +
    "html{scroll-padding:21px 22px 23px 24px}",
  )
  assert_eq(reveal_test(p, "start", "nearest"), "[[22,182,228],[21,243,283],[-1,328,520]]")
  assert_eq(reveal_test(p, "nearest", "nearest"), "[[22,182,192],[21,243,231],[-1,328,308]]")
  assert_eq(reveal_test(p, "center", "center"), "[[22,209,210],[21,273,257],[-1,534,414]]")
  assert_eq(reveal_test(p, "start", "nearest", nearest=true), "[[22,182,228]]")
}

///|
test "reveal resolves variables and percentages against each port's client size" {
  let p = reveal_page(
    "#inner{--a:9px;scroll-padding:var(--a) 25% auto 10%}" +
    "#goal{scroll-margin:var(--a) 3px 2px}",
  )
  assert_eq(reveal_test(p, "start", "nearest"), "[[22,205,228],[21,193,302],[-1,324,524]]")
  let q = reveal_page(
    "#inner{scroll-padding:25% 12.5% 10% 5%}" +
    "#outer{scroll-padding:25% 12.5%}html{scroll-padding:5% 10%}",
  )
  assert_eq(reveal_test(q, "start", "nearest"), "[[22,182,219],[21,243,275],[-1,360,549]]")
}

///|
test "reveal cascades longhand insets per edge and clips a negative margin" {
  let p = reveal_page(
    "#inner{scroll-padding:30px 25px;scroll-padding-top:20px}" +
    "#goal{scroll-margin-right:5px!important;scroll-margin:7px 17px}",
  )
  assert_eq(reveal_test(p, "start", "nearest"), "[[22,192,219],[21,208,313],[-1,324,524]]")
  let q = reveal_page("#goal{scroll-margin:-6px -8px -4px -5px}")
  assert_eq(reveal_test(q, "start", "nearest"), "[[22,154,252],[21,225,299],[-1,316,530]]")
}

///|
test "reveal keeps mixed calculations and aligns a fragment beyond a viewport" {
  let p = reveal_page(
    "#inner{scroll-padding:calc(25% - 7px) 13px}" +
    "#goal{scroll-margin:12px calc(6px + 3px)}",
  )
  assert_eq(reveal_test(p, "start", "nearest"), "[[22,184,214],[21,220,313],[-1,324,524]]")
  let q = reveal_page("#goal{scroll-margin:-20px -50px}")
  assert_eq(reveal_test(q, "start", "nearest"), "[[22,112,266],[21,183,313],[-1,324,524]]")
}

///|
test "inline logical scroll insets work without a stylesheet" {
  let p = LiveDomLayout::new(660, 400)
  let html =
    #|<main data-crater-domid="22" style="position:relative;width:160px;height:108px;overflow:auto;scrollbar-width:none;scroll-padding-inline-start:12px;scroll-padding-block-end:18px">
    #|<div style="width:580px;height:540px">
    #|<i data-crater-domid="23" style="position:absolute;left:260px;top:246px;width:62px;height:32px;scroll-margin-inline:11px 7px;scroll-margin-block:23px 9px"></i>
    #|</div></main>
  p.set_document(html)
  assert_eq(reveal_test(p, "start", "nearest", nearest=true), "[[22,169,223]]")
  assert_eq(reveal_test(p, "end", "start", nearest=true), "[[22,237,197]]")
}

///|
fn reveal_document(doc : String, body : String) -> LiveDomLayout {
  let p = LiveDomLayout::new(660, 400)
  let html = "<!doctype html><html style=\"" + doc + "\"><head></head><body style=\"" +
    body + "\"><main id=\"content\"></main></body></html>"
  p.set_document(html, css=[
    "html,*{scrollbar-width:none}body{margin:0}main{width:1500px;height:1300px}",
  ])
  p.request_scroll(-1, 260, 235)
  p
}

///|
test "document reveal separates the body margin box and the page scroll extent" {
  let p = reveal_document("", "margin:13px 24px 17px 26px")
  assert_eq(p.scroll_into_view_offsets(-1, "center", "center", false).stringify(), "[[-1,0,465]]")
  assert_eq(p.scroll_into_view_offsets(-2, "start", "start", false).stringify(), "[[-1,26,13]]")
  let q = reveal_document("width:980px;height:750px", "")
  assert_eq(q.scroll_into_view_offsets(-1, "center", "center", false).stringify(), "[[-1,160,175]]")
  assert_eq(q.scroll_into_view_offsets(-2, "center", "center", false).stringify(), "[[-1,160,450]]")
}

///|
test "root edges place the body and descendants at their real document coordinates" {
  let p = reveal_document("margin:20px;padding:8px;border:2px solid", "margin:10px;padding:4px;border:2px solid")
  assert_eq(p.scroll_into_view_offsets(-1, "start", "start", false).stringify(), "[[-1,20,20]]")
  assert_eq(p.scroll_into_view_offsets(-1, "center", "center", false).stringify(), "[[-1,0,496]]")
  assert_eq(p.scroll_into_view_offsets(-2, "start", "start", false).stringify(), "[[-1,40,40]]")
  let box = scrolled_box(p, "content")
  assert_eq(box.x, 46.0 - 260.0)
  assert_eq(box.y, 46.0 - 235.0)
}

///|
test "a relative body can move without moving the document's flow box" {
  let p = reveal_document("", "position:relative;top:127px;left:103px;width:310px;height:170px")
  assert_eq(p.scroll_into_view_offsets(-2, "start", "start", false).stringify(), "[[-1,103,127]]")
  assert_eq(p.scroll_into_view_offsets(-1, "center", "center", false).stringify(), "[[-1,0,0]]")
  let box = scrolled_box(p, "content")
  assert_eq(box.x, 103.0 - 260.0)
  assert_eq(box.y, 127.0 - 235.0)
}

///|
test "resolve root percentages once and center a max-width document" {
  let p = reveal_document("width:80%;margin-left:10%;padding:5%", "")
  assert_eq(p.scroll_into_view_offsets(-1, "center", "center", false).stringify(), "[[-1,33,483]]")
  assert_eq(p.scroll_into_view_offsets(-2, "start", "start", false).stringify(), "[[-1,99,33]]")
  let q = reveal_document("max-width:470px;margin:0 auto", "")
  assert_eq(scrolled_box(q, "content").x, 95.0 - 260.0)
  assert_eq(q.scroll_into_view_offsets(-1, "start", "start", false).stringify(), "[[-1,95,0]]")
}

///|
test "percentage heights distinguish a definite root and an auto root in standards mode" {
  let p = reveal_document("height:100%", "height:100%;margin:13px")
  assert_eq(p.scroll_into_view_offsets(-1, "end", "end", false).stringify(), "[[-1,0,0]]")
  assert_eq(p.scroll_into_view_offsets(-2, "end", "end", false).stringify(), "[[-1,0,13]]")
  let q = reveal_document("", "width:25%;height:25%")
  assert_eq(q.scroll_into_view_offsets(-2, "center", "center", false).stringify(), "[[-1,0,450]]")
  let r = reveal_document("min-height:1800px", "")
  assert_eq(r.scroll_into_view_offsets(-1, "end", "end", false).stringify(), "[[-1,0,1400]]")
  let t = reveal_document("max-height:540px", "")
  assert_eq(t.scroll_into_view_offsets(-1, "end", "end", false).stringify(), "[[-1,0,140]]")
}

///|
test "positioned document and out-of-flow body have independent origins" {
  let p = reveal_document("position:relative;left:50px;top:60px", "")
  assert_eq(p.scroll_into_view_offsets(-1, "start", "start", false).stringify(), "[[-1,50,60]]")
  let q = reveal_document("", "position:absolute;left:100px;top:80px;width:300px;height:180px")
  assert_eq(q.scroll_into_view_offsets(-2, "start", "start", false).stringify(), "[[-1,100,80]]")
  let r = reveal_document("", "position:fixed;left:100px;top:80px;width:300px;height:180px")
  ignore(r.ensure_layout())
  assert_eq(r.scroll_x, 0.0)
  assert_eq(r.scroll_y, 0.0)
}

///|
test "grid and flex auto minima respect a wide block, explicit zero allows shrinking" {
  for css in ["display:grid", "display:flex"] {
    let p = reveal_document(css, "")
    assert_eq(p.scroll_into_view_offsets(-2, "center", "center", false).stringify(), "[[-1,420,450]]")
  }
  let q = reveal_document("display:grid", "min-width:0")
  assert_eq(q.scroll_into_view_offsets(-2, "center", "center", false).stringify(), "[[-1,0,450]]")
  let r = reveal_document("display:grid;grid-template-columns:minmax(0,1fr)", "")
  assert_eq(r.scroll_into_view_offsets(-2, "center", "center", false).stringify(), "[[-1,0,450]]")
}

///|
test "root padding and margin do not follow a descendant outside a fixed box" {
  let p = reveal_document("width:500px;height:600px;padding:10%;margin-left:6%", "")
  assert_eq(p.scroll_into_view_offsets(-1, "center", "center", false).stringify(), "[[-1,26,166]]")
  let port = p.scroll.ports[-1]
  assert_eq(port.max_x, 946.0)
  assert_eq(port.max_y, 966.0)
  let q = reveal_document("margin:0 20px 38px;width:420px;height:50px", "height:240px")
  ignore(q.ensure_layout())
  assert_eq(q.scroll.ports[-1].max_y, 900.0)
}

///|
test "percentage min and max height use the initial containing block" {
  let p = reveal_document("min-height:200%;padding:20px", "height:360px")
  assert_eq(p.scroll_into_view_offsets(-1, "center", "center", false).stringify(), "[[-1,0,220]]")
  assert_eq(p.scroll.ports[-1].max_y, 920.0)
  for css in ["height:50%;min-height:150%", "height:300%;max-height:150%"] {
    let q = reveal_document(css + ";padding:20px", "height:25%")
    assert_eq(q.scroll_into_view_offsets(-1, "end", "end", false).stringify(), "[[-1,0,240]]")
  }
}

///|
test "percentage body dimensions include fixed padding and border only for content-box" {
  let css = "height:100%;width:80%;padding:12px;border:2px solid;margin:20px"
  let p = reveal_document("height:100%", css)
  assert_eq(p.scroll_into_view_offsets(-2, "end", "end", false).stringify(), "[[-1,0,48]]")
  let q = reveal_document("height:100%", css + ";box-sizing:border-box")
  assert_eq(q.scroll_into_view_offsets(-2, "end", "end", false).stringify(), "[[-1,0,20]]")
}

///|
test "body overflow reaches the viewport and preserves wheel policy" {
  let p = reveal_document("height:100%", "height:100%;overflow:auto;margin:15px")
  assert_eq(p.scroll_into_view_offsets(-2, "start", "start", false).stringify(), "[[-1,15,15]]")
  let port = p.scroll.ports[-1]
  assert_eq(port.max_x, 855.0)
  assert_eq(port.max_y, 915.0)
  assert_true(port.wheel_y)
  let q = reveal_document("display:grid", "overflow:hidden")
  ignore(q.ensure_layout())
  assert_eq(q.scroll.ports[-1].max_x, 840.0)
  assert_false(q.scroll.ports[-1].wheel_x)
}

///|
test "static html margins do not offset the absolute body's containing block" {
  let p = reveal_document(
    "height:200%;margin:30px 44px",
    "position:absolute;top:35px;left:90px;width:280px;height:130px",
  )
  assert_eq(p.scroll_into_view_offsets(-2, "start", "start", false).stringify(), "[[-1,90,35]]")
  let box = scrolled_box(p, "content")
  assert_eq(box.x, 90.0 - 260.0)
  assert_eq(box.y, 35.0 - 235.0)
  assert_eq(p.scroll.ports[-1].max_x, 930.0)
  assert_eq(p.scroll.ports[-1].max_y, 935.0)
}

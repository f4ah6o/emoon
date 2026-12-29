///|
test "scroll and resize clip clicks but preserve bounding client rectangles" {
  let layout = LiveDomLayout::new(200, 80)
  let html =
    #|<main><div id="target"></div></main>
  layout.set_document(
    html,
    css=["body{margin:0;padding-top:20px}main{width:50%;height:40px;overflow:hidden}div{width:220px;height:90px;background:red}"],
  )
  let first = layout.ensure_layout()
  assert_eq(first.hit_test_id(99, 59), Some("target"))
  assert_eq(first.hit_test_id(100, 59), None)
  assert_eq(first.hit_test_id(99, 60), None)
  layout.set_scroll(10, 30)
  layout.set_viewport(120, 20)
  let next = layout.ensure_layout()
  guard next.bounding_rect_by_id("target") is Some(rect) else { fail("target") }
  assert_eq(rect.width, 220.0)
  assert_eq(rect.y, -10.0)
  assert_eq(next.hit_test_id(49, 19), Some("target"))
  assert_eq(next.hit_test_id(50, 19), None)
  assert_eq(next.hit_test_id(49, 20), None)
  assert_eq(next.hit_test_id(49, -1), None)
}

///|
test "inline flex min cap uses parent content width when shrinking the middle label" {
  let layout = LiveDomLayout::new(360, 200)
  let sheet =
    #|body{margin:0}main{display:flex;padding:0 10px}
    #|button{display:inline-flex;box-sizing:border-box;max-width:min(100%,180px);padding:0 8px;gap:4px;border:none}
    #|i{width:16px;height:16px;flex:none}span{min-width:0;overflow:hidden;white-space:nowrap}b{display:block;width:160px;height:20px}
  let html =
    #|<main><button id="action"><i></i><span id="label"><b></b></span><i></i></button></main>
  layout.set_document(html, css=[sheet])
  for w in [360.0, 160.0] {
    layout.set_viewport(w, 200)
    guard layout.get_bounding_client_rect("action") is Some(action) else { fail("action") }
    guard layout.get_bounding_client_rect("label") is Some(label) else { fail("label") }
    assert_eq(action.width, if w == 360 { 180.0 } else { 140.0 })
    assert_eq(label.width, action.width - 56)
  }
}

///|
test "single growing item uses the final content width of a nested flex row" {
  let layout = LiveDomLayout::new(256, 200)
  let sheet =
    #|body{margin:0}main{display:flex;align-items:center}
    #|button,section{box-sizing:border-box;display:flex;padding:8px 12px;border:1px solid;min-width:0;height:38px;flex:auto;justify-content:center;align-items:center;position:relative;overflow:hidden;container-type:inline-size}
    #|span{flex:1;min-width:0}b{display:flex;width:100cqw;justify-content:center;gap:6px}i{width:98px;height:22px}
  let html =
    #|<main><button><span id="mask"><b><i id="label"></i></b></span></button></main>
    #|<main><section><span id="plain"><b><i></i></b></span></section></main>
  layout.set_document(html, css=[sheet])
  for w in [256.0, 320.0] {
    layout.set_viewport(w, 200)
    for id in ["mask", "plain"] {
      guard layout.get_bounding_client_rect(id) is Some(box) else { fail(id) }
      assert_eq(box.width, w - 26)
    }
    guard layout.get_bounding_client_rect("label") is Some(label) else { fail("label") }
    assert_eq(label.width, 98.0)
    assert_eq(label.x, (w - 98) / 2)
  }
}

///|
test "margin shorthand keeps nested calc together and reserves bottom space" {
  let layout = LiveDomLayout::new(280, 200)
  let sheet =
    #|body{margin:0;display:flex;flex-direction:column;--inset:3px}div{height:20px}#row{margin:0 calc(var(--inset) + 1px) 6px}
  layout.set_document("<div id='row'></div><div id='next'></div>", css=[sheet])
  guard layout.get_bounding_client_rect("row") is Some(row) else { fail("row") }
  guard layout.get_bounding_client_rect("next") is Some(next) else { fail("next") }
  assert_eq(row.width, 272.0)
  assert_eq(next.y, 26.0)
  assert_true(margin_components("var(--sides, 2px 3px)").is_empty())
}

///|
test "explicit button padding reset overrides UA defaults but not a more specific rule" {
  let layout = LiveDomLayout::new(400, 240)
  let sheet =
    #|#inset{padding:2px}button{padding:0;display:flex;border:none;max-width:100%}i{width:60px;height:20px}
  let html =
    #|<div><button id="flat"><i></i></button><button id="inset"><i></i></button></div>
  layout.set_document(html, css=[sheet])
  guard layout.get_bounding_client_rect("flat") is Some(flat) else { fail("flat") }
  guard layout.get_bounding_client_rect("inset") is Some(inset) else { fail("inset") }
  assert_eq(flat.width, 60.0)
  assert_eq(flat.height, 20.0)
  assert_eq(inset.width, 64.0)
  assert_eq(inset.height, 24.0)
}

///|
test "capped block passes its used width to flex children and button fits its implicit grid" {
  let layout = LiveDomLayout::new(600.0, 300.0)
  let sheet =
    #|body{margin:0}main{display:flex;flex-direction:column}
    #|section{box-sizing:border-box;width:calc(100% - 64px);max-width:340px;margin:0 auto}
    #|#inner{display:flex;flex-direction:column}button{display:flex;max-width:100%;padding:2px;border:none}
    #|span{display:inline-grid;width:max-content}b{display:flex}i{width:100px;height:15px}
  let html =
    #|<main><section><div id="inner"><div style="height:20px"></div></div></section></main><div><button id="action"><span><b><i></i></b></span></button></div>
  layout.set_document(html, css=[sheet])
  for width in [600.0, 320.0] {
    layout.set_viewport(width, 300.0)
    guard layout.get_bounding_client_rect("inner") is Some(inner) else { fail("inner") }
    guard layout.get_bounding_client_rect("action") is Some(action) else { fail("action") }
    assert_eq(inner.width, if width == 600 { 340.0 } else { 256.0 })
    assert_eq(action.width, 104.0)
  }
}

///|
test "centered grid item uses flex column natural height including gap" {
  let layout = LiveDomLayout::new(600.0, 700.0)
  let sheet =
    #|body{margin:0}main{height:500px;display:grid;grid-template-rows:40px minmax(0,1fr) 100px;align-items:center;justify-items:center}
    #|#item{grid-row:2;display:flex;flex-direction:column;gap:40px;width:300px}
  let html =
    #|<main><div id="item"><div style="height:60px"></div><div id="field" style="height:48px"></div></div></main>
  layout.set_document(html, css=[sheet])
  guard layout.get_bounding_client_rect("item") is Some(item) else { fail("item") }
  guard layout.get_bounding_client_rect("field") is Some(field) else { fail("field") }
  assert_eq(item.height, 148.0)
  assert_eq(field.y, 246.0)
}

///|
test "fixed flex alignment and a scrollable zero-minimum grid row resize together" {
  let layout = LiveDomLayout::new(320.0, 300.0)
  let sheet =
    #|body{margin:0}.cover{position:fixed;inset:0;display:flex;align-items:center}
    #|#panel{display:grid;width:260px;height:200px;grid-template-rows:auto minmax(0,1fr)}
    #|header{height:40px}#scroll{min-height:0;overflow:auto}section{height:600px}
  let html =
    #|<div class="cover"><div id="panel"><header></header><div id="scroll"><section></section></div></div></div>
  layout.set_document(html, css=[sheet])
  for height in [300.0, 480.0] {
    layout.set_viewport(320.0, height)
    guard layout.get_bounding_client_rect("panel") is Some(panel) else { fail("panel") }
    guard layout.get_bounding_client_rect("scroll") is Some(scroll) else { fail("scroll") }
    assert_eq(panel.y, (height - 200) / 2)
    assert_eq(scroll.y, panel.y + 40)
    assert_eq(scroll.height, 160.0)
  }
}

///|
test "diagnostics retain author IDs, tag anonymous nodes and reuse the measured paint" {
  let layout = LiveDomLayout::new(320.0, 200.0)
  let html =
    #|<style>#panel { width: 137px; height: 44px }</style>
    #|<div id="panel" data-vrt-id="outer"><div data-vrt-id="inner">Hello</div></div>
  layout.set_document(html)
  let json = layout.prepare_diagnostic_layout()
  assert_true(json.contains("\"id\":\"outer\""))
  assert_true(json.contains("\"id\":\"inner\""))
  assert_true(json.contains("\"text\":\"Hello\""))
  guard layout.get_bounding_client_rect("panel") is Some(rect) else {
    fail("missing author ID")
  }
  assert_eq(rect.width, 137.0)
  assert_eq(layout.layout_pass_count(), 1)
}

///|
test "scoped column width respects percentage and pixel cap with scroll minimum" {
  for width in [300.0, 600.0] {
    let layout = LiveDomLayout::new(width, 400.0)
    let sheet =
      #|body{margin:0}.outer,.card{display:flex;flex-direction:column}
      #|.outer{--cap:360px;align-items:center}.unused{--cap:120px}
      #|.card{width:min(var(--cap),100%)}.scroll{max-height:200px;overflow-y:auto}
      #|#input{min-height:48px}
    let html =
      #|<div class="outer"><div class="card"><div class="scroll"><div id="input"></div></div></div></div>
    layout.set_document(html, css=[sheet])
    guard layout.get_bounding_client_rect("input") is Some(rect) else { fail("input clipped") }
    assert_eq(rect.height, 48.0)
    assert_eq(rect.width, if width < 360 { width } else { 360.0 })
  }
}

///|
test "percentage height only fills a definite column" {
  for definite in [false, true] {
    let layout = LiveDomLayout::new(320.0, 240.0)
    let height = if definite { "120px" } else { "auto" }
    let sheet = "body{margin:0}section{display:flex;flex-direction:column;height:\{height}}#row{display:flex;height:100%;flex-shrink:0}#child{height:34px}footer{height:28px;flex-shrink:0}"
    let html =
      #|<section><div id="row"><div id="child"></div></div><footer id="next"></footer></section>
    layout.set_document(html, css=[sheet])
    guard layout.get_bounding_client_rect("next") is Some(rect) else { fail("missing footer") }
    assert_eq(rect.y, if definite { 120.0 } else { 34.0 })
  }
}

///|
test "nested zero percent bases preserve content in auto-height scrollers" {
  for definite in [false, true] {
    let layout = LiveDomLayout::new(320.0, 240.0)
    let height = if definite { "180px" } else { "auto" }
    let sheet = "body{margin:0}section,main{display:flex;flex-direction:column}section{height:\{height}}header{height:36px;flex:none}main,article{min-height:0;flex:1 1 0%}main{overflow-y:auto}article{padding-bottom:16px}p{margin:0;height:32px}"
    let html =
      #|<section><header></header><main id="scroll"><article><p></p><p id="second"></p></article></main></section>
    layout.set_document(html, css=[sheet])
    guard layout.get_bounding_client_rect("scroll") is Some(scroll) else { fail("missing scroll") }
    assert_eq(scroll.height, if definite { 144.0 } else { 80.0 })
    guard layout.get_bounding_client_rect("second") is Some(row) else { fail("row clipped") }
    assert_eq(row.y, 68.0)
  }
}

///|
test "block contents contribute height and empty selectors respect text and children" {
  let layout = LiveDomLayout::new(320.0, 240.0)
  let sheet =
    #|body{margin:0}section{display:flex;flex-direction:column}
    #|.slot{display:contents}.item:is(:empty,:has(>.slot:empty)){height:0}
    #|article{height:48px}.note{height:32px}.note:empty{height:12px}
  let html =
    #|<section><div class="item" id="item"><div class="slot"><article></article></div></div><div id="text" class="note">Hi</div><div id="blank" class="note"></div></section>
  layout.set_document(html, css=[sheet])
  guard layout.get_bounding_client_rect("item") is Some(item) else { fail("missing item") }
  assert_eq(item.height, 48.0)
  guard layout.get_bounding_client_rect("text") is Some(text) else { fail("missing text") }
  assert_eq(text.height, 32.0)
  guard layout.get_bounding_client_rect("blank") is Some(blank) else { fail("missing blank") }
  assert_eq(blank.height, 12.0)
}

///|
test "zero floor fractional grid column takes remaining space" {
  for width in [360.0, 640.0] {
    let layout = LiveDomLayout::new(width, 180.0)
    let css = "body{margin:0}header{display:grid;grid-template-columns:auto minmax(0,1fr);padding:0 20px}nav{grid-column:2;display:flex;height:30px}"
    let html =
      #|<header><nav id="title"><span>Title</span></nav></header>
    layout.set_document(html, css=[css])
    guard layout.get_bounding_client_rect("title") is Some(title) else { fail("missing title") }
    assert_eq(title.width, width - 40.0)
  }
}

///|
test "variable pre fonts retain line height through nested code" {
  let layout = LiveDomLayout::new(480.0, 300.0)
  let css = "body{--delta:calc(11px - 11px);--mono:11px / calc(19px + var(--delta)) monospace}section{--code:var(--mono)}pre{font:var(--code);padding:6px 22px 20px}code{font:inherit}.other{--code:12px/21px monospace}"
  let html =
    #|<section><pre id="first"><code><span>one</span>
    #|<span>two</span></code></pre></section><section class="other"><pre id="second"><code>one<br>two</code></pre></section>
  layout.set_document(html, css=[css])
  guard layout.get_bounding_client_rect("first") is Some(first) else { fail("missing first pre") }
  guard layout.get_bounding_client_rect("second") is Some(second) else { fail("missing second pre") }
  assert_eq(first.height, 64.0)
  assert_eq(second.height, 68.0)
}

///|
test "display variable is inherited locally and respects fallback and inline overrides" {
  let layout = LiveDomLayout::new(480.0, 300.0)
  let css = "body{margin:0}.compact{--label:none}.label{display:var(--label,block);height:24px}"
  let html =
    #|<div class="compact"><div><span class="label">hidden</span></div><span style="display:block" class="label" id="inline">visible</span></div><span id="default" class="label">fallback</span>
  layout.set_document(html, css=[css])
  guard layout.get_bounding_client_rect("inline") is Some(a) else { fail("inline override lost") }
  guard layout.get_bounding_client_rect("default") is Some(b) else { fail("fallback lost") }
  assert_eq(a.y, 0.0)
  assert_eq(b.y, 24.0)
  assert_eq(b.height, 24.0)
}

///|
test "a clipped 0fr track shrinks within a flex row" {
  let layout = LiveDomLayout::new(480.0, 300.0)
  let css = "body{margin:0}header{display:flex}.collapsed{display:grid;grid-template-columns:0fr;overflow:clip}.collapsed>span{min-width:0;white-space:nowrap}"
  let html =
    #|<header><div class="collapsed"><span>collapsed</span></div><span id="after">visible</span></header>
  layout.set_document(html, css=[css])
  guard layout.get_bounding_client_rect("after") is Some(a) else { fail("missing sibling") }
  assert_eq(a.x, 0.0)
}

///|
test "following sibling has ignores empty wrappers and text nodes" {
  let layout = LiveDomLayout::new(400.0, 300.0)
  let html =
    #|<section><div data-item><div id="a"></div></div> <div data-item><div id="b"></div></div><div data-item>text</div></section>
  layout.set_document(
    html,
    css=["[data-item]>div{height:20px;border-bottom:.5px solid red}[data-item]:where(:not(:has(~[data-error],~[data-item]>*)))>div{border-bottom:none}"],
  )
  guard layout.get_bounding_client_rect("a") is Some(a) else { fail("missing a") }
  guard layout.get_bounding_client_rect("b") is Some(b) else { fail("missing b") }
  assert_eq(a.height, 21.0)
  assert_eq(b.height, 20.0)
}

///|
test "sibling and descendant selectors share a snapshot only until the next document" {
  let layout = LiveDomLayout::new(400.0, 300.0)
  let css = [
    "section{width:240px;height:36px}section:not(:has(.pill,[data-icon])){height:12px}",
    "section:not(:has(~[data-alert])){width:120px}",
  ]
  layout.set_document(
    "<section id='row'><span data-icon></span></section><aside data-alert></aside>",
    css~,
  )
  guard layout.get_bounding_client_rect("row") is Some(a) else { fail("first") }
  assert_eq((a.width, a.height), (240.0, 36.0))
  layout.set_document(
    "<section id='row'><span></span></section><aside></aside>",
    css~,
  )
  guard layout.get_bounding_client_rect("row") is Some(b) else { fail("second") }
  assert_eq((b.width, b.height), (120.0, 12.0))
}

///|
test "where negating a single descendant observes nested content" {
  let layout = LiveDomLayout::new(400.0, 300.0)
  let html =
    #|<section id="full"><div><i class="child"></i></div></section><section id="empty"></section>
  layout.set_document(
    html,
    css=["section{height:36px}section:where(:not(:has(.child))){height:12px}"],
  )
  guard layout.get_bounding_client_rect("full") is Some(a) else { fail("missing full") }
  guard layout.get_bounding_client_rect("empty") is Some(b) else { fail("missing empty") }
  assert_eq(a.height, 36.0)
  assert_eq(b.height, 12.0)
}

///|
test "negated has list checks descendants, not the subject itself" {
  let layout = LiveDomLayout::new(400.0, 300.0)
  let html =
    #|<section class="pill"></section><section><b data-slot></b></section><section id="deep"><div><i class="pill"></i></div></section><section id="slot"><b data-slot>label</b></section>
  layout.set_document(
    html,
    css=["body{margin:0}section{height:36px}section:not(:has(.anchor,.pill,[data-slot]:not(:empty))){display:none}"],
  )
  guard layout.get_bounding_client_rect("deep") is Some(a) else { fail("hidden nested class") }
  guard layout.get_bounding_client_rect("slot") is Some(b) else { fail("hidden filled slot") }
  assert_eq(a.y, 0.0)
  assert_eq(b.y, 36.0)
}

///|
test "stretch row distributes auto margin after sizing at each width" {
  for w in [340.0, 600.0] {
    let layout = LiveDomLayout::new(w, 200.0)
    let html =
      #|<main><div><span>start</span><span id="end">end</span></div></main>
    layout.set_document(
      html,
      css=["body{margin:0}main{display:flex;flex-direction:column}div{display:flex;box-sizing:border-box;padding:4px 8px;gap:12px;justify-content:space-between;flex-wrap:wrap}#end{margin-left:auto;width:52px}"],
    )
    guard layout.get_bounding_client_rect("end") is Some(a) else { fail("missing end") }
    assert_eq(a.x,w-60.0)
  }
}

///|
test "absolute font variables and adjoining margins contribute once to block height" {
  let layout = LiveDomLayout::new(420.0,300.0)
  let html =
    #|<main><article id="body"><p>one</p><div class="wrap"><div class="card"></div></div></article><div id="tail">two</div></main>
  layout.set_document(
    html,
    css=["body{margin:0;--text:14px / calc(20px + 4px) sans-serif}main{display:flex;flex-direction:column}article{font:var(--text)}article>:first-child{margin-top:0!important}article>:last-child{margin-bottom:0!important}article .wrap .card{margin-block:0}p,.wrap,.card{margin:16px 0}.card{height:106px}"],
  )
  guard layout.get_bounding_client_rect("body") is Some(a) else { fail("missing article") }
  guard layout.get_bounding_client_rect("tail") is Some(b) else { fail("missing tail") }
  assert_eq(a.height,146.0)
  assert_eq(b.y,146.0)
  assert_eq(font_px("calc(min(16px, max(13px, 12px)) - 1px)",0),Some(12.0))
  assert_eq(font_px("min(12px, 2em)",0),None)
}

///|
test "live diagnostic suffixes preserve selectors and exclude ancestor text" {
  let layout = LiveDomLayout::new(300.0,200.0)
  let html =
    #|<main id="app" class="hash_region extra"><p id="original" data-vrt-probe="target">label</p></main>
  layout.set_document(
    html,
    css=["#app{width:180px}#original{width:70px}"],
  )
  let rows = layout.prepare_diagnostic_layout(live=true,suffixes=["_region"])
  assert_true(rows.contains("@class:_region"))
  assert_true(rows.contains("target"))
  assert_true(rows.contains("\"width\":180"))
  assert_true(rows.contains("\"width\":70"))
  assert_eq(rows.split("label").count(),2)
}

///|
test "class probes optionally report text without swallowing ancestor clicks" {
  let layout = LiveDomLayout::new(300.0, 200.0)
  let html =
    #|<div id="control"><div class="hash_label">click</div></div>
  layout.set_document(
    html,
    css=["body{margin:0}div{height:30px}"],
  )
  let rows = layout.prepare_diagnostic_layout(live=true, suffixes=["_label"], class_text=true)
  assert_true(rows.contains("@class:_label"))
  assert_eq(rows.split("click").count(), 3)
  assert_eq(layout.ensure_layout().hit_test_id(10.0, 10.0), Some("control"))
}

///|
test "live diagnostic editor strips synthetic zero-width caret placeholder" {
  let layout = LiveDomLayout::new(300.0, 120.0)
  let html = "<div contenteditable=\"true\">\u{200b}</div>"
  layout.set_document(html, css=["body{margin:0}div{min-height:24px}"])
  let rows = layout.prepare_diagnostic_layout(live=true)
  assert_true(rows.contains("\"id\":\"@editor\""))
  assert_true(rows.contains("\"text\":\"\""))
}

///|
test "an overlay with pointer-events none passes clicks through its descendants" {
  let layout = LiveDomLayout::new(300.0, 200.0)
  let html =
    #|<div id="editor"><div id="overlay"><div id="label">hint</div></div></div>
  layout.set_document(
    html,
    css=["body{margin:0}div{height:30px}#overlay{pointer-events:none}"],
  )
  assert_eq(layout.ensure_layout().hit_test_id(10.0, 10.0), Some("editor"))
}

///|
test "balanced negative margins preserve calc width and single line clamp" {
  let sheet =
    #|body{margin:0}main{display:flex;flex-direction:column;align-items:center;padding:0 24px}
    #|#bar{box-sizing:border-box;width:calc(100% + 48px);margin:0 -24px;height:30px}
    #|.label{width:60px;display:-webkit-box;-webkit-box-orient:vertical;line-height:18px;overflow:hidden}
    #|#one{-webkit-line-clamp:1}
  let html =
    #|<main><div id="bar"></div><div class="label" id="one">one two three four five</div><div class="label" id="many">one two three four five</div></main>
  for width in [300.0, 600.0] {
    let layout = LiveDomLayout::new(width, 300.0)
    layout.set_document(html, css=[sheet])
    guard layout.get_bounding_client_rect("bar") is Some(bar) else { fail("missing bar") }
    guard layout.get_bounding_client_rect("one") is Some(one) else { fail("missing label") }
    guard layout.get_bounding_client_rect("many") is Some(many) else { fail("missing control") }
    assert_eq(bar.x, 0.0)
    assert_eq(bar.width, width)
    assert_eq(one.height, 18.0)
    assert_true(many.height > one.height)
  }
}

///|
test "live paragraphs retain nested contents, CSS ancestry and diagnostic bounds" {
  let page = LiveDomLayout::new(320, 200)
  let html =
    #|<main><emoon-p data-crater-domid="p:42" class="x_summary" id="desc"><div><div>Introduction</div></div></emoon-p><section id="next"></section></main>
  let css =
    #|body{margin:0}main{display:flex;flex-direction:column;gap:8px}
    #|p{margin:0;line-height:22px}p div{display:contents}section{height:12px}
  page.set_document(html, css=[css])
  let rows = page.prepare_diagnostic_layout(live=true, suffixes=["_summary"], class_text=true)
  assert_true(rows.contains("@class:_summary"))
  assert_true(rows.contains("Introduction"))
  assert_eq(scrolled_box(page, "desc").height, 22.0)
  assert_eq(scrolled_box(page, "next").y, 30.0)
  page.set_viewport(240, 200)
  assert_eq(scrolled_box(page, "desc").width, 240.0)
  assert_eq(scrolled_box(page, "next").y, 30.0)
}

///|
test "paragraph layout ids survive scrolling and ordinary HTML still closes an open p" {
  let page = LiveDomLayout::new(320, 200)
  let html =
    #|<emoon-p data-crater-domid="p:51" id="desc"><div id="inside"></div></emoon-p>
    #|<emoon-p data-crater-domid="52" id="custom"></emoon-p>
    #|<p id="plain"><div id="outside"></div></p>
  let css =
    #|body{margin:0}p{margin:0;overflow:auto;height:32px}div{height:80px}
    #|emoon-p{display:block;height:12px}
  page.set_document(html, css=[css])
  assert_eq(scrolled_box(page, "custom").height, 12.0)
  assert_eq(scrolled_box(page, "outside").y, scrolled_box(page, "plain").y + 32.0)
  assert_eq(page.wheel(8, 8, 0, 120), Some(51))
  assert_eq(scrolled_box(page, "inside").y, -48.0)
  assert_eq(page.scroll_y, 0.0)
}

///|
test "single-line controls stretch in a column and keep authored widths and box sizing" {
  let page = LiveDomLayout::new(300, 240)
  let html =
    #|<main><input id="wide" value="72"><input type="number" id="fixed" style="width:124px;box-sizing:border-box"><input type="search" id="search"><div id="next"></div></main>
  let sheet =
    #|body{margin:0}main{display:flex;flex-direction:column;gap:6px}
    #|input{height:32px;border:1px solid;padding:0 12px;font-size:13px;line-height:20px}
    #|div{height:16px}
  page.set_document(html, css=[sheet])
  for width in [300.0, 200.0] {
    page.set_viewport(width, 240)
    let wide = scrolled_box(page, "wide")
    assert_eq(wide.width, width)
    assert_eq(wide.height, 34.0)
    assert_eq(scrolled_box(page, "fixed").width, 124.0)
    assert_eq(scrolled_box(page, "fixed").height, 32.0)
    assert_eq(scrolled_box(page, "search").height, 32.0)
    assert_eq(scrolled_box(page, "next").y, 116.0)
    assert_eq(page.ensure_layout().hit_test_id(width - 4, 16), Some("wide"))
    let runs = page.ensure_layout().cmds.filter(fn(cmd) { cmd.op == 5 })
    assert_eq(runs.length(), 1)
    assert_eq(runs[0].x, 13.0)
    assert_true(runs[0].y >= 1 && runs[0].y < 17)
  }
  page.set_document(html, css=[sheet + "main{align-items:flex-start}"])
  assert_true(scrolled_box(page, "wide").width < 200)
}

///|
test "painted input text and placeholders are absent from DOM text probes" {
  let page = LiveDomLayout::new(360, 240)
  let html =
    #|<main id="group"><input id="name" value="Example"><input id="empty" placeholder="Hint"><span>After</span></main>
  page.set_document(html, css=["main{display:flex;flex-direction:column}"])
  let rows = page.prepare_diagnostic_layout(live=true)
  assert_true(rows.contains("After"))
  assert_false(rows.contains("Example"))
  assert_false(rows.contains("Hint"))
}

///|
test "percentage radii use the final box after resizing" {
  let page = LiveDomLayout::new(80, 110)
  page.set_document("<div></div><aside></aside>", css=[
    "body{margin:0}div{width:50%;height:40px;background:#ffeedd;border-radius:50%}aside{width:20px;height:20px;border-radius:6px;background:#887766}",
  ])
  for w in [80.0, 40.0, 120.0] {
    page.set_viewport(w, 110)
    let fills = page.ensure_layout().cmds.filter(fn(c) { c.op == 1 })
    assert_true(fills.any(fn(c) { c.rgba == 0xffeeddffU && c.radius == (w / 4).min(20.0) }))
    assert_true(fills.any(fn(c) { c.rgba == 0x887766ffU && c.radius == 6.0 }))
  }
}

///|
test "transparent sRGB fills resolve scoped variables without applying alpha twice" {
  let sheet =
    #|:root{--tone:#246a97;--accent:var(--tone)}
    #|div{width:20px;height:20px;background:color-mix(in srgb, var(--accent) 10%, transparent)}
    #|.alt{--accent:#985412}
  let html =
    #|<div></div><div class="alt"></div><div style="background:#887766"></div>
  let dl = render_html_to_display_list(html, [sheet], 130, 120)
  let fills = dl.cmds.filter(fn(c) { c.op == 1 }).map(fn(c) { c.rgba })
  assert_true(fills.contains(0x246a971aU))
  assert_true(fills.contains(0x9854121aU))
  assert_true(fills.contains(0x887766ffU))
}

///|
test "hover selectors honor the desktop media type and retained ancestor chain" {
  let page = LiveDomLayout::new(240, 120)
  let css =
    #|body{margin:0}section{height:50px;background:#123456}i{display:block;height:12px}
    #|@media (hover:hover) and (pointer:fine){section:hover{background:#445566}section:hover i{height:24px}}
    #|@media (hover:none),(any-pointer:coarse){section{background:#119900}section i{height:38px}}
  let plain =
    #|<section data-crater-domid="7"><i id="label" data-crater-domid="8"></i></section>
  let hot =
    #|<section data-crater-domid="7" data-emoon-hover=""><i id="label" data-crater-domid="8" data-emoon-hover=""></i></section>
  for entry in [(plain, 12.0, 0x123456ffU), (hot, 24.0, 0x445566ffU), (plain, 12.0, 0x123456ffU)] {
    let (html, height, color) = entry
    page.set_document(html, css=[css])
    assert_eq(scrolled_box(page, "label").height, height)
    assert_eq(page.wheel_target(20, 8), 8)
    let dl = page.ensure_layout()
    assert_true(dl.cmds.any(fn(c) { c.op == 1 && c.rgba == color }))
  }
}

///|
test "a password field paints only masked text and never contributes a probe value" {
  let page = LiveDomLayout::new(240, 120)
  let html =
    #|<input type="password" id="pin" value="Example">
  page.set_document(html, css=["input{width:120px;height:24px;line-height:20px}"])
  let rows = page.prepare_diagnostic_layout(live=true)
  assert_false(rows.contains("Example"))
  assert_false(rows.contains("*******"))
  assert_eq(only_painted_run(page), "*******")
}

///|
test "split buttons retain their inner square edge for both fills and borders" {
  let dl = render_html_to_display_list(
    "<div id='control'></div>",
    [
      "body{margin:0}div{box-sizing:border-box;width:121px;height:42px;background:#132435;border:2px solid #fedcba;border-radius:14px;border-top-right-radius:0;border-bottom-right-radius:0}",
    ],
    240,
    120,
  )
  let paint = dl.cmds.filter(c => c.rgba == 0x132435ffU || c.rgba == 0xfedcbaffU)
  assert_eq(paint.length(), 4)
  for i in 0..<4 {
    let c = paint[i]
    assert_eq(c.op, if i < 2 { 1 } else { 2 })
    assert_eq(c.border_width, if i < 2 { 0.0 } else { 2.0 })
    assert_eq(c.radius, if i % 2 == 0 { 14.0 } else { 0.0 })
    assert_eq(c.w, 121.0)
    assert_eq(c.h, 42.0)
  }
  let splits = dl.cmds.filter(c => c.op == 3 && c.w < 121 && c.h == 42)
  assert_eq(splits.length(), 4)
  for i in [0, 2] {
    assert_eq(splits[i].x, 0.0)
    assert_eq(splits[i].x + splits[i].w, splits[i + 1].x)
    assert_eq(splits[i + 1].x + splits[i + 1].w, 121.0)
  }
  assert_eq(dl.boxes.filter(b => b.id == "control").length(), 1)
  assert_eq(dl.hit_test_id(120, 41), Some("control"))
}

///|
test "asymmetric corners share clip edges and keep the enclosing scroll clip" {
  let layout = LiveDomLayout::new(220, 160)
  layout.set_document(
    "<main><div id='row'></div><aside></aside></main>",
    css=[
      "body{margin:0}main{height:55px;width:140px;overflow:auto}div,aside{width:81px;height:61px}div{background:rgba(38,51,68,0.5);border-radius:5px 8px 11px 14px}aside{background:#102030;border-radius:5px}",
    ],
  )
  let dl = layout.ensure_layout()
  let radii = []
  let mut depth = 0
  let mut inner = 0
  let mut outer = 0
  for c in dl.cmds {
    match c.op {
      3 => depth += 1
      4 => {
        depth -= 1
        assert_true(depth >= 0)
      }
      1 if c.rgba == 0x26334480U => {
        radii.push(c.radius)
        inner = depth
      }
      1 if c.rgba == 0x102030ffU => outer = depth
      _ => ()
    }
  }
  assert_true(radii == [5.0, 8.0, 11.0, 14.0])
  assert_eq(inner, outer + 1)
  assert_true(outer > 0)
  assert_eq(depth, 0)
  assert_eq(dl.hit_test_id(50, 52), Some("row"))
  assert_eq(dl.hit_test_id(50, 56), None)
}

///|
test "zero blur inset rings paint inside borders back to front without changing hit geometry" {
  let dl = render_html_to_display_list(
    "<div id='pill'></div>",
    [
      "body{margin:0}div{width:80px;height:32px;box-sizing:border-box;border:2px solid #123456;border-radius:13px;background:#eeeeee;box-shadow:inset 0 0 0 2px #2468ac, inset 0 0 0 5px #315273}",
    ],
    200, 100,
  )
  let shapes = dl.cmds.filter(c =>
    c.rgba == 0x123456ffU || c.rgba == 0xeeeeeeffU ||
    c.rgba == 0x2468acffU || c.rgba == 0x315273ffU)
  assert_eq(shapes.map(c => c.rgba), [0xeeeeeeffU, 0x315273ffU, 0x2468acffU, 0x123456ffU])
  for c in [shapes[1], shapes[2]] {
    assert_eq((c.op, c.x, c.y, c.w, c.h), (2, 2.0, 2.0, 76.0, 28.0))
    assert_eq(c.radius, 11.0)
  }
  assert_eq(shapes[1].border_width, 5.0)
  assert_eq(shapes[2].border_width, 2.0)
  // Inset rings leave the outer arc unchanged. Its right and bottom
  // edges take input, but the transparent corner belongs to the layer below.
  assert_eq(dl.hit_test_id(79, 16), Some("pill"))
  assert_eq(dl.hit_test_id(67, 31), Some("pill"))
  assert_eq(dl.hit_test_id(79, 31), None)
  assert_eq(dl.hit_test_id(81, 31), None)
}

///|
test "inset ring opacity and spread respect the padding box and skip unsupported shadows" {
  let dl = render_html_to_display_list(
    "<article><div></div><aside></aside></article>",
    [
      "body{margin:0}article{opacity:0.5}div,aside{width:50px;height:20px}div{box-shadow:0 0 0 20px #123456, inset 0 0 0 24px #3489ab}aside{box-shadow:inset 0 1px 0 6px #123456, inset 0 0 5px 2px #123456, inset 0 0 0 -1px #123456}",
    ],
    200, 100,
  )
  assert_false(dl.cmds.any(c => (c.rgba >> 8) == 0x123456U))
  guard dl.cmds.filter(c => c.rgba == 0x3489ab80U) is [fill] else {
    fail("spread covers the whole padding box")
  }
  assert_eq((fill.op, fill.w, fill.h), (1, 50.0, 20.0))
}

///|
test "inset outlines resolve inherited and fallback variables in sheet and inline declarations" {
  let page = LiveDomLayout::new(240, 180)
  let html =
    #|<html style="--hairline:1px"><body><div id="a"></div><aside style="--width:4px;--ink:#247fc8"><div id="b" style="box-shadow:inset 0 0 0 var(--width,2px) var(--ink,#222)"></div></aside></body></html>
  let css = [
    "body{margin:0;--border:#0000001f}div{width:80px;height:30px}#a{box-shadow:inset 0 0 0 var(--hairline,.5px) var(--outline,var(--border))}",
  ]
  page.set_document(html, css~)
  let dl = page.ensure_layout()
  assert_true(dl.cmds.any(c => c.op == 2 && c.rgba == 0x0000001fU && c.border_width == 1.0))
  assert_true(dl.cmds.any(c => c.op == 2 && c.rgba == 0x247fc8ffU && c.border_width == 4.0))
  page.set_document(html, css=css + ["#a{--outline:transparent}"])
  assert_false(page.ensure_layout().cmds.any(c => c.rgba == 0x0000001fU))
}

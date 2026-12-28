///|
test "font inherit carries absolute leading and light weight under centered block" {
  let dl = render_html_to_display_list("<div><h1>Hi</h1></div>", [
    "body,h1{margin:0}div{width:200px;text-align:center;font-weight:300;line-height:38px}h1{font:inherit}",
  ], 320, 200)
  let runs = dl.cmds.filter(fn(cmd) { cmd.op == 5 })
  assert_eq(runs.length(), 1)
  assert_eq(runs[0].radius, 38.0)
  assert_eq(runs[0].border_width, 300.0)
  assert_true(runs[0].x > 70 && runs[0].x < 100)
}

///|
test "standalone calculated leading is inherited through display contents" {
  let layout = LiveDomLayout::new(400, 200)
  let html =
    #|<div id="box"><span><b>hello</b></span></div>
  layout.set_document(html, css=["div{--step:3px;font-size:15px;line-height:calc(23px + var(--step))}span{display:contents}b{line-height:inherit}"])
  guard layout.get_bounding_client_rect("box") is Some(box) else { fail("box") }
  assert_eq(box.height, 26.0)
}

///|
test "inline font bounds exclude leading without shrinking the text line" {
  let layout = LiveDomLayout::new(500, 200)
  let html =
    #|<div id="line">First <span id="run">middle</span> last</div>
  layout.set_document(html, css=["body{margin:0}div{font-size:16px;line-height:40px}"])
  guard layout.get_bounding_client_rect("line") is Some(line) else { fail("line") }
  guard layout.get_bounding_client_rect("run") is Some(run) else { fail("run") }
  assert_eq(line.height, 40.0)
  if measure_run(b"middle", 6, b"", 0, 16.0, 400.0, -2.0) > 0 {
    assert_true(run.height > 0 && run.height < line.height)
    assert_eq(2.0 * (run.y - line.y) + run.height, line.height)
  }
}

///|
test "percentage branch of a minimum keeps intrinsic column content" {
  let layout = LiveDomLayout::new(400, 200)
  let html =
    #|<main><section id="stack"><div id="item"><span>hello</span></div></section></main>
  layout.set_document(html, css=["body{margin:0}main,section{display:flex;flex-direction:column;align-items:flex-end}section{min-width:0;max-width:min(250px,80%)}div{padding:10px;max-width:100%}"])
  guard layout.get_bounding_client_rect("stack") is Some(stack) else { fail("stack") }
  guard layout.get_bounding_client_rect("item") is Some(item) else { fail("item") }
  assert_true(stack.width > 20 && stack.width <= 250)
  assert_eq(stack.width, item.width)
}

///|
test "anonymous inline flex text contributes its first baseline" {
  let layout = LiveDomLayout::new(400, 200)
  let html =
    #|<div id="line">before <span>item</span> after</div>
  layout.set_document(html, css=["div{font-size:16px;line-height:24px}span{display:inline-flex;line-height:20px}"])
  guard layout.get_bounding_client_rect("line") is Some(line) else { fail("line") }
  assert_eq(line.height, 24.0)
}

///|
test "inline flex takes its baseline from a decorated link" {
  let layout = LiveDomLayout::new(500, 200)
  let html =
    #|<div id="line">before <b id="run">middle</b> after <code><a><i></i>link</a></code></div>
  let css =
    #|div{font-size:14px;line-height:24px}code{font-size:12px;line-height:19px;display:inline-flex;border:1px solid;align-items:center}a{display:inline-block;position:relative;border:2px solid}i{display:inline-block;width:12px;height:12px}
  layout.set_document(html, css=[css])
  guard layout.get_bounding_client_rect("line") is Some(line) else { fail("line") }
  guard layout.get_bounding_client_rect("run") is Some(run) else { fail("run") }
  assert_true((2.0 * (run.y - line.y) + run.height - 24.0).abs() < 0.001)
}

///|
test "ideographic tail fills the first line before wrapping" {
  if measure_run(b"middle", 6, b"", 0, 16.0, 400.0, -2.0) < 0 { return }
  let html =
    #|<div>abc <b>wideword</b>甲乙丙丁戊己庚辛壬癸</div>
  let dl = render_html_to_display_list(html, ["body{margin:0}div{font-size:16px;line-height:24px;width:176px}"], 400, 200)
  let parts = dl.cmds.filter(fn(cmd) { cmd.op == 5 })
  assert_eq(parts.length(), 4)
  assert_true(parts[2].x > parts[1].x && parts[3].x == 0)
  assert_eq(parts[3].y - parts[2].y, 24.0)
}

///|
test "shorthand variable keeps leading when size is overridden" {
  let layout = LiveDomLayout::new(400, 200)
  let html =
    #|<div id="box">hello</div>
  layout.set_document(html, css=["div{--type:calc(12px + 0px) / calc(28px + 0px) monospace;font:var(--type);font-size:14px!important}"])
  guard layout.get_bounding_client_rect("box") is Some(box) else { fail("box") }
  assert_eq(box.height, 28.0)
}

///|
test "multi-word inline advances by the full single line" {
  let layout = LiveDomLayout::new(600, 100)
  let html =
    #|<div>one <span id="run">“Wi-Fi 示例文本内容”</span> next</div>
  layout.set_document(html, css=["div{font-family:system-ui;font-size:14px;line-height:24px}"])
  guard layout.get_bounding_client_rect("run") is Some(run) else { fail("run") }
  let bytes = @utf8.encode("“Wi-Fi 示例文本内容”")
  let expected = measure_run(bytes, bytes.length(), b"system-ui", 9, 14.0, 400.0, -1.0)
  if expected > 0 { assert_eq(run.width, expected.to_double()) }
}

///|
test "a unitless line height scales across a form control font reset" {
  let page = LiveDomLayout::new(320, 220)
  let html =
    #|<main><button id="a">First</button><button id="b">Second</button><button id="c">Third</button></main>
  let sheet =
    #|body{margin:0;font-size:16px;line-height:1.5}
    #|main{display:flex;flex-direction:column}button{display:flex;font:inherit;font-size:12px;padding:0;border:0}
    #|#b{line-height:1}#c{line-height:21px}
  page.set_document(html, css=[sheet])
  assert_eq(scrolled_box(page, "a").height, 18.0)
  assert_eq(scrolled_box(page, "b").height, 12.0)
  assert_eq(scrolled_box(page, "c").height, 21.0)
  page.set_document(html, css=[sheet + "body{line-height:25px}"])
  assert_eq(scrolled_box(page, "a").height, 25.0)
}

///|
test "normal leading in inline flex follows the resolved glyphs through a span" {
  let page = LiveDomLayout::new(320, 220)
  let html =
    #|<main style="--ui-font-size:16px"><button id="menu"><i></i><span id="name">メニュー</span></button></main>
  let sheet =
    #|body{margin:0;font-family:sans-serif}main{display:flex;flex-direction:column}
    #|button{display:inline-flex;align-items:center;padding:0;border:0;font:inherit;font-size:12.5px}
    #|i{width:10px;height:10px}
  page.set_document(html, css=[sheet])
  let bytes = @utf8.encode("メニュー")
  let natural = measure_run(bytes, bytes.length(), b"", 0, 12.5, 400, -2.0)
  if @linux_text.require_grayscale_raster() is Ok(_) && natural > 0 {
    assert_eq(scrolled_box(page, "menu").height, natural.to_double().max(10.0))
    assert_eq(scrolled_box(page, "name").height, natural.to_double())
  }
  page.set_document(html, css=[sheet + "button{line-height:12px}"])
  assert_eq(scrolled_box(page, "menu").height, 12.0)
}

///|
test "a solitary inline keeps its shaped advance without collapsing the block strut" {
  let page = LiveDomLayout::new(500, 220)
  let html =
    #|<p id="line"><span id="phrase">Read the next chapter.</span></p><div id="next"></div>
  let sheet =
    #|body,p{margin:0;font-family:sans-serif;font-size:14px;line-height:30px}div{height:12px}
  page.set_document(html, css=[sheet])
  let phrase = scrolled_box(page, "phrase")
  let text = b"Read the next chapter."
  let family = @utf8.encode(web_family("sans-serif", "Read the next chapter."))
  let advance = web_measure(text, text.length(), family, family.length(), 14.0, 400, -1.0)
  if advance > 0 {
    assert_eq(phrase.width, advance)
    assert_true(phrase.height < 30)
    assert_eq(2.0 * phrase.y + phrase.height, 30.0)
  }
  assert_eq(scrolled_box(page, "next").y, 30.0)
  page.set_viewport(80, 220)
  assert_true(scrolled_box(page, "next").y > 30.0)
}

///|
test "spaces after fallback glyphs keep the primary font's advance" {
  if @linux_text.require_grayscale_raster() is Err(_) { return }
  let family = @utf8.encode(web_family("sans-serif", "次の章"))
  fn width(text : String) -> Double {
    let run = @utf8.encode(text)
    web_measure(run, run.length(), family, family.length(), 13, 400, -1)
  }
  let gap = width("章 b") - width("章") - width("b")
  // Three independently rounded widths may differ by two LayoutUnits.
  assert_true((gap - width(" ")).abs() <= 2.0 / 64.0)
  assert_true((width("章  b") - width("章 b") - width(" ")).abs() <= 2.0 / 64.0)
}

///|
test "the CSS line origin is rounded independently of fractional half-leading" {
  if @linux_text.require_grayscale_raster() is Err(_) {
    return
  }
  for text in ["Night reading", "夜の読書", "1日の散歩"] {
    let family = web_family("sans-serif", text)
    for size in [10.0, 11.0, 12.0, 12.5, 13.0, 14.0, 15.0, 16.0] {
      fn origin(y : Double) -> Double {
        text_ink(2.25, y, 180, 24, size * 1.5, family, text, size, 400).1
      }
      let y = origin(24)
      assert_eq(origin(24.25), y)
      assert_eq(origin(24.5), y + 1)
      assert_eq(origin(24.75), y + 1)
      assert_eq(origin(25.0), y + 1)
    }
  }
}

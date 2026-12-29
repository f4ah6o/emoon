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
  let advance = web_measure(text, text.length(), family, family.length(), 14.0, 400, -1.0, 0, 0.0)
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
    web_measure(run, run.length(), family, family.length(), 13, 400, -1, 0, 0.0)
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

///|
test "text-autospace normal adds one eighth em at CJK and letter or number boundaries" {
  if @linux_text.require_grayscale_raster() is Err(_) { return }
  for size in [12.0, 12.5, 16.0] {
    for (text, count) in [
      ("1日", 1), ("日A", 1), ("Aあ", 1), ("第2章", 2),
      ("月e\u{0301}日", 2), ("日 A", 0), ("日。A", 0),
      ("日Ｆ", 0), ("章１", 0), ("123", 0), ("a b", 0), ("漢字", 0),
    ] {
      let family = @utf8.encode(web_family("sans-serif", text))
      let b = @utf8.encode(text)
      fn width(mode : Int) -> Double {
        web_measure(b, b.length(), family, family.length(), size, 400, -1, mode, 0.0)
      }
      assert_eq(width(1) - width(0), count.to_double() * size / 8)
    }
  }
}

///|
test "text-autospace is inherited, can reset and keeps DOM and paint strings unmodified" {
  if @linux_text.require_grayscale_raster() is Err(_) { return }
  let page = LiveDomLayout::new(600, 120)
  let html =
    #|<main><p><span id="one">第2章</span></p><p class="raw"><span id="two">第2章</span></p><p class="raw"><span id="three" style="text-autospace:normal">第2章</span></p></main>
  let css =
    #|body,p{margin:0;font-family:sans-serif;font-size:16px;line-height:26px}
    #|main{text-autospace:normal}.raw{text-autospace:no-autospace}
  page.set_document(html, css=[css])
  let dl = page.ensure_layout()
  let runs = dl.cmds.filter(c => c.op == 5)
  assert_eq(runs.map(c => dl.text_autospace(c)), [true, false, true])
  let one = scrolled_box(page, "one")
  let two = scrolled_box(page, "two")
  assert_eq(one.width - two.width, 4.0)
  assert_eq(one.width, scrolled_box(page, "three").width)
  for c in runs {
    let i = c.text_offset.reinterpret_as_int()
    let n = c.text_len.reinterpret_as_int()
    assert_eq(@utf8.decode(dl.text_pool[i:i+n]), "第2章")
  }
  assert_true(page.get_bounding_client_rect("text-spaced") is None)
  let probe = page.prepare_frame_probes(Map([("one", true)]), []).stringify()
  assert_true(probe.contains("第2章"))
}

///|
test "text-autospace ellipsis maps shaped indices back to complete source clusters" {
  if @linux_text.require_grayscale_raster() is Err(_) { return }
  let label = "第2章Aのe\u{0301}本5冊"
  let page = LiveDomLayout::new(66, 80)
  let css = "body{margin:0;font-family:sans-serif;font-size:14px;line-height:20px;text-autospace:normal}div{white-space:nowrap;overflow:hidden;text-overflow:ellipsis}"
  page.set_document("<div>" + label + "</div>", css=[css])
  let family = @utf8.encode(web_family("sans-serif", label))
  for width in [34.0, 49.0, 66.0, 78.0, 93.0] {
    page.set_viewport(width, 80)
    let run = only_painted_run(page)
    assert_true(run.has_suffix("…"))
    assert_true(label.has_prefix(run[:run.length() - 1].to_owned()))
    assert_false(run.has_suffix("e…"))
    let b = @utf8.encode(run)
    let advance = web_measure(b, b.length(), family, family.length(), 14, 400, -1, 1, 0.0)
    assert_true(advance > 0 && advance <= width)
  }
  page.set_viewport(400, 80)
  assert_eq(only_painted_run(page), label)
}

///|
test "fallback glyphs do not inflate a solitary inline or move the next paragraph" {
  if @linux_text.require_grayscale_raster() is Err(_) { return }
  let page = LiveDomLayout::new(420, 180)
  let html =
    #|<p><span id="latin">Book</span></p><p><span id="mixed">第2章</span></p><p id="next">More</p>
  page.set_document(html, css=[
    "body,p{margin:0;font-family:sans-serif;font-size:16px;line-height:36px}",
  ])
  let latin = scrolled_box(page, "latin")
  let mixed = scrolled_box(page, "mixed")
  assert_eq(latin.height, mixed.height)
  assert_eq(mixed.y - latin.y, 36.0)
  assert_eq(latin.y, ((36.0 - latin.height) / 2.0).floor())
  assert_eq(scrolled_box(page, "next").y, 72.0)
}

///|
test "scrolling reuses natural run metrics but snaps each new line origin" {
  if @linux_text.require_grayscale_raster() is Err(_) { return }
  let cache = InkCache::new()
  let family = web_family("sans-serif", "Page 1")
  fn origin(y : Double) -> Double raise {
    let before = text_ink(12.25, y, 100, 20, 21, family, "Page 1", 14, 400)
    let after = text_ink(12.25, y, 100, 20, 21, family, "Page 1", 14, 400, cache~)
    assert_eq(after, before)
    after.1
  }
  let first = origin(92.25)
  assert_eq(origin(31.75), first - 60)
  assert_eq(origin(31.25), first - 61)
  assert_eq(cache.runs.length(), 1)
  for (text, font, size, weight) in [
    ("Page 2", family, 14.0, 400.0),
    ("Page 1", web_family("serif", "Page 1"), 14.0, 400.0),
    ("Page 1", family, 12.0, 400.0),
    ("Page 1", family, 14.0, 700.0),
  ] {
    assert_true(
      ink_measure(text, font, size, weight, cache~) ==
      ink_measure(text, font, size, weight),
    )
  }
  assert_eq(cache.runs.length(), 5)
  cache.units = 65536
  assert_true(
    ink_measure("Page 3", family, 14, 400, cache~) ==
    ink_measure("Page 3", family, 14, 400),
  )
  assert_eq(cache.runs.length(), 5)
}

///|
test "text metrics are private to the layout and survive a wheel frame only" {
  if @linux_text.require_grayscale_raster() is Err(_) { return }
  let page = LiveDomLayout::new(250, 160)
  page.set_document(
    "<article data-crater-domid='84'><div>North</div><div>South</div></article>",
    css=["body{margin:0}article{height:120px;overflow:auto}div{height:100px;line-height:20px}"],
  )
  let first = page.ensure_layout()
  let cache = page.source.unwrap().ink
  let count = cache.runs.length()
  assert_true(count >= 2)
  assert_eq(page.wheel(32, 32, 0, 16), Some(84))
  let moved = page.ensure_layout()
  assert_eq(page.reflow_count(), 1)
  assert_eq(page.source.unwrap().ink.runs.length(), count)
  assert_true(first.text_pool == moved.text_pool)
  let a = first.cmds.filter(c => c.op == 5)
  let b = moved.cmds.filter(c => c.op == 5)
  assert_eq(a.length(), 2)
  assert_eq(b[0].y, a[0].y - 16)
  page.set_document("<article></article>")
  ignore(page.ensure_layout())
  assert_eq(page.source.unwrap().ink.runs.length(), 0)
}

///|
test "shared Pango map preserves unwrapped platform metrics and fallback faces" {
  if @linux_text.require_grayscale_raster() is Err(_) { return }
  let simple = @text.TextDocument::new("Hg").unwrap()
  // Pango versions predating fractional advances retain the native path.
  if natural_metrics(simple, "sans-serif", 14, 400) is None {
    assert_true(styled_metrics(simple, "sans-serif", 14, 400, -1) is Ok(_))
    return
  }
  for family in ["Liberation Sans,Noto Sans CJK JP", "DejaVu Serif", "system-ui"] {
    for (size,weight) in [(12.0,400), (13.5,600), (20.0,700)] {
      for text in ["Way", "1日 2章", "e\u{0301}lan", "a\tb", "a\n次", "עכבר", "🖍"] {
        let doc = @text.TextDocument::new(text).unwrap()
        let original = @linux_text.measure_styled_run(doc, family, size, weight).unwrap()
        let shared = natural_metrics(doc, family, size, weight).unwrap()
        assert_true(shared == original)
      }
    }
  }
}

///|
test "native metric output is bounded and unsupported input stays on the platform path" {
  let text = @utf8.encode("Ab")
  let font = @utf8.encode("sans-serif")
  let out = FixedArray::make(7, -16.0)
  for capacity in [0, 5, 7] {
    assert_eq(web_natural_metrics(text, 2, font, font.length(), 13, 400, out, capacity), 0)
  }
  assert_eq(web_natural_metrics(text, 2, font, font.length(), 0, 400, out, 6), 0)
  assert_eq(web_natural_metrics(text, 2, font, font.length(), 13, 1001, out, 6), 0)
  assert_eq(web_natural_metrics(b"\xff", 1, font, font.length(), 13, 400, out, 6), 0)
  assert_eq(web_natural_metrics(text, 2, b"a\x00b", 3, 13, 400, out, 6), 0)
  assert_true(out.iter().all(x => x == -16.0))
  ignore(web_natural_metrics(text, 2, font, font.length(), 13, 400, out, 6))
  assert_eq(out[6], -16.0)
  let doc = @text.TextDocument::new("Ab").unwrap()
  assert_true(natural_metrics(doc, "  ", 13, 400) is None)
}

///|
test "computed font weight survives plain and display contents wrappers" {
  let html =
    #|<div><span><span>Title</span></span><span class="slot"><span>Subtitle</span></span><span class="reset">Regular</span><span><strong>Strong</strong></span><span class="reset"><em>Child</em></span></div>
  let dl = render_html_to_display_list(html, [
    "div{font-weight:600}.slot{display:contents}.reset{font-weight:normal}",
  ], 760, 180)
  let runs = dl.cmds.filter(c => c.op == 5)
  assert_eq(runs.map(c => c.border_width), [600.0, 600.0, 400.0, 700.0, 400.0])
}

///|
test "inline weight and custom properties respect nearer font resets" {
  let html =
    #|<main style="font-weight:300"><span>Light</span><div class="var"><span><span>Medium</span></span></div><div style="font:14px Arial"><span>Normal</span></div><b style="font-weight:inherit">Inherited</b></main>
  let dl = render_html_to_display_list(html, [
    "main{--label-weight:500}.var{font-weight:var(--label-weight)}",
  ], 600, 220)
  let runs = dl.cmds.filter(c => c.op == 5)
  assert_eq(runs.map(c => c.border_width), [300.0, 500.0, 400.0, 300.0])
}

///|
test "changing size on a nested label keeps the ancestor weight" {
  let html =
    #|<div style="font-weight:600;font-size:18px"><span><span class="name">Reports</span></span><span class="slot"><span><span class="name">Billing</span></span></span></div>
  let dl = render_html_to_display_list(html, [
    "div{white-space:nowrap}span{display:inline-flex;align-items:center}.slot{display:contents}.name{font-size:14px;line-height:20px;letter-spacing:0}",
  ], 600, 220)
  let runs = dl.cmds.filter(c => c.op == 5)
  assert_eq(runs.map(c => c.border_width), [600.0, 600.0])
  assert_eq(runs.map(c => c.font_size), [14.0, 14.0])
}

///|
test "a short inline flex label aligns to its surrounding line, including through wrappers" {
  if @linux_text.require_grayscale_raster() is Err(_) { return }
  let page = LiveDomLayout::new(580, 420)
  let html =
    #|<div id="line"><span class="mini" id="first">A</span></div><div id="outer"><span><span class="mini" id="nested">B</span></span></div><div><span class="mini" id="top">C</span></div><div class="flex" id="row"><span class="mini" id="flex">D</span></div>
  page.set_document(html, css=[
    "body{margin:0}div{font:18px/24px Arial;white-space:nowrap}span{display:inline-flex;align-items:center}.mini{font:6px/10px 'Liberation Mono'}#top{vertical-align:top}.flex{display:flex}",
  ])
  let line = scrolled_box(page, "line")
  let outer = scrolled_box(page, "outer")
  let first = scrolled_box(page, "first")
  let nested = scrolled_box(page, "nested")
  let top = scrolled_box(page, "top")
  let flex = scrolled_box(page, "flex")
  assert_eq(first.height, 10.0)
  assert_true(first.y > line.y)
  assert_true(line.height >= 24.0)
  assert_eq(outer.y, line.y + line.height)
  assert_eq(nested.y - outer.y, first.y - line.y)
  assert_eq(top.y, outer.y + outer.height)
  assert_eq(flex.y, scrolled_box(page, "row").y)
}

///|
test "letter spacing is per grapheme, including the last, without spacing a synthetic gap" {
  if @linux_text.require_grayscale_raster() is Err(_) { return }
  let font = @utf8.encode("Arial,Liberation Sans,Noto Sans CJK JP")
  fn advance(label : String, gap : Double) -> Double {
    let bytes = @utf8.encode(label)
    web_measure(bytes, bytes.length(), font, font.length(), 14, 400, -1, 1, gap)
  }
  for (label, count) in [("A", 1.0), ("Cafe\u{301}", 4.0), ("A日B", 3.0), ("A B", 3.0)] {
    let natural = advance(label, 0)
    assert_true(natural > 0)
    for gap in [-0.5, 0.75, 2.0] {
      let width = advance(label, gap)
      assert_true((width - natural - count * gap).abs() < 0.02)
      let bytes = @utf8.encode(label)
      assert_eq(web_measure(bytes, bytes.length(), font, font.length(), 14, 400, width, 1, gap), 1.0)
      assert_eq(web_ellipsis(bytes, bytes.length(), font, font.length(), 14, 400, width, 1, gap), bytes.length())
    }
    assert_eq(advance(label, 129), -1.0)
  }
}

///|
test "positive and negative spacing survive in the text command metadata" {
  let html =
    #|<main><div id="a">Photo</div><div id="b">Photo</div><div id="c">Photo</div></main>
  let dl = render_html_to_display_list(html, [
    "main{font:14px/20px Arial;text-autospace:normal}div{display:inline-flex;white-space:nowrap}#a{letter-spacing:1.5px}#b{letter-spacing:-0.5px}",
  ], 480, 200)
  let runs = dl.cmds.filter(c => c.op == 5)
  assert_eq(runs.map(c => dl.letter_spacing(c)), [1.5, -0.5, 0.0])
  assert_true(runs.all(c => dl.text_autospace(c)))
}

///|
test "overriding font size preserves absolute leading declared in a different rule" {
  let page = LiveDomLayout::new(500, 360)
  let html =
    #|<div class="small"><span class="name" id="caption">Settings</span><span class="other" id="scaled">Options</span></div>
  let common = "body{margin:0}div{font-size:18px;line-height:24px}span{display:inline-flex;align-items:center}.name{font-size:12px;line-height:20px}.other{font-size:12px;line-height:1.5}"
  for (size, h) in [("14px", 21.0), ("16px", 24.0)] {
    page.set_document(html, css=[common + ".small span{font-size:" + size + "}"])
    assert_eq(scrolled_box(page, "caption").height, 20.0)
    assert_eq(scrolled_box(page, "scaled").height, h)
  }
}

///|
test "line height from a font shorthand reaches a control inheriting its font" {
  let page = LiveDomLayout::new(320, 220)
  let html =
    #|<main><button id="item"><span id="label">Far corner</span></button></main>
  for (font, size, height) in [
    ("16px/24px Arial", "", 24.0),
    ("16px/24px Arial", "font-size:12px", 24.0),
    ("16px/1.5 Arial", "font-size:12px", 18.0),
    ("bold 16px/26px Arial", "", 26.0),
    ("16px/24px Arial", "line-height:21px", 21.0),
  ] {
    page.set_document(html, css=[
      "body{margin:0;font:" + font + "}main{display:flex;flex-direction:column}" +
      "button{display:flex;padding:0;border:0;font:inherit;" + size + "}",
    ])
    assert_eq(scrolled_box(page, "item").height, height)
    assert_eq(scrolled_box(page, "label").height, height)
  }
}

///|
test "a winning font resets leading but an important explicit line height still wins" {
  let page = LiveDomLayout::new(320, 220)
  for (rule, height) in [
    ("body{line-height:31px}body{font:16px/24px Arial}", 24.0),
    ("body{font:16px/24px Arial}body{line-height:31px}", 31.0),
    ("body{line-height:31px!important}body{font:16px/24px Arial}", 31.0),
    ("body{font:16px/24px Arial!important}body{line-height:31px}", 24.0),
  ] {
    page.set_document("<button id=sample>Open</button>", css=[
      rule + "button{display:flex;font:inherit;border:0;padding:0}",
    ])
    assert_eq(scrolled_box(page, "sample").height, height)
  }
}

///|
test "bold font shorthand survives a font-inheriting control and its inline label" {
  for (rule, weight) in [
    ("body{font:bold 16px/26px Arial}", 700.0),
    ("body{font-weight:300}body{font:bold 16px/26px Arial}", 700.0),
    ("body{font:bold 16px/26px Arial}body{font-weight:300}", 300.0),
    ("body{font-weight:300!important}body{font:bold 16px/26px Arial}", 300.0),
    ("body{font:16px/26px Arial}", 400.0),
  ] {
    let dl = render_html_to_display_list(
      "<button><span>Amber</span></button>",
      [rule + "button{display:flex;font:inherit;border:0;padding:0}"], 320, 160)
    assert_eq(dl.cmds.filter(c => c.op == 5).map(c => c.border_width), [weight])
  }
}

///|
test "soft-wrapped inline labels retain a single box but paint aligned text per line" {
  guard @linux_text.require_grayscale_raster() is Ok(_) else { return }
  let page = LiveDomLayout::new(400, 220)
  let text = "Very long line will wrap here"
  let family = web_family("Arial", text)
  guard ink_measure("Hg", family, 16, 400) is Some(font) else { fail("missing font") }
  let (a, d) = font_edges(font)
  let top = ((20.0 - a - d) / 2).floor()
  fn width(value : String) -> Double {
    let bytes = @utf8.encode(value)
    let face = @utf8.encode(family)
    web_measure(bytes, bytes.length(), face, face.length(), 16, 400, -1, 0, 0)
  }
  let first = width("Very long line will wrap")
  let second = width("here")
  let room = (first + width(text)) / 2
  for (tag, align, factor) in [
    ("div", "left", 0.0), ("div", "right", 1.0), ("button", "center", 0.5),
  ] {
    page.set_document("<" + tag + " id='box'><span id='label'>" + text + "</span></" + tag + ">", css=[
      "body{margin:0}#box{display:block;font:16px/20px Arial;border:0;padding:0;" +
      "width:\{room}px;height:48px;text-align:" + align + "}",
    ])
    let box = scrolled_box(page, "box")
    let dl = page.ensure_layout()
    let runs = dl.cmds.filter(c => c.op == 5)
    assert_eq(runs.length(), 2)
    let mut joined = ""
    for c in runs {
      let i = c.text_offset.reinterpret_as_int()
      joined += @utf8.decode(dl.text_pool[i:i + c.text_len.reinterpret_as_int()])
    }
    assert_eq(joined, text)
    let label = scrolled_box(page, "label")
    assert_true((label.width - first).abs() < 0.02)
    assert_eq(label.height, 20.0 + a + d)
    assert_eq(label.y, box.y + top + (if tag == "button" { 4 } else { 0 }))
    assert_true((label.x - box.x - factor * (box.width - first)).abs() < 0.02)
    assert_eq(runs[0].x, label.x)
    assert_eq(runs[0].y, label.y)
    assert_true((runs[1].x - box.x - factor * (box.width - second)).abs() < 0.02)
    assert_eq(runs[1].y - runs[0].y, 20.0)
  }
}

///|
test "wrapped direct text inside a flex or grid item preserves the item and every space" {
  guard @linux_text.require_grayscale_raster() is Ok(_) else { return }
  let page = LiveDomLayout::new(400, 220)
  let text = "Café two Café two Café two"
  let html = "<div><span id='item'>" + text + "</span></div>"
  for display in ["grid", "flex"] {
    let base = "body{margin:0}div{display:" + display + ";align-items:start}" +
      "#item{font:16px/20px Arial;width:77px;text-align:center}"
    page.set_document(html, css=[base])
    let dl = page.ensure_layout()
    let runs = dl.cmds.filter(c => c.op == 5)
    assert_eq(runs.length(), 3)
    let item = scrolled_box(page, "item")
    assert_eq(item.width, 77.0)
    assert_eq(item.height, 60.0)
    let mut joined = ""
    for i, c in runs {
      let off = c.text_offset.reinterpret_as_int()
      joined += @utf8.decode(dl.text_pool[off:off + c.text_len.reinterpret_as_int()])
      assert_true(c.x > item.x && c.x < item.x + item.width / 2)
      assert_eq(c.y, runs[0].y + i.to_double() * 20)
    }
    assert_eq(joined, text)
    page.set_document(html, css=[base + "#item{white-space:nowrap}"])
    assert_eq(only_painted_run(page), text)
  }
}

///|
test "a soft-wrapped label scrolls as one target and keeps the complete probe text" {
  guard @linux_text.require_grayscale_raster() is Ok(_) else { return }
  let page = LiveDomLayout::new(260, 170)
  let text = "Café two Café two Café two"
  page.set_document("<div id='port' data-crater-domid='51'><span id='tag'>" + text +
    "</span></div>", css=[
    "body{margin:0}div{font:16px/20px Arial;width:77px;height:20px;overflow:hidden}",
  ])
  guard ink_measure("Hg", web_family("Arial", text), 16, 400) is Some(font) else {
    fail("missing font")
  }
  let (ascent, descent) = font_edges(font)
  let top = ((20.0 - ascent - descent) / 2).floor()
  for y in [0.0, 20.0, 40.0, 0.0] {
    page.request_scroll(51, 0, y)
    let probe = page.prepare_frame_probes(Map([("tag", true)]), []).stringify()
    assert_true(probe.contains(text))
    let list = page.ensure_layout()
    assert_eq(list.hit_test_id(12, 10), Some("tag"))
    assert_true(list.hit_test_id(12, 34) != Some("tag"))
    let label = scrolled_box(page, "tag")
    assert_eq(label.y + y, top)
    guard page.scroll.ports.get(51) is Some(port) else { fail("missing scroll port") }
    assert_eq(port.max_y, 40.0)
    assert_eq(port.max_x, 0.0)
  }
}

///|
test "line break output is bounded and uses complete UTF-8 clusters" {
  guard @linux_text.require_grayscale_raster() is Ok(_) else { return }
  let family = @utf8.encode(web_family("Arial", ""))
  let out = FixedArray::make(7, -1)
  fn count(text : String, room : Double, capacity : Int) -> Int {
    let bytes = @utf8.encode(text)
    web_line_boxes(bytes, bytes.length(), family, family.length(), 16, 400, room, out, capacity)
  }
  let part = "Cafe\u{301} "
  let text = part + part + part.trim().to_owned()
  assert_eq(count(text, 44, 3), 0)
  assert_eq(count(text, 44, 4), 0)
  assert_eq(count(text, 44, 6), 3)
  assert_eq(out[0], @utf8.encode(part).length())
  assert_eq(out[2], 2 * out[0])
  assert_eq(out[4], @utf8.encode(text).length())
  assert_eq(out[1], out[5])
  assert_eq(out[6], -1)
  assert_eq(count("first\nsecond", 69, 6), 0)
  assert_eq(count("longunbrokenword", 8, 6), 0)
  assert_eq(count(text, 0, 6), 0)
  assert_eq(count(text, 1048577, 6), 0)
}

///|
test "wrapped inline leading belongs to the padded parent, never to a second scroll port" {
  guard @linux_text.require_grayscale_raster() is Ok(_) else { return }
  let page = LiveDomLayout::new(260, 170)
  let html =
    #|<div id="clip" data-crater-domid="91"><span id="name" data-crater-domid="92">Café two Café ten Café six</span></div>
  page.set_document(html, css=[
    "body{margin:0}div{font:16px/20px Arial;width:77px;height:20px;" +
    "overflow:hidden;padding:4px 0 8px}",
  ])
  page.request_scroll(91, 0, 500)
  let _ = page.ensure_layout()
  guard page.scroll.ports.get(91) is Some(port) else { fail("missing scroll port") }
  assert_eq(port.rect.height, 32.0)
  assert_eq(port.max_y, 40.0)
  assert_eq(port.y, 40.0)
  assert_false(page.scroll.ports.contains(92))
  assert_false(page.scroll.by_id.contains("span#name"))
}

///|
test "font stacks advance past missing names, respecting quotes and order" {
  guard @linux_text.require_grayscale_raster() is Ok(_) else { return }
  let availability = Map([
    ("local one", "Local One"),
    ("local two", "Local Two"),
    ("missing", ""),
    ("serif", "Local Serif"),
    ("monospace", ""),
  ])
  for
    (list, expected) in [
      ("'Missing', 'Local One', Local Two", "Local One,Local Two"),
      (
        "'Missing, Local One', \"Local Two\", serif", "Local Two,Times New Roman,Liberation Serif",
      ),
      ("Missing, monospace, Local One", "DejaVu Sans Mono,monospace,Local One"),
      ("Local One, serif", "Local One,Times New Roman,Liberation Serif"),
      ("'monospace', Local Two", "Local Two"),
      ("'serif', Local Two", "Local Serif,Local Two"),
      ("Local   One, Local One", "Local One"),
    ] {
    assert_eq(web_family_stack(list, availability), Some(expected))
  }
  for
    invalid in [
      "'Missing, serif", "'Missing' suffix, serif", "var(--bad),serif", "Local One, ",
      ", Local Two", "Local One,,Local Two",
    ] {
    assert_eq(web_family_stack(invalid, availability), None)
  }
  for pattern in ["15px", "bold 15px/22px", "italic 15px / 1.3"] {
    assert_eq(
      shorthand_families(pattern + " 'Missing', monospace"),
      Some("'Missing', monospace"),
    )
  }
}

///|
test "inline labels inherit fallback stacks through variables and control resets" {
  guard @linux_text.require_grayscale_raster() is Ok(_) else { return }
  let page = LiveDomLayout::new(420, 320)
  let doc =
    #|<main><div><span id="expected">iiiiiiiiiiii</span></div>
    #|<div><span id="variable">iiiiiiiiiiii</span></div>
    #|<div><span id="short">iiiiiiiiiiii</span></div>
    #|<div><span id="inline" style="font-family:var(--list)">iiiiiiiiiiii</span></div>
    #|<div id="wrap"><button><span id="nested">iiiiiiiiiiii</span></button></div>
    #|<div><span id="important">iiiiiiiiiiii</span></div></main>
  let css =
    #|main{--list:"A missing face 2718",monospace;font:15px/22px sans-serif}span{display:inline-flex}
    #|#expected{font-family:monospace}#variable,#wrap{font-family:var(--list)}
    #|#short{font:15px/22px 'A missing face 2718',monospace}button{font:inherit}
    #|#important{font-family:var(--list)!important;font-family:sans-serif}
  page.set_document(doc, css=[css])
  let w = scrolled_box(page, "expected").width
  assert_true(w > 0)
  for id in ["variable", "short", "inline", "nested", "important"] {
    assert_eq(scrolled_box(page, id).width, w)
  }
}

///|
test "inline flex baseline uses the same fallback face as its parent" {
  guard @linux_text.require_grayscale_raster() is Ok(_) else { return }
  let page = LiveDomLayout::new(420, 220)
  for face in ["monospace", "Arial", "'Liberation Mono'"] {
    page.set_document(
      "<div><span id='direct'>iiiiiiiiiiiiiiiiiiii</span></div>" +
      "<div id='clip'><span id='stack'>iiiiiiiiiiiiiiiiiiii</span></div>",
      css=[
        "body{margin:0;font:16px/24px Arial}span{display:inline-flex}" +
        "div{position:absolute;left:24px;top:12px;width:96px;height:32px;" +
        "overflow:auto;white-space:nowrap;scrollbar-width:none;font-family:" +
        face + "}#clip{top:92px;font-family:'Absent face for baseline'," + face + "}",
      ],
    )
    let direct = scrolled_box(page, "direct")
    let stack = scrolled_box(page, "stack")
    assert_eq(stack.width, direct.width)
    assert_eq(stack.y - direct.y, 80.0)
  }
}

///|
test "mixed kana keeps the font's pair adjustment at a script boundary" {
  guard @linux_text.require_grayscale_raster() is Ok(_) else { return }
  let font = @utf8.encode("Noto Sans CJK JP")
  for size in [12.0, 13.0, 14.0, 15.0] {
    fn width(label : String, mode : Int) -> Double {
      let b = @utf8.encode(label)
      web_measure(b, b.length(), font, font.length(), size, 400, -1, mode, 0)
    }
    let joined = width("きーで", 0)
    // Fonts without this pair have no adjustment to preserve.
    if joined > 0 && joined < width("きー", 0) + width("で", 0) &&
       width("きー", 0) == width("キー", 0) {
      for mode in [0, 1] {
        assert_eq(width("キーで", mode), joined)
        assert_eq(width("キーを", mode), width("キーを", 0))
        if width("漢ー", mode) == width("キー", mode) {
          assert_eq(width("漢ーで", mode), joined)
        }
        let bytes = @utf8.encode("キーで")
        assert_eq(web_ellipsis(bytes, bytes.length(), font, font.length(), size, 400, joined, mode, 0), bytes.length())
      }
    }
  }
}

///|
test "tight mixed kana line boxes end on source UTF-8 boundaries" {
  guard @linux_text.require_grayscale_raster() is Ok(_) else { return }
  let font = @utf8.encode("Noto Sans CJK JP")
  let sample = @utf8.encode("きーで")
  let room = web_measure(sample, sample.length(), font, font.length(), 13, 400, -1, 0, 0)
  if room <= 38 || room >= 39 { return }
  let text = @utf8.encode("キーでキーで")
  let out = FixedArray::make(5, -1)
  assert_eq(web_line_boxes(text, text.length(), font, font.length(), 13, 400, room, out, 4), 2)
  assert_eq(out[0], sample.length())
  assert_eq(out[2], text.length())
  assert_eq(out[1], (room * 64).to_int())
  assert_eq(out[3], out[1])
  assert_eq(out[4], -1)
}

///|
test "normal fallback ink and fixed leading can differ in the same height box" {
  if @linux_text.require_grayscale_raster() is Err(_) { return }
  let label = "第2章を開く"
  let family = web_family("sans-serif", label)
  guard ink_measure(label, family, 12.5, 400) is Some(m) &&
    ink_measure("Hg", family, 12.5, 400) is Some(primary) &&
    m.unknown_glyph_count == 0 else { return }
  let (a, d) = font_edges(m)
  let (top, bottom) = font_edges(primary)
  // Use the installed fonts. Only the fallback-dominated case has two
  // different baselines to distinguish with identical box heights.
  guard a > top && d > bottom && a - top > d - bottom else { return }
  let page = LiveDomLayout::new(400, 90)
  let html =
    #|<main><button><span id="first">第2章を開く</span></button><button><span id="next">第2章を開く</span></button></main>
  let sheet =
    #|body{margin:0;font-family:sans-serif;line-height:normal;text-autospace:normal}
    #|main{display:flex;flex-direction:column;align-items:flex-start}
    #|button{display:inline-flex;padding:0;border:0;font:inherit;font-size:12.5px}
  let height = a + d
  for fixed in ["next", "first", "next"] {
    page.set_document(html, css=[sheet + "#\{fixed}{line-height:\{height}px}"])
    let dl = page.ensure_layout()
    let runs = dl.cmds.filter(c => c.op == 5)
    assert_eq(runs.length(), 2)
    for i, id in ["first", "next"] {
      let box = scrolled_box(page, id)
      assert_eq(box.height, height)
      assert_true(dl.text_autospace(runs[i]))
      let offset = if id == fixed { top + ((height - top - bottom) / 2).floor() - a } else { 0.0 }
      assert_eq(runs[i].y, box.y + offset)
    }
  }
}

///|
test "normal single line height rounds the two edges separately before scroll layout" {
  if @linux_text.require_grayscale_raster() is Err(_) { return }
  let page = LiveDomLayout::new(250, 120)
  let label = "書架"
  let family = web_family("sans-serif", label)
  for size in [12.0, 12.5, 13.0, 14.0] {
    guard ink_measure(label, family, size, 400) is Some(m) &&
      ink_measure("Hg", family, size, 400) is Some(primary) &&
      m.unknown_glyph_count == 0 else { continue }
    let (a, d) = font_edges(m)
    let (top, bottom) = font_edges(primary)
    if a > top && d > bottom {
      page.set_document("<div id='one'>書架</div><div id='two'>書架</div>", css=[
        "body{margin:0}div{font-family:sans-serif;font-size:\{size}px;line-height:normal}",
      ])
      assert_eq(scrolled_box(page, "one").height, a + d)
      assert_eq(scrolled_box(page, "two").y, a + d)
    }
  }
}

///|
test "normal line metrics reject multiple lines and incorrect output size" {
  let text = b"Read\nanother"
  let font = b"Liberation Sans"
  let result = FixedArray::make(2, -1.0)
  assert_eq(web_normal_line(
    text, text.length(), font, font.length(), 14, 400, result, 2,
  ), 0)
  assert_eq(web_normal_line(
    text, 4, font, font.length(), 14, 400, result, 1,
  ), 0)
  assert_eq(web_normal_line(
    text, 4, font, font.length(), 0, 400, result, 2,
  ), 0)
  assert_eq(result[0], -1.0)
  assert_eq(result[1], -1.0)
}

///|
test "eliding a normal label keeps the unabridged line baseline on resize" {
  if @linux_text.require_grayscale_raster() is Err(_) { return }
  let label = "Read this section 章を読む"
  let page = LiveDomLayout::new(360, 90)
  let css = "body{margin:0}div{font-family:sans-serif;font-size:12.5px;line-height:normal;text-autospace:normal;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}"
  page.set_document("<div id='title'>" + label + "</div>", css=[css])
  let initial = scrolled_box(page, "title")
  let mut baseline = -1.0
  for width in [360.0, 45.0, 70.0, 360.0] {
    page.set_viewport(width, 90)
    let dl = page.ensure_layout()
    let visible = only_painted_run(page)
    guard dl.cmds.filter(c => c.op == 5) is [run] else { fail("missing label") }
    assert_true(dl.text_autospace(run))
    assert_eq(scrolled_box(page, "title").height, initial.height)
    if width == 360 {
      assert_eq(visible, label)
    } else {
      assert_true(visible.has_suffix("…"))
    }
    let family = web_family("sans-serif", visible)
    guard ink_measure(visible, family, 12.5, 400) is Some(m) else { fail("metrics") }
    let at = run.y + (m.baseline + 0.5).floor()
    if baseline < 0 { baseline = at }
    assert_eq(at, baseline)
    assert_true(page.get_bounding_client_rect("text:0") is None)
  }
}

///|
fn only_painted_run(page : LiveDomLayout) -> String raise {
  let dl = page.ensure_layout()
  guard dl.cmds.filter(fn(c) { c.op == 5 }) is [cmd] else {
    fail("expected one painted text run")
  }
  let offset = cmd.text_offset.reinterpret_as_int()
  let len = cmd.text_len.reinterpret_as_int()
  @utf8.decode(dl.text_pool[offset:offset + len])
}

///|
test "ellipsis uses shaped advance, leaving the full text in probes and scroll metrics" {
  if @linux_text.require_grayscale_raster() is Err(_) {
    return
  }
  let full = "日本語の見出しと目次の詳細情報を表示"
  let html = "<div id='label' data-crater-domid='75'>" + full + "</div>"
  for
    variant in [
      "white-space:nowrap;text-overflow:ellipsis", "display:-webkit-box;-webkit-line-clamp:1;-webkit-box-orient:vertical",
    ] {
    let page = LiveDomLayout::new(120, 100)
    page.set_document(html, css=[
      "body{margin:0}div{font-family:sans-serif;font-size:14px;line-height:20px;padding:0 8px;overflow:hidden;" +
      variant +
      "}",
    ])
    let rows = page.prepare_frame_probes(Map([("label", true)]), []).stringify()
    assert_true(rows.contains(full))
    let visible = only_painted_run(page)
    assert_true(visible.has_suffix("…"))
    assert_true(full.has_prefix(visible[:visible.length() - 1].to_owned()))
    let family = @utf8.encode(web_family("sans-serif", full))
    let bytes = @utf8.encode(visible)
    let width = web_measure(
      bytes,
      bytes.length(),
      family,
      family.length(),
      14,
      400,
      -1,
      0,
      0.0,
    )
    assert_true(width > 0 && width <= 104)
    guard page.scroll.ports.get(75) is Some(port) else { fail("label port") }
    assert_true(port.max_x > 0)
    assert_eq(page.ensure_layout().hit_test_id(20, 10), Some("label"))
    assert_true(page.get_bounding_client_rect("text-ellipsis") is None)
    page.request_scroll(75, port.max_x, 0)
    assert_eq(only_painted_run(page), full)
    page.request_scroll(75, 0, 0)
    assert_eq(only_painted_run(page), visible)
    page.set_viewport(760, 100)
    assert_eq(only_painted_run(page), full)
    guard page.scroll.ports.get(75) is Some(grown) else {
      fail("grown label port")
    }
    assert_eq(grown.max_x, 0.0)
  }
}

///|
test "a narrow first grapheme is clipped intact and a fitting run keeps all characters" {
  if @linux_text.require_grayscale_raster() is Err(_) {
    return
  }
  let sheet = "body{margin:0;font-family:sans-serif;font-size:14px;line-height:20px}div{white-space:nowrap;overflow:hidden;text-overflow:ellipsis}"
  let prefix = "e\u{0301}"
  let page = LiveDomLayout::new(4, 90)
  page.set_document("<div>" + prefix + "cole internationale</div>", css=[sheet])
  assert_eq(only_painted_run(page), prefix + "…")
  // Narrow Latin glyphs fit here even though a half-em estimate overflows.
  page.set_viewport(96, 90)
  page.set_document("<div>iiiiiiiiiiiiiiii</div>", css=[sheet])
  assert_eq(only_painted_run(page), "iiiiiiiiiiiiiiii")
}

///|
test "clip keeps the source run and explicit ellipsis respects the remaining content area" {
  let page = LiveDomLayout::new(130, 80)
  let full = "A much longer caption than fits here"
  let html = "<div>" + full + "</div>"
  let style = "body{margin:0}div{font-size:15px;font-family:sans-serif;white-space:nowrap;overflow:hidden;"
  page.set_document(html, css=[style + "text-overflow:clip}"])
  assert_eq(only_painted_run(page), full)
  if @linux_text.require_grayscale_raster() is Err(_) {
    return
  }
  page.set_document(html, css=[style + "text-overflow:ellipsis}"])
  let outer = only_painted_run(page)
  page.set_document(html, css=[
    style + "padding:0 34px;border:2px solid black;text-overflow:ellipsis}",
  ])
  let inner = only_painted_run(page)
  assert_true(inner.has_suffix("…") && outer.has_suffix("…"))
  assert_true(inner.length() < outer.length())
}

///|
test "inline legacy single-line clamp keeps one line and the complete text probe" {
  if @linux_text.require_grayscale_raster() is Err(_) {
    return
  }
  let page = LiveDomLayout::new(105, 120)
  let text = "A label longer than one available line"
  let start =
    #|<div id="line" style="display:-webkit-box;-webkit-line-clamp:1;-webkit-box-orient:vertical;overflow:hidden;line-height:20px">
  page.set_document(start + text + "</div>", css=[
    "body{margin:0;font-family:sans-serif}",
  ])
  let rows = page.prepare_diagnostic_layout(live=true)
  assert_true(rows.contains(text))
  assert_true(only_painted_run(page).has_suffix("…"))
  assert_eq(scrolled_box(page, "line").height, 20.0)
}

///|
test "a tracked label fits its measured width for both wrapping and ellipsis" {
  if @linux_text.require_grayscale_raster() is Err(_) { return }
  let bytes = b"Build 123"
  let font = b"Arial,Liberation Sans"
  for gap in [-0.5, 0.0, 0.75, 2.0] {
    fn lines_or_width(width : Double) -> Double {
      web_measure(bytes, bytes.length(), font, font.length(), 14, 400, width, 0, gap)
    }
    fn cut(width : Double) -> Int {
      web_ellipsis(bytes, bytes.length(), font, font.length(), 14, 400, width, 0, gap)
    }
    let width = lines_or_width(-1)
    assert_true(width > 0)
    assert_eq(lines_or_width(width), 1.0)
    assert_eq(cut(width), bytes.length())
    assert_true(lines_or_width(width - 0.25) > 1.0)
    assert_true(cut(width - 0.25) < bytes.length())
  }
}

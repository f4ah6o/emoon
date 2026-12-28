///|
test "linear gradients render inside an SVG path" {
  let raw =
    #|<svg viewBox="0 0 32 32"><path d="M0 0H32L0 32Z" fill="url(#g)"/><defs><linearGradient id="g" gradientUnits="userSpaceOnUse" x1="0" y1="0" x2="32" y2="0"><stop offset="0" stop-color="#ff0000"/><stop offset="1" stop-color="#0000ff"/></linearGradient></defs></svg>
  let xml = icon_source("data:image/svg+xml," + raw).unwrap()
  let doc = @svg.parse_svg_document(xml).unwrap()
  let img = render_icon(doc,32,32)
  assert_true(img.get_pixel(4,3).r > 128)
  assert_true(img.get_pixel(24,3).b > 128)
  assert_eq(img.get_pixel(24,24).a, 0)
}

///|
test "solid foreground remains white over a gradient rectangle" {
  let raw =
    #|<svg viewBox="0 0 32 32"><rect width="32" height="32" fill="url(#g)"/><circle cx="16" cy="16" r="5" fill="#fff"/><defs><linearGradient id="g" gradientUnits="userSpaceOnUse" x1="0" y1="0" x2="0" y2="32"><stop offset="0" stop-color="#ff0000"/><stop offset="1" stop-color="#0000ff"/></linearGradient></defs></svg>
  let img = render_icon(@svg.parse_svg_document(raw).unwrap(), 32, 32)
  assert_true(img.get_pixel(16, 2).r > 200)
  assert_true(img.get_pixel(16, 29).b > 200)
  assert_eq(img.get_pixel(16, 16).g, 255)
}

///|
test "bounded group transform, local luminance mask, gradient and white line" {
  let raw =
    #|<svg viewBox="0 0 32 32" fill="none"><defs>
    #|<linearGradient id="g" gradientUnits="userSpaceOnUse" x1="0" y1="0" x2="24" y2="0"><stop stop-color="#ff0000"/><stop offset="1" stop-color="#0000ff"/></linearGradient>
    #|<mask id="m" maskUnits="userSpaceOnUse" x="0" y="0" width="32" height="32"><rect width="32" height="32" fill="white"/><rect width="4" height="32" fill="black"/></mask></defs>
    #|<g transform="translate(8 4) scale(0.75)"><path d="M0 0H24V24H0Z" fill="url(#g)" mask="url(#m)"/><path d="M0 12H24" stroke="#fff" stroke-width="3"/></g></svg>
  let doc = @svg.parse_svg_document(icon_source("data:image/svg+xml," + raw).unwrap()).unwrap()
  let img = render_icon(doc, 64, 64)
  assert_eq(img.get_pixel(18, 14).a, 0)
  assert_true(img.get_pixel(26, 14).r > 150)
  assert_true(img.get_pixel(48, 14).b > 180)
  assert_eq(img.get_pixel(32, 26).g, 255)
  assert_eq(img.get_pixel(56, 14).a, 0)
  assert_true(icon_transform("translate(18 18) rotate(-40) scale(0.9) translate(-18 -18)"))
  for bad in ["scale(0)", "scale(4) scale(4)", "rotate(1000)", "translate(1e8)", "scale("] {
    assert_false(icon_transform(bad[:]))
  }
  assert_true(icon_source("data:image/svg+xml,<svg><defs><mask id='a'><path mask='url(#a)'/></mask></defs></svg>") is None)
}

///|
test "inline HTML restores SVG paint server casing and opacity before drawing" {
  let html =
    #|<svg viewBox="0 0 40 40" width="20" height="20" fill="none">
    #|  <rect x="2" y="2" width="36" height="36" rx="2" fill="url(#wash)" fill-opacity="0.8"></rect>
    #|  <defs><linearGradient id="wash" x1="20" y1="2" x2="20" y2="38" gradientUnits="userSpaceOnUse">
    #|    <stop stop-color="#ff0000"></stop><stop offset="1" stop-color="#0000ff"></stop>
    #|  </linearGradient></defs>
    #|</svg>
  let dl = render_html_to_display_list(html, [], 150, 80)
  guard dl.cmds.filter(fn(c) { c.op == 6 }) is [image] else { fail("missing icon") }
  assert_eq(image.w, 20.0)
  let start = image.text_offset.reinterpret_as_int()
  let top = start + 4*(4*20+10)
  let bottom = start + 4*(16*20+10)
  assert_true(dl.text_pool[top] > dl.text_pool[top+2])
  assert_true(dl.text_pool[bottom+2] > dl.text_pool[bottom])
  assert_eq(dl.text_pool[top+3], b'\xcc')
  assert_eq(dl.text_pool[start+3], b'\x00')
}

///|
test "an inline stroke inherits no fill but siblings keep explicit fills" {
  let html =
    #|<svg width="20" height="20" viewBox="0 0 20 20" fill="none">
    #|  <g><path d="M4 2L16 10L4 18" stroke="#2468ff" stroke-width="2"></path></g>
    #|  <rect x="0" y="0" width="3" height="3" fill="#ff0000"></rect>
    #|</svg>
  let dl = render_html_to_display_list(html, ["body{color:#131313}"], 100, 100)
  guard dl.cmds.filter(fn(c) { c.op == 6 }) is [image] else { fail("missing icon") }
  let start = image.text_offset.reinterpret_as_int()
  assert_eq(dl.text_pool[start + 4*(10*20+8)+3], b'\x00')
  assert_eq(dl.text_pool[start + 4*(1*20+1)], b'\xff')
  assert_true(dl.text_pool[start + 4*(10*20+15)+3] > b'\x00')
}

///|
test "an SVG scroll moves the command and reuses pixels until the document changes" {
  let page = LiveDomLayout::new(320, 180)
  let html =
    #|<main data-crater-domid="47">
    #| <svg width="16" height="16" viewBox="0 0 16 16"><rect width="16" height="16" fill="#00ff00"></rect></svg>
    #| <div style="height:260px"></div>
    #|</main>
  page.set_document(html, css=["body{margin:0}main{overflow:auto;height:120px}"])
  let first = page.ensure_layout()
  guard first.cmds.filter(c => c.op == 6) is [a] else { fail("first frame") }
  let cache = page.source.unwrap().icons
  assert_eq(cache.images.length(), 1)
  assert_eq(page.wheel(24, 36, 0, 8), Some(47))
  let second = page.ensure_layout()
  guard second.cmds.filter(c => c.op == 6) is [b] else { fail("second frame") }
  assert_eq(page.reflow_count(), 1)
  assert_eq(b.y, a.y - 8)
  assert_eq(b.x, a.x)
  assert_true(first.text_pool == second.text_pool)
  assert_eq(cache.images.length(), 1)
  page.set_document("<div></div>")
  ignore(page.ensure_layout())
  assert_eq(page.source.unwrap().icons.images.length(), 0)
}

///|
test "SVG raster keys include size, opacity and tint but exclude position and byte offset" {
  let data =
    #|data:image/svg+xml,<svg viewBox="0 0 2 2"><rect width="2" height="2" fill="#ff0000"/></svg>
  let cache = IconRasterCache::new()
  let cmds = []
  let pool = []
  cache.emit_svg(data, 0, 0, 2, 2, 1, cmds, pool)
  cache.emit_svg(data, 5, 8, 2, 2, 1, cmds, pool)
  assert_eq(cache.images.length(), 1)
  assert_eq(cmds[1].x, 5)
  assert_eq(cmds[1].y, 8)
  assert_eq(cmds[1].text_offset, 16U)
  assert_true(Bytes::from_array(pool[:16]) == Bytes::from_array(pool[16:]))
  cache.emit_svg(data, 1, 2, 2, 2, 0.5, cmds, pool)
  assert_eq(pool[35], b'\x80')
  cache.emit_svg(data, 1, 2, 2, 2, 1, cmds, pool, tint=Some(0x00ff00ffU))
  assert_eq(pool[49], b'\xff')
  cache.emit_svg(data, 1, 2, 3, 2, 1, cmds, pool)
  assert_eq(cmds[4].text_len, 24U)
  assert_eq(cache.images.length(), 4)
  // At capacity new variants must still paint.
  cache.bytes = 1048576
  cache.emit_svg(data, 1, 2, 2, 3, 1, cmds, pool)
  assert_eq(cmds[5].text_len, 24U)
  assert_eq(cache.images.length(), 4)
}

///|
test "SVG scroll checks current local content even when the URL stays the same" {
  let page = LiveDomLayout::new(180, 140)
  page.set_document("<img src='icon.svg' style='width:12px;height:12px'/>")
  let red =
    #|<svg viewBox="0 0 12 12"><rect width="12" height="12" fill="#ff0000"/></svg>
  page.set_icon_reader(_ => Some(red))
  let a = page.ensure_layout()
  guard a.cmds.filter(c => c.op == 6) is [first] else { fail("first asset") }
  assert_eq(a.text_pool[first.text_offset.reinterpret_as_int()], b'\xff')
  page.set_icon_reader(_ => Some(red.replace(old="#ff0000", new="#0000ff")))
  let b = page.ensure_layout()
  guard b.cmds.filter(c => c.op == 6) is [next] else { fail("updated asset") }
  assert_eq(b.text_pool[next.text_offset.reinterpret_as_int() + 2], b'\xff')
  page.set_icon_reader(_ => Some("<svg><foreignObject/></svg>"))
  assert_eq(page.ensure_layout().cmds.filter(c => c.op == 6).length(), 0)
  assert_eq(page.reflow_count(), 1)
}

///|
test "inline SVG rotation paints the right corners without changing the hit area" {
  let html =
    #|<svg id="sign" width="20" height="20" viewBox="0 0 20 20">
    #|  <rect width="10" height="10" fill="#0000ff"></rect>
    #|</svg>
  for (angle, x, y) in [(0, 4, 4), (90, 15, 4), (180, 15, 15), (-90, 4, 15)] {
    let css = "body{margin:0}#sign{display:block;transform:rotate(\{angle}deg)}"
    let dl = render_html_to_display_list(html, [css], 100, 100)
    guard dl.cmds.filter(c => c.op == 6) is [img] else { fail("missing icon") }
    let start = img.text_offset.reinterpret_as_int()
    assert_eq((img.w, img.h), (20.0, 20.0))
    assert_eq(dl.text_pool[start + (y * 20 + x) * 4 + 2], b'\xff')
    assert_eq(dl.text_pool[start + (y * 20 + x) * 4 + 3], b'\xff')
    assert_eq(dl.text_pool[start + (y * 20 + 19 - x) * 4 + 3], b'\x00')
    assert_eq(dl.hit_test_id(img.x + 10, img.y + 10), Some("sign"))
  }
}

///|
test "non-square image source is sampled before rotating and cached by orientation" {
  let page = LiveDomLayout::new(340, 200)
  let xml =
    #|<svg viewBox="0 0 16 8"><rect width="6" height="8" fill="#ff0000"/><rect x="6" width="10" height="8" fill="#0000ff"/></svg>
  page.set_icon_reader(_ => Some(xml))
  let html =
    #|<img id="a" src="bar.svg"><img id="b" src="bar.svg"><img id="c" src="bar.svg"><img id="d" src="bar.svg"><img id="e" src="bar.svg">
  let css =
    #|body{margin:0}img{display:block;width:16px;height:8px;margin:12px}#b{transform:rotate(90deg)}#c{transform:rotate(-90deg)}#d{transform:rotate(180deg)}#e{transform:rotate(450deg)}
  page.set_document(html, css=[css])
  let dl = page.ensure_layout()
  let icons = dl.cmds.filter(c => c.op == 6)
  assert_eq(icons.length(), 5)
  for i, (w, h, red, blue) in [
    (16, 8, 0, 15), (8, 16, 0, 120), (8, 16, 120, 0),
    (16, 8, 15, 0), (8, 16, 0, 120),
  ] {
    let item = icons[i]
    assert_eq((item.w, item.h), (w.to_double(), h.to_double()))
    assert_eq(item.text_len, 512U)
    let start = item.text_offset.reinterpret_as_int()
    assert_eq(dl.text_pool[start + 4 * red], b'\xff')
    assert_eq(dl.text_pool[start + 4 * blue + 2], b'\xff')
  }
  assert_eq(page.source.unwrap().icons.images.length(), 4)
}

///|
test "a root inline style rotates the outer box once and keeps inner SVG checks" {
  let svg =
    #|<svg id="flag" width="16" height="8" style="left:5px; transform:rotate(-90deg)" viewBox="0 0 16 8"><rect width="6" height="8" fill="#ff0000"></rect></svg>
  let css = "body{margin:0}svg{position:absolute;top:12px;display:block}"
  let dl = render_html_to_display_list(svg, [css], 80, 80)
  guard dl.cmds.filter(c => c.op == 6) is [img] else { fail("missing inline icon") }
  assert_eq((img.x, img.y, img.w, img.h), (9.0, 8.0, 8.0, 16.0))
  let start = img.text_offset.reinterpret_as_int()
  assert_eq(dl.text_pool[start + (2 * 8 + 4) * 4 + 3], b'\x00')
  assert_eq(dl.text_pool[start + (13 * 8 + 4) * 4 + 3], b'\xff')
  // No general CSS transform support is delegated to the image parser.
  assert_true(icon_source("data:image/svg+xml," + svg) is None)
  for raw in [
    svg.replace_all(old="rotate(-90deg)", new="rotate(-90deg) scale(2)"),
    svg.replace_all(old="rotate(-90deg)", new="rotate(-90deg);fill:url(other.svg)"),
    svg.replace_all(old="<rect", new="<rect style=\"transform:rotate(90deg)\""),
    svg.replace_all(old="<rect", new="<foreignObject></foreignObject><rect"),
  ] {
    let rejected = render_html_to_display_list(raw, [css], 80, 80)
    assert_false(rejected.cmds.any(c => c.op == 6))
  }
}

///|
test "image rotation requires the complete quarter-turn corner order" {
  let node = @model.PaintNode::new("", "img", 0, 0, 8, 16, @model.PaintProperties::default(), [])
  assert_eq(image_turns({ ..node, visual_polygon: [(8.0,0.0),(8.0,16.0),(0.0,16.0),(0.0,0.0)] }), 1)
  assert_eq(image_turns({ ..node, visual_polygon: [(8.0,0.0),(8.0,16.0),(2.0,16.0),(0.0,0.0)] }), 0)
  assert_eq(image_turns({ ..node, visual_polygon: [(8.0,0.0),(8.0,16.0)] }), 0)
}

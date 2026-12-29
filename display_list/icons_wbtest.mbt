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

///|
test "adjacent reflows reuse only matching icon bytes and revalidate local files" {
  let page = LiveDomLayout::new(320, 200)
  let icon = "<img src='icon.svg' style='width:12px;height:12px'/>"
  let red = "<svg viewBox='0 0 12 12'><rect width='12' height='12' fill='#ff0000'/></svg>"
  let asset : Ref[String] = { val: red }
  let reads : Ref[Int] = { val: 0 }
  page.set_icon_reader(_ => {
    reads.val += 1
    Some(asset.val)
  })
  fn raster(index : Int) -> Bytes raise {
    page.set_document("<div style='height:\{index}px'></div>" + icon)
    ignore(page.ensure_layout())
    let cache = page.source.unwrap().icons
    assert_eq(cache.images.length(), 1)
    for _, data in cache.images { return data }
    fail("missing raster")
  }
  let first = raster(1)
  let second = raster(2)
  assert_true(physical_equal(first, second))
  assert_eq(reads.val, 2)
  page.set_viewport(300, 180)
  assert_true(physical_equal(first, raster(3)))
  asset.val = red.replace(old="#ff0000", new="#0000ff")
  let blue = raster(4)
  assert_eq(blue[2], b'\xff')
  assert_false(physical_equal(first, blue))
  asset.val = "<svg><foreignObject/></svg>"
  page.set_document(icon)
  assert_false(page.ensure_layout().cmds.any(c => c.op == 6))
  assert_eq(page.source.unwrap().icons.images.length(), 0)
  asset.val = red
  let later = raster(5)
  assert_false(physical_equal(first, later))
  page.reset_scroll()
  let after_reset = raster(6)
  assert_false(physical_equal(later, after_reset))
  page.set_icon_reader(_ => Some(red))
  assert_false(physical_equal(after_reset, raster(7)))
}

///|
test "SVG rectangles copy a lone corner radius without overriding explicit zero" {
  fn picture(size : String) -> @svg.Image {
    let raw = "<svg viewBox='0 0 20 20'><rect width='20' height='20' " +
      size + " fill='#145283'/></svg>"
    let xml = icon_source("data:image/svg+xml," + raw).unwrap()
    render_icon(@svg.parse_svg_document(xml).unwrap(), 40, 40)
  }
  for radius in ["rx='8'", "ry='8'", "rx='8' ry='8'"] {
    let img = picture(radius)
    assert_eq(img.get_pixel(1, 1).a, 0)
    assert_eq(img.get_pixel(38, 38).a, 0)
    assert_eq(img.get_pixel(1, 20).a, 255)
    assert_eq(img.get_pixel(20, 1).a, 255)
  }
  for radius in ["", "rx='0' ry='8'", "rx='8' ry='0'"] {
    assert_eq(picture(radius).get_pixel(1, 1).a, 255)
  }
  assert_true(icon_source("data:image/svg+xml,<svg><rect rx='url(#bad)'/></svg>") is None)
}

///|
test "gradient and solid rectangles retain separate radii and opacity" {
  let raw =
    #|<svg viewBox="0 0 40 40"><defs>
    #|<linearGradient id="a" gradientUnits="userSpaceOnUse" x1="0" y1="0" x2="0" y2="20"><stop stop-color="#ff0000"/><stop offset="1" stop-color="#0000ff"/></linearGradient>
    #|</defs><rect width="20" height="20" rx="6" fill="url(#a)"/>
    #|<rect x="20" y="20" width="20" height="20" ry="6" fill="#00ff00" fill-opacity="0.5"/></svg>
  let xml = icon_source("data:image/svg+xml," + raw).unwrap()
  let img = render_icon(@svg.parse_svg_document(xml).unwrap(), 40, 40)
  assert_eq(img.get_pixel(0, 0).a, 0)
  assert_true(img.get_pixel(10, 1).r > 220)
  assert_true(img.get_pixel(10, 18).b > 220)
  assert_eq(img.get_pixel(39, 39).a, 0)
  assert_true(img.get_pixel(30, 30).a is (127 | 128))
}

///|
test "inline SVG keeps user-space gradients and alpha composites overlapping shapes" {
  let html =
    #|<svg width="32" height="32" viewbox="0 0 32 32">
    #|<rect width="32" height="32" rx="8" fill="url(#fade)"></rect>
    #|<defs><lineargradient id="fade" gradientunits="userSpaceOnUse" x1="0" y1="0" x2="32" y2="0"><stop stop-color="#ff0000"></stop><stop offset="1" stop-color="#0000ff"></stop></lineargradient></defs></svg>
    #|<svg width="32" height="32" viewbox="0 0 32 32">
    #|<rect width="32" height="32" fill="#0000ff"></rect>
    #|<rect x="10" y="10" width="20" height="20" fill="#ff0000" fill-opacity="0.5"></rect></svg>
  let dl = render_html_to_display_list(html, ["body{margin:0}svg{display:block;width:32px;height:32px}"], 160, 100)
  guard dl.cmds.filter(c => c.op == 6) is [fade, layers] else { fail("icons") }
  for image in [fade, layers] {
    assert_eq((image.w, image.h, image.text_len), (32.0, 32.0, 4096U))
  }
  fn channel(c : DrawCmd, x : Int, y : Int, offset : Int) -> Int {
    dl.text_pool[c.text_offset.reinterpret_as_int() + (y * 32 + x) * 4 + offset].to_int()
  }
  assert_true(channel(fade, 0, 0, 3) == 0)
  assert_true(channel(fade, 2, 16, 0) > 215)
  assert_true(channel(fade, 29, 16, 2) > 215)
  assert_true(channel(layers, 12, 12, 0) is (127 | 128))
  assert_true(channel(layers, 12, 12, 2) is (127 | 128))
  assert_eq(channel(layers, 12, 12, 3), 255)
}

///|
test "symbol definitions do not create layout boxes, hits or scrolling" {
  let page = LiveDomLayout::new(320, 180)
  let html =
    #|<svg id="sheet" data-crater-domid="80" width="36" height="24">
    #|  <symbol id="template" data-crater-domid="81" viewBox="0 0 10 10">
    #|    <rect id="sample" data-crater-domid="82" width="600" height="480"/>
    #|  </symbol>
    #|</svg>
    #|<div id="next"></div>
  let css = [
    "body{margin:0}#sheet{display:block;overflow:auto}#template,#sample{display:block;width:600px;height:480px}#next{height:12px}",
  ]
  page.set_document(html, css~)
  let list = page.ensure_layout()
  guard page.committed_geometry(80) is Some(frame) else { fail("viewport") }
  assert_eq((frame.border.width, frame.border.height), (36.0, 24.0))
  assert_eq(scrolled_box(page, "next").y, 24.0)
  for uid in [81, 82] {
    assert_true(page.committed_geometry(uid) is None)
    assert_true(page.committed_scroll(uid) is None)
  }
  for boxes in [list.boxes, list.hit_boxes] {
    assert_false(boxes.any(fn(b) { b.id is ("template" | "sample") }))
  }
  assert_eq(page.committed_scroll(80), Some((36.0, 24.0, 0.0, 0.0)))
  assert_eq(page.wheel(16, 12, 0, 120), None)
}

///|
test "template expansion precedes pruning for both earlier and later references" {
  let template =
    #|<svg width="0" height="0"><symbol id="tile" viewBox="0 0 12 12"><rect x="1" y="1" width="10" height="10" fill="#158076"/></symbol></svg>
  let icon =
    #|<svg width="24" height="24"><use href="#tile"/></svg>
  let direct =
    #|<svg width="24" height="24" viewBox="0 0 12 12"><rect x="1" y="1" width="10" height="10" fill="#158076"/></svg>
  let page = LiveDomLayout::new(220, 120)
  let css = ["body{margin:0}svg{display:block}svg[width='0']{position:absolute}"]
  page.set_document(direct + direct, css~)
  let expected = page.ensure_layout()
  assert_true(expected.cmds.any(fn(c) { c.op == 6 }))
  page.set_document(icon + template + icon, css~)
  let actual = page.ensure_layout()
  assert_true(actual.cmds == expected.cmds)
  assert_true(actual.text_pool == expected.text_pool)
}

///|
test "mixed SVG artwork and non-whitespace content are not definitions-only" {
  let raw = @html.parse_document("<svg></svg>").root
  let definition = @html.Node::Element({ ..raw, tag: "symbol" })
  assert_true(only_symbol_definitions([Text("  "), definition, Text("\n")]))
  assert_false(only_symbol_definitions([definition, Element({ ..raw, tag: "rect" })]))
  assert_false(only_symbol_definitions([definition, Element({ ..raw, tag: "use" })]))
  assert_false(only_symbol_definitions([definition, Text("visible")]))
  assert_false(only_symbol_definitions([Text("\t")]))
}

///|
test "unused sprite templates never publish interaction styles" {
  let page = LiveDomLayout::new(200, 120)
  let defs =
    #|<svg width="0" height="0">
    #|  <symbol id="unused"><rect id="unusedRect" width="9" height="9"/></symbol>
    #|  <symbol id="tile" viewBox="0 0 10 10"><rect id="tileRect" width="8" height="8"/></symbol>
    #|</svg>
  let icon =
    #|<svg width="20" height="20"><use href="#tile"/></svg>
  let css = ["symbol{pointer-events:none}"]
  for body in [defs, defs + icon, icon + defs, defs] {
    page.set_document(body, css~)
    let list = page.ensure_layout()
    let inert = page.source.unwrap().inert
    assert_false(inert.contains("unused"))
    assert_false(inert.contains("unusedRect"))
    assert_eq(inert.contains("tile"), body != defs)
    assert_eq(inert.contains("tileRect"), body != defs)
    assert_eq(list.cmds.any(fn(c) { c.op == 6 }), body != defs)
  }
}

///|
test "mixed and nested SVGs keep the cascade inside symbol elements" {
  let page = LiveDomLayout::new(160, 120)
  let html =
    #|<svg width="24" height="24">
    #|  <symbol id="mixed"><rect id="mixedRect" width="9" height="9"/></symbol>
    #|  <rect id="visible" width="10" height="10"/>
    #|  <svg><symbol id="nested"><circle id="dot" r="4"/></symbol></svg>
    #|</svg>
  page.set_document(html, css=["symbol{pointer-events:none}"])
  ignore(page.ensure_layout())
  let inert = page.source.unwrap().inert
  for id in ["mixed", "mixedRect", "nested", "dot"] {
    assert_true(inert.contains(id))
  }
  assert_false(inert.contains("visible"))
}

///|
test "a one-pixel circle outline survives SVG supersampling" {
  let raw =
    #|data:image/svg+xml,<svg viewBox="0 0 16 16"><circle cx="8" cy="8" r="6.5" stroke="#213759" stroke-width="1" fill="none"/></svg>
  let cache = IconRasterCache::new()
  let pool = []
  cache.emit_svg(raw, 0, 0, 16, 16, 1, [], pool)
  assert_eq(pool.length(), 16 * 16 * 4)
  fn alpha(x : Int32, y : Int32) -> Int32 {
    pool[(y * 16 + x) * 4 + 3].to_int()
  }
  for (x, y) in [(1, 8), (14, 8), (8, 1), (8, 14)] {
    assert_true(alpha(x, y) > 200)
  }
  for (x, y) in [(0, 8), (15, 8), (8, 8), (8, 0), (8, 15)] {
    assert_eq(alpha(x, y), 0)
  }
}

///|
test "ellipse stroke follows viewBox scale at both axes" {
  let raw =
    #|data:image/svg+xml,<svg viewBox="0 0 24 24"><ellipse cx="12" cy="12" rx="8" ry="5" stroke="#214565" stroke-width="2" fill="none"/></svg>
  let cache = IconRasterCache::new()
  let pool = []
  cache.emit_svg(raw, 0, 0, 48, 48, 1, [], pool)
  assert_eq(pool.length(), 48 * 48 * 4)
  fn alpha(x : Int32, y : Int32) -> Int32 {
    pool[(y * 48 + x) * 4 + 3].to_int()
  }
  for
    (x, y) in [
      (7, 24),
      (9, 24),
      (38, 24),
      (40, 24),
      (24, 13),
      (24, 15),
      (24, 32),
      (24, 34),
    ] {
    assert_true(alpha(x, y) > 220)
  }
  for (x, y) in [(5, 24), (11, 24), (24, 24), (24, 11), (24, 17)] {
    assert_eq(alpha(x, y), 0)
  }
}

///|
test "stroked SVG symbols preserve fill and declared width" {
  let html =
    #|<svg width="0" height="0"><defs>
    #|<symbol id="ring" viewBox="0 0 24 24"><circle cx="12" cy="12" r="8" fill="#ffc068" stroke="#103156" stroke-width="3"/></symbol>
    #|</defs></svg>
    #|<svg style="display:block;width:24px;height:24px" viewBox="0 0 24 24" width="24" height="24"><use href="#ring"></use></svg>
  let dl = render_html_to_display_list(html, [], 150, 70)
  guard dl.cmds.filter(c => c.op == 6) is [image] else {
    fail("missing symbol")
  }
  assert_eq((image.w, image.h, image.text_len), (24.0, 24.0, 2304U))
  let first = image.text_offset.reinterpret_as_int()
  fn pixel(x : Int32, y : Int32) -> (Byte, Byte, Byte, Byte) {
    let i = first + (y * 24 + x) * 4
    (
      dl.text_pool[i],
      dl.text_pool[i + 1],
      dl.text_pool[i + 2],
      dl.text_pool[i + 3],
    )
  }
  assert_eq(pixel(12, 12), (b'\xff', b'\xc0', b'\x68', b'\xff'))
  assert_eq(pixel(1, 12).3, b'\x00')
  for x in [3, 4, 19, 20] {
    assert_eq(pixel(x, 12), (b'\x10', b'\x31', b'\x56', b'\xff'))
  }
}

///|
test "stroke and fill opacity are composited before the shape opacity" {
  let xml =
    #|<svg viewBox="0 0 20 20" stroke="currentColor" color="#ff0000" stroke-width="4">
    #|<circle cx="10" cy="10" r="6" stroke-opacity="0.5" opacity="0.5" fill="#0000ff"/>
    #|</svg>
  let img = render_icon(@svg.parse_svg_document(xml).unwrap(), 80, 80)
  let middle = img.get_pixel(40, 40)
  assert_eq((middle.b, middle.a), (255, 128))
  let edge = img.get_pixel(60, 40)
  assert_true(edge.r is (127 | 128) && edge.b is (126 | 127 | 128))
  assert_eq(edge.a, 128)
  let rim = img.get_pixel(68, 40)
  assert_eq((rim.r, rim.b, rim.a), (255, 0, 64))
  assert_eq(img.get_pixel(74, 40).a, 0)
}

///|
test "vertical ellipse uses the viewport origin and surrounds its narrow interior" {
  let raw =
    #|<svg viewBox="-10 -15 20 30"><ellipse rx="3" ry="12" cx="0" cy="0" stroke="#143657" stroke-width="5" fill="none"/></svg>
  let img = render_icon(@svg.parse_svg_document(raw).unwrap(), 80, 120)
  assert_eq(img.get_pixel(40, 60).a, 0)
  assert_eq(img.get_pixel(43, 60).a, 255)
  assert_eq(img.get_pixel(62, 60).a, 0)
  // A normal inset of 2.5 produces a cusp ~6.42 units up the major axis.
  assert_eq(img.get_pixel(40, 40).a, 0)
  assert_eq(img.get_pixel(40, 28).a, 255)
  assert_eq(img.get_pixel(40, 1).a, 0)
  assert_eq(img.get_pixel(40, 3).a, 255)
}

///|
test "large and zero-width outlines stay within the raster and respect paint order" {
  let xml =
    #|<svg viewBox="0 0 8 8"><circle cx="4" cy="4" r="1" stroke="red" stroke-width="1024" fill="blue" paint-order="stroke fill"/>
    #|<circle cx="4" cy="4" r="2" stroke="blue" stroke-width="0" fill="none"/></svg>
  let img = render_icon(@svg.parse_svg_document(xml).unwrap(), 32, 32)
  assert_eq(img.get_pixel(0, 0).r, 255)
  assert_eq(img.get_pixel(31, 31).r, 255)
  assert_eq(img.get_pixel(24, 16).r, 255)
  assert_eq(img.get_pixel(16, 16).b, 255)
  let empty =
    #|<svg viewBox="0 0 8 8"><circle cx="4" cy="4" r="0" stroke="red" stroke-width="1024" fill="blue"/></svg>
  let skipped = render_icon(@svg.parse_svg_document(empty).unwrap(), 32, 32)
  assert_eq(skipped.get_pixel(16, 16).a, 0)
}

///|
test "SVG paint snaps both viewport edges and caches by the resulting raster" {
  let data =
    #|data:image/svg+xml,<svg viewBox="0 0 24 24"><rect width="24" height="24" fill="#25456b"/></svg>
  let cache = IconRasterCache::new()
  let cmds = []
  let pool = []
  fn paint(x : Double, y : Double) -> (Double, Double, Double, Double) {
    cache.emit_svg(data, x, y, 23.5, 23.5, 1, cmds, pool)
    let image = cmds[cmds.length() - 1]
    (image.x, image.y, image.w, image.h)
  }
  assert_eq(paint(16.5, 19.75), (17.0, 20.0, 23.0, 23.0))
  assert_eq(paint(16.0, 19.25), (16.0, 19.0, 24.0, 24.0))
  assert_eq(paint(16.25, 19.5), (16.0, 20.0, 24.0, 23.0))
  assert_eq(paint(-2.5, -1.25), (-2.0, -1.0, 23.0, 23.0))
  assert_eq(cache.images.length(), 3)
  assert_eq(cmds[0].text_len, 2116U)
  assert_eq(cmds[2].text_len, 2208U)
  assert_eq(pool.length(), 4 * (23*23 + 24*24 + 24*23 + 23*23))
}

///|
test "SVGs retain fractional geometry while a scroll moves their painted viewport" {
  let page = LiveDomLayout::new(200, 140)
  let html =
    #|<main data-crater-domid="47"><div style="height:180px;position:relative">
    #|<svg id="glyph" style="position:absolute;display:block;left:16.5px;top:19.25px;width:23.5px;height:23.5px" viewBox="0 0 24 24">
    #|<rect width="24" height="24" fill="#25456b"/></svg></div></main>
  page.set_document(html, css=["body{margin:0}main{overflow:auto;height:96px}"])
  let first = page.ensure_layout()
  guard first.cmds.filter(c => c.op == 6) is [a] else { fail("first frame") }
  let box = scrolled_box(page, "glyph")
  assert_eq((box.x, box.y, box.width, box.height), (16.5, 19.25, 23.5, 23.5))
  assert_eq((a.x, a.y, a.w, a.h), (17.0, 19.0, 23.0, 24.0))
  assert_eq(page.wheel(24, 36, 0, 22), Some(47))
  let second = page.ensure_layout()
  guard second.cmds.filter(c => c.op == 6) is [b] else { fail("second frame") }
  assert_eq(scrolled_box(page, "glyph").y, -2.75)
  assert_eq((b.x, b.y, b.w, b.h), (17.0, -3.0, 23.0, 24.0))
  assert_eq(page.reflow_count(), 1)
  assert_true(first.text_pool == second.text_pool)
}

///|
test "a fractional SVG origin cannot grow an image beyond the raster budget" {
  let data =
    #|data:image/svg+xml,<svg viewBox="0 0 256 256"><rect width="256" height="256" fill="#25456b"/></svg>
  let cache = IconRasterCache::new()
  let cmds = []
  let pool = []
  // The CSS area fits but snapping the edges would request 257 x 256.
  cache.emit_svg(data, 0.25, 0, 256.25, 255.75, 1, cmds, pool)
  guard cmds is [a] else { fail("missing large viewport") }
  assert_eq((a.x, a.y, a.w, a.h), (0.0, 0.0, 256.0, 256.0))
  assert_eq(pool.length(), 256 * 256 * 4)
  cache.emit_svg(data, 0.25, 0, 256.25, 256, 1, cmds, pool)
  assert_eq(cmds.length(), 1)
  assert_eq(cache.images.length(), 1)
}

///|
test "inline SVG preserves the viewport's scaling and alignment attributes" {
  fn coverage(mode : String, x : Int, y : Int) -> Byte raise {
    let html =
      #|<svg viewbox="0 0 12 12" width="36" height="18" preserveaspectratio="MODE">
      #|<rect width="12" height="6" fill="blue"/></svg>
    let dl = render_html_to_display_list(html.replace(old="MODE", new=mode), [], 100, 60)
    guard dl.cmds.filter(c => c.op == 6) is [image] else { fail("missing viewport") }
    assert_eq((image.w, image.h), (36.0, 18.0))
    dl.text_pool[image.text_offset.reinterpret_as_int() + 4*(y*36+x)+3]
  }
  assert_eq(coverage("xMidYMid meet", 2, 2), b'\x00')
  assert_eq(coverage("none", 2, 2), b'\xff')
  assert_eq(coverage("xMinYMax meet", 2, 2), b'\xff')
  assert_eq(coverage("xMaxYMin meet", 33, 2), b'\xff')
  assert_eq(coverage("xMidYMin slice", 25, 14), b'\xff')
  assert_eq(coverage("xMidYMax slice", 25, 2), b'\x00')
}

///|
test "an img with two percentage sizes uses both definite containing block axes" {
  let page = LiveDomLayout::new(200, 140)
  let html =
    #|<div style="width:56.5px;height:37px">
    #|<img id="both" src="asset.svg" width="24" height="24" style="display:block;width:50%;height:50%">
    #|<img id="auto" src="asset.svg" width="24" height="12" style="display:block;width:50%;height:auto">
    #|</div>
  page.set_document(html, css=["body{margin:0}"])
  ignore(page.ensure_layout())
  let both = scrolled_box(page, "both")
  let auto = scrolled_box(page, "auto")
  assert_eq((both.width, both.height), (28.25, 18.5))
  assert_eq((auto.width, auto.height), (28.25, 14.125))
}

///|
test "definite percentage heights propagate through blocks but an auto parent keeps the image ratio" {
  let page = LiveDomLayout::new(260, 210)
  let html =
    #|<div style="width:80px;height:40px"><div style="height:100%">
    #|<img id="fixed" width="24" height="12" src="tile.svg" style="width:30px;height:50%">
    #|<img id="percent" width="24" height="12" src="tile.svg" style="width:75%;height:28px">
    #|</div></div>
    #|<div style="width:80px">
    #|<img id="intrinsic" width="24" height="12" src="tile.svg" style="width:75%;height:50%">
    #|</div>
  page.set_document(html, css=["body{margin:0}img{display:block}"])
  ignore(page.ensure_layout())
  fn size(id : String) -> (Double, Double) raise {
    let img = scrolled_box(page, id)
    (img.width, img.height)
  }
  assert_eq(size("intrinsic"), (60.0, 30.0))
  assert_eq(size("fixed"), (30.0, 20.0))
  assert_eq(size("percent"), (60.0, 28.0))
}

///|
test "grid images transfer one percentage through the ratio exactly once" {
  let page = LiveDomLayout::new(240, 160)
  let html =
    #|<div><img id="wide" width="24" height="12" src="tile.svg" style="width:75%;height:auto"></div>
    #|<div><img id="tall" width="24" height="12" src="tile.svg" style="width:auto;height:50%"></div>
  let css =
    #|body { margin:0 }
    #|div { display:grid; width:80px; height:40px; grid-template-columns:100%; grid-template-rows:100%; align-items:start; justify-items:start }
    #|img { display:block }
  page.set_document(html, css=[css])
  ignore(page.ensure_layout())
  let wide = scrolled_box(page, "wide")
  let tall = scrolled_box(page, "tall")
  assert_eq((wide.width, wide.height), (60.0, 30.0))
  assert_eq((tall.width, tall.height), (40.0, 20.0))
}

///|
test "inline SVG clips the logical viewport, img fits it into snapped edges" {
  let data =
    #|data:image/svg+xml,<svg viewBox="0 0 24 24"><rect width="24" height="24" fill="red"/></svg>
  let cache = IconRasterCache::new()
  let cmds = []
  let pool = []
  fn paint(inline_svg : Bool) -> (Byte, Byte, Byte) {
    let start = pool.length()
    cache.emit_svg(data, 16.25, 19.5, 23.5, 23.5, 1, cmds, pool, inline_svg~)
    // Both viewports snap to 24 x 23. Only the inline shape ends
    // half way through the last column. Its left edge stays opaque.
    (pool[start + 3], pool[start + 4*23 + 3], pool[start + 4*24*23 - 1])
  }
  assert_eq(paint(true), (b'\xff', b'\x80', b'\x80'))
  assert_eq(paint(false), (b'\xff', b'\xff', b'\xff'))
  assert_eq(paint(true), (b'\xff', b'\x80', b'\x80'))
  assert_eq(cache.images.length(), 2)
  assert_eq(pool.length(), 3 * 4 * 24 * 23)
}

///|
test "equal snapped sizes with different inline coverage do not share a raster" {
  let data =
    #|data:image/svg+xml,<svg viewBox="0 0 8 8"><rect width="8" height="8" fill="blue"/></svg>
  let cache = IconRasterCache::new()
  let pool = []
  fn corner(size : Double, x : Double) -> Byte {
    cache.emit_svg(data, x, 0, size, size, 1, [], pool, inline_svg=true)
    pool[pool.length() - 1]
  }
  assert_eq(corner(8, 0), b'\xff')
  assert_eq(corner(7.5, 0), b'\x40')
  assert_eq(corner(7.5, -3), b'\x40')
  assert_eq(corner(7.75, 0), b'\x8f')
  assert_eq(cache.images.length(), 3)
  assert_eq(pool.length(), 4 * 8 * 8 * 4)
}

///|
test "fractional viewport coverage follows the source through a quarter turn" {
  let data =
    #|data:image/svg+xml,<svg viewBox="0 0 8 8"><rect width="8" height="8" fill="blue"/></svg>
  let cache = IconRasterCache::new()
  let pool = []
  cache.emit_svg(data, 0, 0, 7.5, 7.5, 1, [], pool, turns=1, inline_svg=true)
  assert_eq(pool.length(), 8*8*4)
  assert_eq(pool[3], b'\x80')
  assert_eq(pool[4*8-1], b'\xff')
  assert_eq(pool[7*8*4+3], b'\x40')
  assert_eq(pool[8*8*4-1], b'\x80')
}

///|
test "the logical icon viewport stays within the supersample budget" {
  // Fractional CSS values on the limit would round to 513 by 512 samples.
  let large = icon_raster_size(256.25, 255.75, 256, 256, false, false)
  assert_eq((large.viewport_w, large.viewport_h), (512, 512))
  assert_false(large.fit)
  let artwork = icon_raster_size(45.5, 33.25, 46, 33, true, true)
  assert_eq((artwork.viewport_w, artwork.viewport_h), (184, 132))
  let rounded = icon_raster_size(45.5, 33.25, 46, 33, false, false)
  assert_eq((rounded.viewport_w, rounded.viewport_h), (182, 133))
  assert_true(rounded.fit)
}

///|
test "an inline SVG without a viewBox keeps one unit per CSS pixel" {
  let data =
    #|data:image/svg+xml,<svg width="8" height="8"><rect width="4" height="8" fill="red"/></svg>
  let cache = IconRasterCache::new()
  let pool = []
  cache.emit_svg(data, 0, 0, 7.5, 7.5, 1, [], pool, inline_svg=true)
  assert_eq(pool.length(), 8 * 8 * 4)
  assert_eq(pool[4*3+3], b'\xff')
  assert_eq(pool[4*4+3], b'\x00')
  assert_eq(pool[4*7*8+3], b'\x80')
}

///|
test "letterboxed SVG paths align masks and gradients with the viewport" {
  let raw =
    #|<svg viewBox="0 0 24 24" preserveAspectRatio="xMaxYMid meet"><defs>
    #|<linearGradient id="g" gradientUnits="userSpaceOnUse" x1="0" y1="0" x2="20" y2="0"><stop stop-color="red"/><stop offset="1" stop-color="blue"/></linearGradient>
    #|<mask id="m" maskUnits="userSpaceOnUse" x="0" y="0" width="24" height="24"><rect width="24" height="24" fill="white"/><rect width="4" height="24" fill="black"/></mask>
    #|</defs><g transform="translate(2 0)"><path d="M0 0H20V24H0Z" fill="url(#g)" mask="url(#m)"/></g></svg>
  let img = render_icon(@svg.parse_svg_document(raw).unwrap(), 48, 24)
  assert_eq(img.get_pixel(10, 12).a, 0)
  assert_eq(img.get_pixel(28, 12).a, 0)
  assert_eq(img.get_pixel(31, 12).a, 255)
  assert_true(img.get_pixel(31, 12).r > 170)
  assert_true(img.get_pixel(44, 12).b > 210)
  assert_eq(img.get_pixel(47, 12).a, 0)
}

///|
test "non-uniform SVG path gradients use both viewBox scales and offsets" {
  let raw =
    #|<svg viewBox="2 4 20 20" preserveAspectRatio="none"><defs>
    #|<linearGradient id="g" gradientUnits="userSpaceOnUse" x1="0" y1="4" x2="0" y2="24"><stop stop-color="red"/><stop offset="1" stop-color="blue"/></linearGradient>
    #|</defs><path d="M2 4H22V24H2Z" fill="url(#g)"/></svg>
  let img = render_icon(@svg.parse_svg_document(raw).unwrap(), 40, 20)
  assert_true(img.get_pixel(34, 2).r > 210)
  assert_true(img.get_pixel(34, 17).b > 210)
  assert_eq(img.get_pixel(3, 17).b, img.get_pixel(34, 17).b)
}

///|
test "HTML casing preserves a bounded SVG user-space mask" {
  let html =
    #|<svg viewbox="0 0 24 24" width="24" height="24"><defs>
    #|<mask id="m" maskunits="userSpaceOnUse" maskcontentunits="userSpaceOnUse" x="0" y="0" width="24" height="24">
    #|<rect width="24" height="24" fill="white"></rect><rect x="8" y="4" width="8" height="16" fill="black"></rect>
    #|</mask></defs><g><path d="M0 0H24V24H0Z" fill="red" mask="url(#m)"></path></g></svg>
  let dl = render_html_to_display_list(html, [], 100, 60)
  guard dl.cmds.filter(c => c.op == 6) is [image] else { fail("missing icon") }
  assert_eq(image.text_len, 24U * 24U * 4U)
  let start = image.text_offset.reinterpret_as_int()
  assert_eq(dl.text_pool[start + (12 * 24 + 5) * 4 + 3], b'\xff')
  assert_eq(dl.text_pool[start + (12 * 24 + 12) * 4 + 3], b'\x00')
}

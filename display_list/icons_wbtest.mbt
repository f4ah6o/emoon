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

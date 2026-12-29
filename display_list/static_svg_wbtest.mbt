///|
test "inline angular artwork uses local coordinates, clips and paints in order" {
  let html =
    #|<section><svg width="40" height="40" viewBox="0 0 40 40" fill="none">
    #|  <rect x="1" y="1" width="4" height="4" fill="#0080ff"/>
    #|  <g clip-path="url(#frame)"><g transform="matrix(0 0.1 -0.1 0 20 20)">
    #|    <foreignObject x="-160" y="-160" width="320" height="320">
    #|      <div style="background:conic-gradient(from 0deg, rgb(255,0,0) 0deg, #0000ff 180deg, #ff0000 360deg);width:100%;height:100%"></div>
    #|    </foreignObject>
    #|  </g></g>
    #|  <defs><clipPath id="frame"><path d="M6 6H34V34H6Z M16 16V24H24V16Z"/></clipPath></defs>
    #|  <circle cx="20" cy="9" r="3" fill="#00ff00"/>
    #|</svg></section>
  let dl = render_html_to_display_list(html, [], 150, 120)
  guard dl.cmds.filter(fn(c) { c.op == 6 }) is [icon] else {
    fail("missing inline icon")
  }
  let pixels = dl.text_pool
  fn p(x : Int32, y : Int32, channel : Int32) -> Int32 {
    pixels[icon.text_offset.reinterpret_as_int() + 4 * (40 * y + x) + channel].to_int()
  }
  assert_eq(p(19, 20, 3), 0)
  assert_eq(p(2, 2, 2), 255)
  assert_eq(p(20, 9, 1), 255)
  assert_eq(p(5, 19, 3), 0)
  assert_true(p(31, 20, 0) > 240 && p(31, 20, 2) < 15)
  assert_true(p(8, 20, 2) > 240 && p(8, 20, 0) < 15)
  assert_true(p(20, 31, 0) > 110 && p(20, 31, 0) < 146)
}

///|
test "angular gradients follow the CSS turn direction and interpolate omitted stops" {
  let paint = angular_paint("conic-gradient(from 0.25turn, #f00, #0f0, #00f)").unwrap()
  assert_eq(paint.sample(1, 0).r, 255)
  assert_eq(paint.sample(-1, 0).g, 255)
  assert_eq(paint.sample(0, 1).b, 0)
  assert_true(paint.sample(0, -1).b >= 127)
  let pad = angular_paint("conic-gradient(#ff0000 10%, #0000ff 70%)").unwrap()
  assert_eq(pad.sample(0, -1).r, 255)
  assert_eq(pad.sample(-1, 0).b, 255)
  for
    invalid in [
      "conic-gradient(#f00)", "conic-gradient(#abcd, #abcd)", "conic-gradient(#abc 70%, #fed 50%)",
      "conic-gradient(#00f, )", "conic-gradient(from 15bad, #fff, #000)", "url(artwork.svg)",
      "conic-gradient(#f00, var(--custom))", "conic-gradient(from 20%,#fff,#000)",
      "conic-gradient(rgb(123456789012,0,0),#000)",
    ] {
    assert_true(angular_paint(invalid) is None)
  }
}

///|
test "static foreign boxes use the view origin and never become image sources" {
  let xml =
    #|<svg viewBox="-30 -10 60 20"><foreignObject x="-20" y="-5" width="40" height="10">
    #|<div style="width:100%;height:100%;background-image:conic-gradient(#f00,#00f)"></div>
    #|</foreignObject></svg>
  let img = render_inline_artwork(xml, 120, 40).unwrap()
  assert_eq(img.get_pixel(19, 20).a, 0)
  assert_eq(img.get_pixel(20, 20).a, 255)
  assert_eq(img.get_pixel(99, 29).a, 255)
  assert_eq(img.get_pixel(100, 29).a, 0)
  assert_eq(img.get_pixel(20, 30).a, 0)
  let cache = IconRasterCache::new()
  let src = "data:image/svg+xml," + xml
  let cmds = []
  let pixels = []
  // Cache hits must never leak inline-only paints into image or mask contexts.
  cache.emit_svg(src, 0, 0, 60, 20, 1, cmds, pixels, inline_svg=true)
  cache.emit_svg(src, 0, 0, 60, 20, 1, cmds, pixels)
  cache.emit_svg(src, 0, 0, 60, 20, 1, cmds, pixels, tint=Some(0xff112233U))
  assert_eq(cmds.length(), 1)
  assert_eq(pixels.length(), 60 * 20 * 4)
  assert_true(icon_source(src) is None)
  assert_true(render_inline_artwork(xml, 0, 0) is None)
  assert_true(render_inline_artwork(xml, 1200, 400) is None)
}

///|
test "static inline artwork rejects external links, unsupported content and broken geometry" {
  let xml =
    #|<svg viewBox="0 0 20 20"><g clip-path="url(#mark)"><foreignObject width="20" height="20">
    #|<div style="background:conic-gradient(#fff,#000);width:100%;height:100%"></div>
    #|</foreignObject></g><defs><clipPath id="mark"><circle cx="10" cy="10" r="6"/></clipPath></defs></svg>
  let img = render_inline_artwork(xml, 40, 40).unwrap()
  assert_eq(img.get_pixel(0, 0).a, 0)
  assert_eq(img.get_pixel(14, 14).a, 255)
  for
    change in [
      ("url(#mark)", "url(other.svg#mark)"),
      ("url(#mark)", "url(#absent)"),
      ("<div ", "<div onclick=\"run()\" "),
      ("</div>", "<span></span></div>"),
      ("</div>", "visible</div>"),
      ("</div>", "<script>run()</script></div>"),
      ("width:100%", "width:25%"),
      ("background:", "background:url(example);color:"),
      ("<circle", "<circle href=\"other.svg\""),
      ("<circle", "<circle transform=\"scale(2)\""),
      ("<circle", "<path d=\"M0 0Z10\""),
      ("<circle", "<use href=\"#mark\""),
      ("width=\"20\"", "width=\"90000\""),
      ("width=\"20\"", "width=\"-1\""),
      ("<foreignObject ", "<foreignObject transform=\"matrix(1 1 1 1 0 0)\" "),
      ("<foreignObject ", "<foreignObject transform=\"matrix(2 3 0 0)\" "),
      ("0 0 20 20", "0 0 0 1"),
      ("0 0 20 20", "0 0 2 4"),
    ] {
    let bad = xml.replace_all(old=change.0, new=change.1)
    assert_true(render_inline_artwork(bad, 40, 40) is None, msg=bad)
  }
}

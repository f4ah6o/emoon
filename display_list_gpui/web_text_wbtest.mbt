///|
test "web ink snaps each glyph at a quarter pixel, preserving color and integer translations" {
  if @linux_text.require_grayscale_raster() is Err(_) {
    return
  }
  fn label(x : Double) -> (@primitives.Rect, Bytes) raise {
    let cmd = make_cmd(
      5,
      x,
      10,
      130,
      24,
      0x334455aaU,
      font_size=14,
      text_len=5U,
    )
    guard raster_text(cmd, "Frame", "DejaVu Sans", 400, 65536)
      is Some((_, _, rect, pixels)) else {
      fail("fractional run did not render")
    }
    (rect, pixels)
  }
  let (a, pixels) = label(10.0)
  let (_, small) = label(10.01)
  let (b, half) = label(10.5)
  let (c, whole) = label(11.0)
  assert_eq(a.left(), b.left())
  assert_eq(a.left() + 1, c.left())
  assert_true(pixels != half)
  assert_true(pixels == whole)
  // A 0.01 px shift is in the same phase for the first glyph. Later
  // glyphs can cross a phase boundary at their own fractional advances.
  let width = (a.right() - a.left()).to_int()
  for y in 0..<(a.bottom() - a.top()).to_int() {
    for x in 0..<11 {
      let alpha = (y * width + x) * 4 + 3
      assert_eq(pixels[alpha], small[alpha])
    }
  }
  let mut ink = 0
  for i = 0; i < pixels.length(); i = i + 4 {
    if pixels[i + 3] != b'\x00' {
      assert_eq(pixels[i], b'\x33')
      assert_eq(pixels[i + 1], b'\x44')
      assert_eq(pixels[i + 2], b'\x55')
      assert_true(pixels[i + 3] <= b'\xaa')
      ink += 1
    }
  }
  assert_true(ink > 0)
}

///|
test "web ink rejects invalid encodings or buffer lengths before drawing" {
  let buf = Bytes::make(4096, b'\x00')
  let family = b"DejaVu Sans"
  fn draw(text : Bytes, width : Int32, size : Int32) -> Int32 {
    web_raster(
      text,
      text.length(),
      family,
      family.length(),
      12,
      400,
      0,
      0.0,
      2,
      2,
      width,
      32,
      0xffffffffU,
      buf,
      size,
    )
  }
  assert_eq(draw(b"\xff", 32, buf.length()), 0)
  assert_eq(draw(b"a", 32, buf.length() - 1), 0)
  assert_eq(draw(b"a", 2147483647, buf.length()), 0)
  assert_eq(draw(b"a\nb", 32, buf.length()), 0)
  assert_true(buf == Bytes::make(buf.length(), b'\x00'))
}

///|
test "unsupported runs and exhausted pixel budgets retain the text renderer" {
  let cmd = make_cmd(5, 0, 0, 220, 24, 0xffffffffU, font_size=13, text_len=7U)
  let font = "DejaVu Sans"
  assert_true(raster_text(cmd, "One\nTwo", font, 400, 65536) is None)
  assert_true(raster_text(cmd, "One\tTwo", font, 400, 65536) is None)
  assert_true(raster_text(cmd, "Example", "monospace", 400, 65536) is None)
  assert_true(raster_text(cmd, "Example", "system-ui", 400, 65536) is None)
  assert_true(raster_text(cmd, "Example", font, 400, 16) is None)
  assert_true(
    raster_text({ ..cmd, w: 1.0e20, }, "Example", font, 400, 65536) is None,
  )
  assert_true(
    raster_text({ ..cmd, h: 257, }, "Example", font, 400, 65536) is None,
  )
  assert_true(
    raster_text({ ..cmd, y: 0.5, }, "Example", font, 400, 65536) is None,
  )
}

///|
test "web ink keeps nested clips, scale fallback and the original display list" {
  if @linux_text.require_grayscale_raster() is Err(_) {
    return
  }
  let html =
    #|<main><div>Long label</div></main>
  let css =
    #|body{margin:0}main{overflow:hidden;width:42px;height:30px}div{width:24px;overflow:hidden;white-space:nowrap;font:14px/22px DejaVu Sans}
  let dl = @display_list.render_html_to_display_list(html, [css], 200, 100)
  let original = dl.cmds.copy()
  guard display_list_to_scene(dl, 200, 100) is Ok(defaults) else {
    fail("plain scene")
  }
  guard display_list_to_scene(dl, 200, 100, web_paint=true) is Ok(frame) else {
    fail("web scene")
  }
  guard display_list_to_scene(dl, 200, 100, web_paint=true, scale=2) is Ok(hidpi) else {
    fail("scaled scene")
  }
  guard display_list_to_scene(dl, 200, 100, web_text=true) is Ok(text_only) else {
    fail("fractional text only")
  }
  guard display_list_to_scene(
    dl, 200, 100, web_paint=true, web_text=false,
  ) is Ok(boxes_only) else { fail("snapped boxes only") }
  assert_eq(text_only.images.length(), 1)
  assert_true(boxes_only.images.is_empty())
  assert_true(dl.cmds == original)
  assert_true(defaults.images.is_empty() && hidpi.images.is_empty())
  assert_true(
    defaults.snapshot
    .items()
    .any(fn(i) { i is @scene.StyledTextRunItem(text="Long label", ..) }),
  )
  assert_true(
    hidpi.snapshot
    .items()
    .any(fn(i) { i is @scene.StyledTextRunItem(text="Long label", ..) }),
  )
  assert_eq(frame.images.length(), 1)
  assert_true(
    frame.snapshot
    .items()
    .any(fn(i) { i is @scene.ImageItem(clip_chain_id=Some(_), ..) }),
  )
  assert_true(
    frame.snapshot.clip_chains().any(fn(c) { c.rects().length() >= 2 }),
  )
}

///|
test "document images take precedence over optional glyph textures" {
  if @linux_text.require_grayscale_raster() is Err(_) {
    return
  }
  let dl = @display_list.render_html_to_display_list(
    "<div style=\"font-family:DejaVu Sans\">Budget</div>",
    [],
    200,
    100,
  )
  // Aliased one-pixel uploads exercise both conservative reservation
  // and content reuse without allocating a large fixture.
  for _ in 0..<256 {
    dl.cmds.push(make_cmd(6, 0, 0, 1, 1, 0U, text_len=4U))
  }
  guard display_list_to_scene(dl, 200, 100, web_paint=true) is Ok(scene) else {
    fail("scene")
  }
  assert_eq(scene.images.length(), 1)
  assert_eq(scene.images[0].width, 1)
  assert_true(
    scene.snapshot
    .items()
    .any(fn(i) { i is @scene.StyledTextRunItem(text="Budget", ..) }),
  )
}

///|
test "adjacent web fills and borders share a snapped edge without altering hit coordinates" {
  let fill = make_cmd(1, 0.25, 30.5, 20.5, 36, 0xff0000ffU)
  let line = make_cmd(2, 20.75, 30.5, 32.5, 36, 0x00000029U, border_width=1)
  let first = snap_web_box(fill)
  let second = snap_web_box(line)
  assert_eq(first.y, 31.0)
  assert_eq(second.y + second.h, 67.0)
  assert_eq(first.x + first.w, second.x)
  assert_eq(second.w, 32.0)
  assert_eq(second.border_width, 1.0)
  assert_eq(fill.x + fill.w, 20.75)
  assert_eq(fill.y, 30.5)
  let subtle = make_cmd(1, 2.5, 0.25, 90, 0.25, 0x303030ffU)
  assert_eq(snap_web_box(subtle).h, 0.25)
  for op in [3, 4, 5, 6] {
    let other = make_cmd(op, 0.25, 30.5, 20.5, 36, 0x000000ffU)
    assert_eq(snap_web_box(other).x, 0.25)
    assert_eq(snap_web_box(other).y, 30.5)
  }
}

///|
test "autospacing shifts following glyphs and keeps the leading glyph in place" {
  if @linux_text.require_grayscale_raster() is Err(_) { return }
  let cmd = make_cmd(5, 10, 10, 100, 26, 0xffffffffU, font_size=16, text_len=4U)
  let family = "Liberation Sans,Noto Sans CJK JP"
  let a = raster_text(cmd, "1日", family, 400, 65536)
  let b = raster_text(cmd, "1日", family, 400, 65536, autospace=true)
  // Hosts missing scalable CJK glyphs use the standard text fallback.
  guard a is Some((w,h,_,plain)) else {
    assert_true(b is None)
    return
  }
  guard b is Some((_,_,_,spaced)) else { fail("spaced run") }
  assert_true(plain != spaced)
  for y in 0..<h {
    for x in 0..<12 {
      let i = 4 * (y * w + x) + 3
      assert_eq(plain[i], spaced[i])
    }
    for x in 16..<35 {
      let i = 4 * (y * w + x) + 3
      assert_eq(plain[i], spaced[i+8])
    }
  }
}

///|
test "empty glyphs between scripts advance the pen without requiring color ink" {
  if @linux_text.require_grayscale_raster() is Err(_) { return }
  fn last_ink(w : Int, h : Int, pixels : Bytes) -> Int {
    for x = w - 1; x >= 0; x = x - 1 {
      for y in 0..<h {
        if pixels[4 * (y * w + x) + 3] != b'\x00' { return x }
      }
    }
    -1
  }
  let cmd = make_cmd(5, 10, 10, 120, 26, 0xffffffffU, font_size=16, text_len=9U)
  let family = "Liberation Sans,Noto Sans CJK JP"
  let text = "1日a漢b"
  guard raster_text(cmd, text, family, 400, 65536) is Some((w,h,_,plain)) else {
    return // No scalable CJK font on this host.
  }
  let right = last_ink(w, h, plain)
  assert_true(right > 0)
  for _ in 0..<4 {
    guard raster_text(cmd, text, family, 400, 65536, autospace=true)
      is Some((_,_,_,spaced)) else { fail("missing spaced run") }
    // Four boundaries at one eighth of 16 px each.
    assert_eq(last_ink(w, h, spaced), right + 8)
  }
}

///|
test "box snapping is independent of text rasterization and keeps scaled geometry" {
  let dl = @display_list.render_html_to_display_list("<main></main>", [], 200, 100)
  dl.cmds.clear()
  dl.cmds.push(make_cmd(1, 0.25, 30.5, 20.5, 36, 0xff0000ffU))
  for (text, snap, scale, x, y) in [
    (false, false, 1.0, 0.25, 30.5),
    (true, false, 1.0, 0.25, 30.5),
    (false, true, 1.0, 0.0, 31.0),
    (true, true, 1.0, 0.0, 31.0),
    (true, true, 2.0, 0.25, 30.5),
  ] {
    guard display_list_to_scene(
      dl, 200, 100, web_text=text, web_paint=snap, scale~,
    ) is Ok(frame) else { fail("scene") }
    guard frame.snapshot.items() is [@scene.QuadItem(bounds~, ..)] else {
      fail("quad")
    }
    assert_eq(bounds.origin.x, x)
    assert_eq(bounds.origin.y, y)
  }
  assert_eq(dl.cmds[0].y, 30.5)
}

///|
test "letter spacing moves later glyphs, keeps the first in place and rejects oversize gaps" {
  if @linux_text.require_grayscale_raster() is Err(_) { return }
  let cmd = make_cmd(5, 10, 10, 130, 24, 0xffffffffU, font_size=14, text_len=4U)
  fn label(gap : Double) -> Bytes raise {
    guard raster_text(cmd, "mmmm", "DejaVu Sans", 400, 65536, spacing=gap)
      is Some((_, _, _, pixels)) else { fail("missing text") }
    pixels
  }
  let normal = label(0)
  let loose = label(2.25)
  let tight = label(-0.5)
  assert_true(normal != loose && tight != normal)
  for y in 0..<32 {
    for x in 0..<15 {
      let i = (y * 139 + x) * 4 + 3
      assert_eq(normal[i], loose[i])
      assert_eq(normal[i], tight[i])
    }
  }
  assert_true(raster_text(cmd, "mmmm", "DejaVu Sans", 400, 65536, spacing=1024) is None)
}

///|
test "a monospace fallback preserves primary ink without changing terminal cells" {
  guard @linux_text.require_grayscale_raster() is Ok(_) else { return }
  let cmd = make_cmd(
    5,
    10.5,
    10,
    130,
    24,
    0x334455aaU,
    font_size=14,
    text_len=5U,
  )
  for
    family in [
      "monospace,serif", "DejaVu Sans Mono,monospace", "DejaVu Sans Mono,monospace,Noto Sans CJK JP",
    ] {
    assert_true(raster_text(cmd, "Frame", family, 400, 65536) is None)
  }
  fn render(family : String) -> Bytes raise {
    guard raster_text(cmd, "Frame", family, 400, 65536)
      is Some((_, _, _, pixels)) else {
      fail("proportional run did not render")
    }
    pixels
  }
  let primary = render("DejaVu Sans")
  assert_true(primary == render("DejaVu Sans,DejaVu Sans Mono,monospace"))
}

///|
fn edge_alpha(color : UInt32) -> Bytes raise {
  let label = make_cmd(5, 6.25, 10, 130, 28, color, font_size=20, text_len=5U)
  guard raster_text(label, "Frame", "DejaVu Sans", 400, 65536)
    is Some((_, _, _, pixels)) else {
    fail("missing proportional grayscale run")
  }
  Bytes::makei(pixels.length() / 4, i => pixels[4 * i + 3])
}

///|
test "grayscale text contrast changes partial coverage and preserves solid ink and holes" {
  if @linux_text.require_grayscale_raster() is Err(_) {
    return
  }
  let dark = edge_alpha(0x000000ffU)
  let light = edge_alpha(0xffffffffU)
  let translucent = edge_alpha(0xffffff80U)
  let mut adjusted = 0
  let mut solid = 0
  for i in 0..<dark.length() {
    let a = dark[i].to_int()
    let b = light[i].to_int()
    if a == 0 || a == 255 {
      assert_eq(a, b)
      if a == 255 { solid += 1 }
    }
    if b > a { adjusted += 1 }
    assert_true(b >= a)
    assert_true(b - a <= 18)
    assert_eq(translucent[i].to_int(), (b * 128 + 127) / 255)
  }
  assert_true(solid > 0)
  assert_true(adjusted > 0)
}

///|
test "coverage uses the luminance of the foreground, independent of the previous run" {
  if @linux_text.require_grayscale_raster() is Err(_) {
    return
  }
  let red = edge_alpha(0xff0000ffU)
  let green = edge_alpha(0x00ff00ffU)
  let blue = edge_alpha(0x0000ffffU)
  assert_true(red != green && blue != red)
  assert_true(blue == edge_alpha(0x000000ffU))
  assert_true(red == edge_alpha(0x242424ffU))
  assert_true(green == edge_alpha(0xb6b6b6ffU))
  assert_true(red == edge_alpha(0xff0000ffU))
}

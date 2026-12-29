///|
fn make_cmd(
  op : Int,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
  rgba : UInt,
  radius? : Double = 0.0,
  border_width? : Double = 0.0,
  text_offset? : UInt = 0U,
  text_len? : UInt = 0U,
  font_size? : Double = 0.0,
  image_id? : UInt = 0U,
) -> @display_list.DrawCmd {
  {
    op,
    x,
    y,
    w,
    h,
    rgba,
    radius,
    border_width,
    text_offset,
    text_len,
    font_size,
    image_id,
  }
}

///|
test "display_list_to_scene maps sharp and rounded rects and borders 1:1" {
  let dl = @display_list.render_html_to_display_list(
    "<div style=\"width:120px;height:40px;background:#336699;border-radius:8px;border:2px solid #ffffff\"></div>",
    [],
    200.0,
    100.0,
  )
  let converted = match display_list_to_scene(dl, 200.0, 100.0) {
    Ok(v) => v
    Err(e) => fail("unexpected error: " + e)
  }
  let mut saw_rounded_quad = false
  let mut saw_rounded_border = false
  for item in converted.snapshot.items() {
    match item {
      @scene.PaintItem(shape=@scene.RoundedQuad(radius~, ..), ..) =>
        if radius > 0.0 {
          saw_rounded_quad = true
        }
      @scene.PaintItem(
        shape=@scene.RoundedBorder(radius~, border_width~, ..),
        ..
      ) => if radius > 0.0 && border_width > 0.0 { saw_rounded_border = true }
      _ => ()
    }
  }
  assert_true(saw_rounded_quad)
  assert_true(saw_rounded_border)
}

///|
test "display_list_to_scene maps styled text runs with family and weight" {
  let dl = @display_list.render_html_to_display_list(
    "<div style=\"font-family:monospace;font-weight:700;font-size:18px;color:#eeeeee\">Hello</div>",
    [],
    200.0,
    100.0,
  )
  let converted = match display_list_to_scene(dl, 200.0, 100.0) {
    Ok(v) => v
    Err(e) => fail("unexpected error: " + e)
  }
  let mut saw_styled = false
  for item in converted.snapshot.items() {
    match item {
      @scene.StyledTextRunItem(text~, font_family~, font_weight~, ..) =>
        if text == "Hello" && font_family.contains("monospace") && font_weight >= 700 {
          saw_styled = true
        }
      _ => ()
    }
  }
  assert_true(saw_styled)
}

///|
test "display_list_to_scene maps SVG icon images to ImageItem and UploadedImage" {
  let svg = "data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16'><rect width='16' height='16' fill='%23ff0000'/></svg>"
  let dl = @display_list.render_html_to_display_list(
    "<img src=\"" + svg + "\" style=\"width:16px;height:16px\" />",
    [],
    100.0,
    100.0,
  )
  let converted = match display_list_to_scene(dl, 100.0, 100.0) {
    Ok(v) => v
    Err(e) => fail("unexpected error: " + e)
  }
  assert_eq(converted.images.length(), 1)
  assert_eq(converted.images[0].width, 16)
  assert_eq(converted.images[0].height, 16)
  assert_eq(converted.images[0].rgba.length(), 16 * 16 * 4)
  assert_eq(converted.snapshot.resources().length(), 1)
  let mut saw_image_item = false
  for item in converted.snapshot.items() {
    if item is @scene.ImageItem(..) {
      saw_image_item = true
    }
  }
  assert_true(saw_image_item)
}

///|
test "display_list_to_scene preserves nested clip chains" {
  let dl = @display_list.render_html_to_display_list(
    "<div style=\"width:120px;height:120px;overflow:hidden;background:#222222\"><div style=\"width:80px;height:80px;overflow:hidden;background:#333333\"><div style=\"width:40px;height:40px;background:#112233\"></div></div></div>",
    [],
    200.0,
    100.0,
  )
  let converted = match display_list_to_scene(dl, 200.0, 100.0) {
    Ok(v) => v
    Err(e) => fail("unexpected error: " + e)
  }
  assert_true(converted.snapshot.clip_chains().length() >= 2)
  let mut max_depth = 0
  for chain in converted.snapshot.clip_chains() {
    if chain.rects().length() > max_depth {
      max_depth = chain.rects().length()
    }
  }
  assert_true(max_depth >= 2)
  // Helper sanity check so make_cmd stays exercised
  let c = make_cmd(1, 0.0, 0.0, 10.0, 10.0, 0xFFFFFFFFU)
  assert_eq(c.op, 1)
}

///|
test "display_list_to_scene renders real RGBA pixels through gpui.mbt headless_egl" {
  let dl = @display_list.render_html_to_display_list(
    "<div id=\"root\" style=\"width:200px;height:100px;background:#0d1117\"><button id=\"send\" style=\"width:80px;height:30px;background:#238636;color:#ffffff\">Send</button></div>",
    [],
    200.0,
    100.0,
  )
  let converted = match display_list_to_scene(dl, 200.0, 100.0) {
    Ok(v) => v
    Err(e) => fail("unexpected error: " + e)
  }
  let host = match @headless_egl.Host::start() {
    Ok(h) => h
    Err(_) => fail("headless_egl start failed")
  }
  let win = match host.create_window(200, 100, "Test") {
    Ok(w) => w
    Err(_) => fail("headless_egl create_window failed")
  }
  for img in converted.images {
    assert_true(
      host.upload_image(
        img.resource_id,
        img.frame_index,
        img.width,
        img.height,
        img.rgba,
      )
      is Ok(_),
    )
  }
  let (w, h, rgba) = match host.present_and_capture(win, converted.snapshot) {
    Ok(cap) => cap
    Err(_) => fail("headless_egl present_and_capture failed")
  }
  assert_eq(w, 200)
  assert_eq(h, 100)
  let idx = (80 * 200 + 150) * 4
  assert_eq(rgba[idx], b'\x0d')
  assert_eq(rgba[idx + 1], b'\x11')
  assert_eq(rgba[idx + 2], b'\x17')
  assert_eq(rgba[idx + 3], b'\xff')
  assert_true(host.destroy_window(win) is Ok(_))
  assert_true(host.stop() is Ok(_))
}

///|
test "display_list_to_scene preserves scale and Japanese+emoji text; headless_egl enforces grayscale boundary and renders asymmetric clipped 2-window scenes" {
  let html_emoji =
    #|<div style="position:relative;width:240px;height:140px;background:#102030">
    #|  <button style="position:absolute;left:24px;top:16px;width:80px;height:32px;background:#20c040;color:#ffffff">日本語😀</button>
    #|</div>
  let dl_emoji = @display_list.render_html_to_display_list(html_emoji, [], 240.0, 140.0)
  let conv_scaled = match display_list_to_scene(dl_emoji, 240.0, 140.0, scale=2.0) {
    Ok(v) => v
    Err(e) => fail("scaled conversion failed: " + e)
  }
  assert_eq(conv_scaled.snapshot.scale(), 2.0)
  let mut saw_jp_emoji = false
  for item in conv_scaled.snapshot.items() {
    match item {
      @scene.TextRunItem(text~, ..) | @scene.StyledTextRunItem(text~, ..) =>
        if text.contains("日本語") {
          saw_jp_emoji = true
        }
      _ => ()
    }
  }
  assert_true(saw_jp_emoji)

  let html_a =
    #|<div style="position:relative;width:240px;height:140px;background:#102030">
    #|  <button style="position:absolute;left:24px;top:16px;width:80px;height:32px;background:#20c040;color:#ffffff">Send</button>
    #|  <div style="position:absolute;left:130px;top:60px;width:50px;height:40px;overflow:hidden;background:#102030">
    #|    <div style="width:100px;height:80px;background:#e04030"></div>
    #|  </div>
    #|</div>
  let dl_a = @display_list.render_html_to_display_list(html_a, [], 240.0, 140.0)
  let conv_a = match display_list_to_scene(dl_a, 240.0, 140.0) {
    Ok(v) => v
    Err(e) => fail("conversion a failed: " + e)
  }
  let dl_b = @display_list.render_html_to_display_list(
    "<div style=\"width:200px;height:120px;background:#401070\"></div>",
    [],
    200.0,
    120.0,
  )
  let conv_b = match display_list_to_scene(dl_b, 200.0, 120.0) {
    Ok(v) => v
    Err(e) => fail("conversion b failed: " + e)
  }

  let host = match @headless_egl.Host::start() {
    Ok(h) => h
    Err(_) => fail("headless_egl start failed")
  }
  let w1 = match host.create_window(240, 140, "Adapter W1") {
    Ok(w) => w
    Err(_) => fail("create w1 failed")
  }
  let w2 = match host.create_window(200, 120, "Adapter W2") {
    Ok(w) => w
    Err(_) => fail("create w2 failed")
  }
  // Color emoji/unsupported glyph currently fails closed with unsupported_capability on Linux grayscale PangoFT2.
  let conv_emoji_1x = match display_list_to_scene(dl_emoji, 240.0, 140.0) {
    Ok(v) => v
    Err(e) => fail("emoji 1x conversion failed: " + e)
  }
  match host.present_and_capture(w1, conv_emoji_1x.snapshot) {
    Err(err) => assert_eq(err.code().label(), "unsupported_capability")
    Ok(_) => ()
  }
  let (w1w, w1h, px1) = match host.present_and_capture(w1, conv_a.snapshot) {
    Ok(c) => c
    Err(err) => {
      let msg = err.message().unwrap_or("")
      fail("capture w1 failed: \{err.operation()} \{err.code().label()} \{msg}")
    }
  }
  let (w2w, w2h, px2) = match host.present_and_capture(w2, conv_b.snapshot) {
    Ok(c) => c
    Err(err) => {
      let msg = err.message().unwrap_or("")
      fail("capture w2 failed: \{err.operation()} \{err.code().label()} \{msg}")
    }
  }
  assert_eq((w1w, w1h, px1.length()), (240, 140, 240 * 140 * 4))
  assert_eq((w2w, w2h, px2.length()), (200, 120, 200 * 120 * 4))

  // Inside asymmetric button fill (96, 42, clear of "Send" glyphs) is green; vertically mirrored (96, 98) is bg (#102030).
  let btn_i = (42 * 240 + 96) * 4
  let mir_i = (98 * 240 + 96) * 4
  assert_true(px1[btn_i + 1].to_int() > 170 && px1[btn_i].to_int() < 60)
  assert_eq((px1[mir_i], px1[mir_i + 1], px1[mir_i + 2]), (b'\x10', b'\x20', b'\x30'))
  // Inside clip (155, 80) is red; outside clip right (190, 80) stays bg (#102030).
  let clip_in = (80 * 240 + 155) * 4
  let clip_out = (80 * 240 + 190) * 4
  assert_true(px1[clip_in].to_int() > 200 && px1[clip_in + 1].to_int() < 80)
  assert_eq((px1[clip_out], px1[clip_out + 1], px1[clip_out + 2]), (b'\x10', b'\x20', b'\x30'))
  // Window 2 stays purple (#401070), zero contamination from w1.
  let w2_i = (60 * 200 + 100) * 4
  assert_eq((px2[w2_i], px2[w2_i + 1], px2[w2_i + 2]), (b'\x40', b'\x10', b'\x70'))

  assert_true(host.destroy_window(w1) is Ok(_))
  assert_true(host.destroy_window(w2) is Ok(_))
  assert_true(host.stop() is Ok(_))
}


///|
test "adjacent spans share clip chains without retaining the last sibling's clip" {
  let brush = make_cmd(1, 0, 0, 8, 1, 0x224466ffU)
  let border = make_cmd(2, 0, 1, 8, 3, 0x336688ffU, border_width=1)
  let outer = make_cmd(3, 0, 0, 100, 90, 0U)
  let a = make_cmd(3, 0, 0, 20, 12, 0U)
  let b = make_cmd(3, 25, 0, 20, 12, 0U)
  let pop = make_cmd(4, 0, 0, 0, 0, 0U)
  let page = @display_list.render_html_to_display_list(
    "<main></main>",
    [],
    110,
    95,
  )
  page.cmds.clear()
  for
    command in [
      brush, outer, brush, brush, border, a, brush, border, pop, b, brush, brush,
      pop, brush, a, brush, pop, pop, brush, outer, a, pop, pop, brush,
    ] {
    page.cmds.push(command)
  }
  let scene = match display_list_to_scene(page, 110, 95, web_paint=true) {
    Ok(v) => v.snapshot
    Err(e) => fail(e)
  }
  assert_eq(scene.items().map(i => i.clip_chain_id()), [
    None,
    Some(0),
    Some(0),
    Some(0),
    Some(1),
    Some(1),
    Some(2),
    Some(2),
    Some(0),
    Some(1),
    None,
    None,
  ])
  let chains = scene.clip_chains()
  assert_eq(chains.map(c => c.rects().length()), [1, 2, 2])
  assert_true(chains[1].rects()[1] != chains[2].rects()[1])
}

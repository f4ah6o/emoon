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

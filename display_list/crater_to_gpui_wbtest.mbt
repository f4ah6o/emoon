///|
test "LiveDomLayout sync getBoundingClientRect caches layout and emits DisplayList commands" {
  let layout = LiveDomLayout::new(200.0, 100.0)
  let html = "<div id=\"root\" style=\"width:200px;height:100px;background:#0d1117\"><button id=\"send\" style=\"width:80px;height:30px;background:#238636;color:#ffffff\">Send</button></div>"
  layout.set_document(html)

  // First sync rect triggers layout pass #1
  let send_box = match layout.get_bounding_client_rect("send") {
    Some(b) => b
    None => fail("missing #send bounding box")
  }
  assert_eq(layout.layout_pass_count(), 1)
  // Second sync rect without mutation reuses cached layout (still pass #1)
  assert_eq(layout.get_bounding_client_rect("root") is Some(_), true)
  assert_eq(layout.layout_pass_count(), 1)

  let dl = layout.ensure_layout()
  assert_eq(
    dl.hit_test_id(send_box.x + 10.0, send_box.y + 10.0),
    Some("send"),
  )
  let mut saw_bg = false
  let mut saw_btn = false
  for cmd in dl.cmds {
    if cmd.op == 1 && cmd.rgba == 0x0d1117ffU {
      saw_bg = true
    }
    if cmd.op == 1 && cmd.rgba == 0x238636ffU {
      saw_btn = true
    }
  }
  assert_true(saw_bg)
  assert_true(saw_btn)
}

///|
test "DisplayList propagates border-radius, opacity, font_size, and overflow clipping" {
  let html =
    #|<div id="card" style="width:160px;height:60px;background:#ffffff;border:1px solid #0000001a;border-radius:12px">
    #|  <button id="disabled-btn" style="width:120px;height:40px;background:#0f1115;color:#ffffff;font-size:24px;opacity:0.4;border-radius:10px">Sign in</button>
    #|  <div id="sr" style="width:1px;height:1px;overflow:hidden">Hidden</div>
    #|</div>
  let dl = render_html_to_display_list(html, [], 200.0, 100.0)
  let mut saw_rounded_fill = false
  let mut saw_translucent_btn = false
  let mut saw_24px_text = false
  let mut push_clips = 0
  let mut pop_clips = 0
  for cmd in dl.cmds {
    if cmd.op == 1 && cmd.radius >= 10.0 {
      saw_rounded_fill = true
    }
    if cmd.op == 1 && (cmd.rgba & 0xFFU) > 0U && (cmd.rgba & 0xFFU) < 200U {
      saw_translucent_btn = true
    }
    if cmd.op == 5 && cmd.font_size >= 23.0 {
      saw_24px_text = true
    }
    if cmd.op == 3 {
      push_clips = push_clips + 1
    }
    if cmd.op == 4 {
      pop_clips = pop_clips + 1
    }
  }
  assert_true(saw_rounded_fill)
  assert_true(saw_translucent_btn)
  assert_true(saw_24px_text)
  assert_eq(push_clips, pop_clips)
  assert_true(push_clips >= 2)
}

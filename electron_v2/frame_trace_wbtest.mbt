///|
test "frame trace filters text and records redraws without a DOM mutation" {
  let config =
    #|[{"id":"row","text":false},{"id":"@class:_title","text":true}]
  guard FrameTrace::parse(config) is Some(trace) else { fail("config") }
  let layout = @display_list.LiveDomLayout::new(300, 180)
  let html =
    #|<body><div id="row">secret</div><div id="other">unrequested</div><div class="abc_title">Heading</div></body>
  layout.set_document(html, css=["body{margin:0}div{width:200px;height:60px}"])
  trace.prepare(layout)
  let passes = layout.layout_pass_count()
  trace.prepare(layout)
  assert_eq(layout.layout_pass_count(), passes)
  guard trace.submitted(9UL, layout) is Some(line) else { fail("initial") }
  assert_true(line.has_prefix("emoon: frame "))
  assert_true(line.contains("\"window\":\"9\""))
  assert_true(line.contains("Heading"))
  assert_true(line.contains("row"))
  assert_false(line.contains("secret"))
  assert_false(line.contains("unrequested"))
  assert_eq(trace.submitted(9UL, layout), None)
  trace.wheel(60, 50, 0, 40)
  layout.set_scroll(0, 40)
  trace.prepare(layout)
  guard trace.submitted(9UL, layout) is Some(next) else { fail("wheel") }
  assert_true(next.contains("\"scroll\":[0,40]"))
  assert_true(next.contains("\"y\":-40"))
  assert_true(next.contains("\"wheels\":1"))
  assert_true(next.contains("\"lastWheel\":[60,50,0,40]"))
  layout.set_viewport(240, 160)
  trace.prepare(layout)
  guard trace.submitted(9UL, layout) is Some(resized) else { fail("resize") }
  assert_true(resized.contains("\"viewport\":[240,160]"))
}

///|
test "frame trace acknowledges clamped ticks and coalesces deferred work per window" {
  guard FrameTrace::parse("[]") is Some(a) else { fail("first window") }
  guard FrameTrace::parse("[]") is Some(b) else { fail("second window") }
  let layout = @display_list.LiveDomLayout::new(300, 180)
  a.prepare(layout)
  ignore(a.submitted(1UL, layout))
  let passes = layout.layout_pass_count()
  a.wheel(10, 15, 0, -40)
  a.prepare(layout)
  // No submission for the first tick if GPUI returned busy.
  a.wheel(11, 16, 0, -40)
  a.prepare(layout)
  guard a.submitted(1UL, layout) is Some(line) else { fail("clamped") }
  assert_eq(layout.layout_pass_count(), passes)
  assert_true(line.contains("\"scroll\":[0,0]"))
  assert_true(line.contains("\"wheels\":2"))
  assert_true(line.contains("\"serial\":2"))
  assert_eq(b.submitted(2UL, layout), None)
  assert_true(FrameTrace::parse("bad config") is None)
  assert_true(FrameTrace::parse("[{}]") is None)
}

///|
test "frame aliases retain author IDs, test IDs, class and tag in document order" {
  let config =
    #|[{"id":"row","text":false},{"id":"slot","text":false},{"id":"@testid:foo","text":false},{"id":"@class:_a","text":false},{"id":"@class:a","text":false},{"id":"@tag:div","text":true}]
  guard FrameTrace::parse(config) is Some(trace) else { fail("config") }
  let layout = @display_list.LiveDomLayout::new(300, 180)
  let html =
    #|<body><div id="row" data-vrt-probe="slot" data-testid="foo" class="abc_a">top<div>child</div></div></body>
  layout.set_document(html, css=["body{margin:0}div{width:200px;height:60px}"])
  trace.prepare(layout)
  let rows = trace.boxes.stringify()
  for name in ["row", "slot", "@testid:foo", "@class:_a", "@class:a"] {
    assert_true(rows.contains("\"id\":\"" + name + "\""))
  }
  assert_eq(rows.split("\"text\"").count(), 3)
  assert_true(rows.contains("topchild"))
  assert_eq(layout.ensure_layout().hit_test_id(2, 2), Some("row"))
}

///|
test "click acknowledgements wait for a successful frame even without layout changes" {
  guard FrameTrace::parse("[]") is Some(trace) else { fail("config") }
  let layout = @display_list.LiveDomLayout::new(300, 180)
  trace.prepare(layout)
  guard trace.submitted(1UL, layout) is Some(initial) else { fail("initial") }
  assert_true(initial.contains("\"clicks\":0"))
  assert_true(initial.contains("\"lastClick\":null"))
  let passes = layout.layout_pass_count()
  trace.click(126, 62)
  trace.prepare(layout)
  guard trace.submitted(1UL, layout) is Some(first) else { fail("click") }
  assert_true(first.contains("\"clicks\":1"))
  assert_true(first.contains("\"lastClick\":[126,62]"))
  assert_true(first.contains("\"wheels\":0"))
  assert_eq(trace.submitted(1UL, layout), None)
  trace.click(6, 8)
  trace.click(20, 72)
  guard trace.submitted(1UL, layout) is Some(next) else { fail("deferred") }
  assert_true(next.contains("\"clicks\":3"))
  assert_true(next.contains("\"lastClick\":[20,72]"))
  assert_eq(layout.layout_pass_count(), passes)
}

///|
test "X11 pointer leave carrier decodes only impossible signed16 motion range" {
  assert_eq(x11_leave_coordinate(-16777216.0), Some(0.0))
  assert_eq(x11_leave_coordinate(-16777216.0 - 32768.0), Some(-32768.0))
  assert_eq(x11_leave_coordinate(-16777216.0 + 32767.0), Some(32767.0))
  assert_eq(x11_leave_coordinate(-32768.0), None)
  assert_eq(x11_leave_coordinate(32767.0), None)
  assert_eq(x11_leave_coordinate(-16777216.5), None)
  assert_eq(x11_leave_coordinate(-16777216.0 + 32768.0), None)
  assert_eq(x11_leave_coordinate(-16777216.0 - 32769.0), None)
}

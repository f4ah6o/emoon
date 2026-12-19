///|
test "hairline borders take a device pixel in content-box layout" {
  let layout = LiveDomLayout::new(200, 200)
  let html =
    #|<div id="box"></div>
  layout.set_document(
    html,
    css=["div{width:48px;height:48px;border:.5px solid red;border-top-width:0;border-bottom-width:2.6px}"],
  )
  guard layout.ensure_layout().bounding_rect_by_id("box") is Some(box) else { fail("box") }
  assert_eq(box.width, 50.0)
  assert_eq(box.height, 50.0)
}

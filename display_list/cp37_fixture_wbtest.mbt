///|
test "CP37 full X11 notch clamps to the authored 80px remaining extent" {
  let page = LiveDomLayout::new(560, 280)
  let html =
    #|<div id="panel" data-crater-domid="37"><div id="first" class="card"></div><div id="second" class="card"></div><div id="last" class="card"></div></div>
  page.set_document(html, css=[
    "body{margin:0;background:white;color:#203342;font:16px/32px Arial}#panel{position:absolute;left:20px;top:20px;width:280px;height:100px;overflow:auto;scrollbar-width:none;background:#204060}.card{box-sizing:border-box;width:240px;height:80px;border:4px solid rgba(80,160,32,.5);background:#204060}#last{height:20px}",
  ])
  assert_eq(scrolled_box(page, "first").y, 20.0)
  assert_eq(scrolled_box(page, "second").y, 100.0)
  assert_eq(scrolled_box(page, "last").height, 20.0)
  assert_eq(page.committed_scroll(37), Some((280.0, 180.0, 0.0, 0.0)))
  assert_eq(page.wheel(120, 50, 0, 120, discrete=true), Some(37))
  assert_eq(scrolled_box(page, "first").y, -60.0)
  assert_eq(scrolled_box(page, "second").y, 20.0)
  assert_eq(scrolled_box(page, "last").y, 100.0)
  assert_eq(page.committed_scroll(37), Some((280.0, 180.0, 0.0, 80.0)))
  assert_eq(page.wheel(120, 50, 0, -120, discrete=true), Some(37))
  assert_eq(scrolled_box(page, "first").y, 20.0)
  assert_eq(scrolled_box(page, "second").y, 100.0)
  assert_eq(scrolled_box(page, "last").y, 180.0)
  assert_eq(page.committed_scroll(37), Some((280.0, 180.0, 0.0, 0.0)))
  assert_eq(page.scroll_y, 0.0)
}

///|
test "fractional SVG legacy rounded area fallback does not add extra pixels" {
  let data =
    #|data:image/svg+xml,<svg viewBox="0 0 24 24"><rect width="24" height="24" fill="#25456b"/></svg>
  let cache = IconRasterCache::new()
  let cmds = []
  let pool = []
  // CSS area <= 65536, but legacy integer rounding was already larger.
  // The fallback retains that legacy allocation (not an absolute cap).
  cache.emit_svg(data, 0.25, 0.25, 71.5, 916.5, 1, cmds, pool)
  guard cmds is [a] else { fail("missing legacy rounded viewport") }
  assert_eq((a.x, a.y, a.w, a.h), (0.0, 0.0, 72.0, 917.0))
  assert_eq(a.text_len, (72 * 917 * 4).reinterpret_as_uint())
  assert_eq(pool.length(), 72 * 917 * 4)
  let before = cache.images.length()
  cache.emit_svg(data, 1.25, 1.25, 71.5, 916.5, 1, cmds, pool)
  guard cmds is [_, b] else { fail("missing translated legacy viewport") }
  assert_eq((b.x, b.y, b.w, b.h), (1.0, 1.0, 72.0, 917.0))
  assert_eq(b.text_len, a.text_len)
  assert_eq(cache.images.length(), before)
}

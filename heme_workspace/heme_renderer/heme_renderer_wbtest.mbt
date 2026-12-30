///|
test "heme renderer realm evaluates scripts, JSON, measure hook, microtasks, and disposes cleanly" {
  let realm = match create_heme_renderer_realm() {
    Ok(r) => r
    Err(e) => fail(e)
  }
  assert_eq(realm.backend_name, "heme")
  assert_true((realm.eval_script)("globalThis.x = 20 + 22;", "<test>") is Ok(_))
  assert_eq((realm.eval_json)("globalThis.x", "<test>"), Some("42"))
  assert_eq((realm.eval_json)("undefined", "<test>"), None)
  assert_true((realm.install_measure)(fn(req) { "ok:" + req }))
  assert_false((realm.install_measure)(fn(req) { req }))
  assert_eq(
    (realm.eval_json)("__emoonMeasureSnapshot('box')", "<measure>"),
    Some("\"ok:box\""),
  )
  assert_true(
    (realm.eval_script)(
      "globalThis.p = 0; Promise.resolve(7).then(v => { globalThis.p = v; });",
      "<promise>",
    )
      is Ok(_),
  )
  assert_true((realm.drain_microtasks)() is Ok(_))
  assert_eq((realm.eval_json)("globalThis.p", "<promise>"), Some("7"))
  (realm.dispose)()
  assert_true((realm.eval_script)("1", "<after-dispose>") is Err(_))
  assert_eq((realm.eval_json)("1", "<after-dispose>"), None)
}

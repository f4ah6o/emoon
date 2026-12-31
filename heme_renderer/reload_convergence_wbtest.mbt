///|
/// PR 2 Layer 1 (heme standalone) reload convergence tests.
/// Verifies that 1,000 realm create/install_host_function/eval/dispose cycles
/// return all resource counters to baseline and keep script caches bounded.

///|
test "heme standalone 1000 realm create/eval/dispose cycles return resource counters to baseline" {
  let base_live_ctx = live_contexts.val
  let base_created = total_contexts_created.val
  let base_disposed = total_contexts_disposed.val
  let base_handles = live_handles.val
  let base_host_fns = live_host_functions.val
  let script = "let total = 0; for (let i = 0; i < 16; i++) total += i; globalThis.__pr2_val = __pr2Host(String(total));"
  for i = 0; i < 1000; i = i + 1 {
    let realm = match create_heme_renderer_realm() {
      Ok(r) => r
      Err(e) =>
        fail(
          "cycle " +
          i.to_string() +
          ": create_heme_renderer_realm failed: " +
          e,
        )
    }
    assert_true((realm.install_host_function)("__pr2Host", fn(s) { "ok:" + s }))
    match (realm.eval_script)(script, "<pr2-reload>") {
      Ok(_) => ()
      Err(e) => {
        (realm.dispose)()
        fail("cycle " + i.to_string() + ": eval_script failed: " + e)
      }
    }
    assert_eq(
      (realm.eval_json)("globalThis.__pr2_val", "<pr2-check>"),
      Some("\"ok:120\""),
    )
    assert_true((realm.drain_microtasks)() is Ok(_))
    (realm.dispose)()
    // Idempotent second dispose must never underflow counters.
    (realm.dispose)()
  }
  assert_eq(live_contexts.val, base_live_ctx)
  assert_eq(total_contexts_created.val - base_created, 1000)
  assert_eq(total_contexts_disposed.val - base_disposed, 1000)
  assert_eq(live_handles.val, base_handles)
  assert_eq(live_host_functions.val, base_host_fns)
  assert_true(compiled_script_cache.length() <= compiled_script_cache_max_entries)
  assert_true(eval_json_compiled_cache.length() <= eval_json_cache_max_entries)
}

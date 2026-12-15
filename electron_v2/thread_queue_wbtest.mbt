///|
test "CrossThreadQueue posts asynchronously with GPUI wakeup, blocks sync wait, and rejects after close (Spec 2.4)" {
  let q = CrossThreadQueue::new()
  let wake_before = @gpui_rs.wakeup_count()

  assert_true(q.post_to_node("ipc:invoke", "{\"id\":1}") is Ok(_))
  assert_true(q.post_to_ui("window:set-title", "Ready") is Ok(_))
  assert_eq(@gpui_rs.wakeup_count(), wake_before + 1UL)

  let node_msgs = q.drain_for_node()
  assert_eq(node_msgs.length(), 1)
  assert_eq(node_msgs[0].channel, "ipc:invoke")

  let ui_msgs = q.drain_for_ui()
  assert_eq(ui_msgs.length(), 1)
  assert_eq(ui_msgs[0].payload, "Ready")

  // Mutual sync wait between UI and Node threads is forbidden
  assert_true(
    forbid_mutual_sync_wait(
      ThreadRole::UiMainThread,
      ThreadRole::NodeWorkerThread,
    )
    is Err(_),
  )
  assert_true(
    forbid_mutual_sync_wait(
      ThreadRole::NodeWorkerThread,
      ThreadRole::UiMainThread,
    )
    is Err(_),
  )

  // Closing queue during ordered shutdown rejects new requests
  q.close()
  assert_true(q.post_to_node("late", "{}") is Err(_))
  assert_true(q.post_to_ui("late", "{}") is Err(_))
}

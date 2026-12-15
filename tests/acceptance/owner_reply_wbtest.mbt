///|
test "owner retains independent replies after the borrowed wait" {
  let env : NodeEnv = { raw: 42UL }
  let windows = []
  let replies : Array[InvokeReply] = []
  let status = env.wait_dispatch_replies(
    s => {
      windows.push(s)
      -8
    },
    reply => replies.push(reply),
  )
  assert_eq(status, 99)
  assert_eq(windows, ["a", "z"])
  assert_eq(replies.length(), 2)
  let first = replies[0]
  assert_eq(first.window, 7)
  assert_eq(first.document, 0xffffffffffffffffUL)
  assert_eq(first.request, 0x100000002UL)
  assert_true(first.success)
  assert_eq(first.bytes, b"a\x00b")
  let second = replies[1]
  assert_eq(second.window, 8)
  assert_eq(second.document, 4UL)
  assert_eq(second.request, 5UL)
  assert_false(second.success)
  assert_eq(second.bytes, b"")
}

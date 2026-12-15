///|
test "ApiTraceRecorder tracks event order, unsupported APIs, and redacts secrets (Spec Section 4)" {
  let rec = ApiTraceRecorder::new()
  let e1 = rec.record("electron", "app.whenReady", "lib/main.js:12", true, "args=[]")
  let e2 = rec.record(
    "electron",
    "session.cookies.set",
    "lib/main.js:88",
    true,
    "dsh-desktop-session=top-secret-token",
  )
  let e3 = rec.record(
    "electron",
    "sharedTexture.importSharedTexture",
    "lib/main.js:140",
    false,
    "handle=1",
  )

  assert_eq(rec.len(), 3)
  assert_eq(rec.unsupported_count(), 1)
  assert_eq(e1.seq, 1)
  assert_eq(e1.safe_summary, "args=[]")
  assert_eq(e2.seq, 2)
  assert_eq(e2.safe_summary, "[REDACTED]")
  assert_true(!e2.safe_summary.contains("top-secret"))
  assert_eq(e3.seq, 3)
  assert_true(!e3.supported)
}

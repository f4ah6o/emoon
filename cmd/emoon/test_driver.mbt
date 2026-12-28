///|
#borrow(payload)
extern "C" fn test_reply(payload : Bytes, len : Int) -> Int = "emoon_node_test_reply"

///|
/// Only reachable via the unpackaged --test-driver hook. A driver can poll
/// for a pending promise on a later turn, never block the owner on Main IPC.
fn dispatch_test_eval(
  rt : @electron_v2.ElectronV2Runtime,
  n : Double,
  source : String,
) -> Int {
  if n < 1.0 || n > 2147483647.0 || n != n.to_int().to_double() ||
    @utf8.encode(source).length() > 1048576 {
    return -1
  }
  let id = n.to_int().to_uint64()
  guard rt.windows.get(id) is Some(win) && win.document_started else { return -2 }
  guard win.renderer_ctx.eval_json(source, "<test-driver>") is Some(reply) else {
    return -3
  }
  guard win.isolate.perform_microtask_checkpoint() is Ok(_) else { return -4 }
  if win.renderer_ctx.eval_json("__emoonNeedsLayout()", "<test-layout>") == Some("true") {
    guard sync_renderer_dom(rt, id) else { return -5 }
  }
  let bytes = @utf8.encode(reply)
  test_reply(bytes, bytes.length())
}

///|
/// Read the live native hit tree. Coordinates are viewport pixels and the
/// returned key is resolved back to a node in this document only.
fn dispatch_test_hit(
  rt : @electron_v2.ElectronV2Runtime,
  n : Double,
  x : Double,
  y : Double,
) -> Int {
  if n < 1.0 || n > 2147483647.0 || n != n.to_int().to_double() {
    return -1
  }
  let id = n.to_int().to_uint64()
  guard rt.windows.get(id) is Some(win) && win.document_started else { return -2 }
  let result : Json = match rt.window_hit_test_id(id, x, y) {
    Ok(Some(key)) => Json::string(key)
    Ok(None) => Json::null()
    Err(_) => return -3
  }
  let bytes = @utf8.encode(result.stringify())
  test_reply(bytes, bytes.length())
}

#include "window_handler.h"

typedef int32_t (*DeliverReply)(void*, int32_t, uint64_t, uint64_t, int32_t,
                                moonbit_bytes_t);

typedef struct {
  WindowHandler window;  // First member: dispatch_window receives the same context.
  void* recipient;
  DeliverReply deliver;
} OwnerHandlers;

static void dispatch_reply(void* context, int32_t window, uint64_t document,
                           uint64_t request, int32_t success, EmoonSlice payload) {
  OwnerHandlers* h = context;
  // The worker applies the narrower ordinary IPC limit before dispatch.
  if (payload.len > 12 * 1024 * 1024 || (payload.len && !payload.ptr)) return;
  moonbit_bytes_t bytes = moonbit_make_bytes((int32_t)payload.len, 0);
  if (payload.len) memcpy(bytes, payload.ptr, payload.len);
  // The wait borrows the closure. Each MoonBit call consumes its own reference.
  moonbit_incref(h->recipient);
  h->deliver(h->recipient, window, document, request, success, bytes);
}

int32_t emoon_ffi_wait_dispatch_replies(
    uint64_t env, void* handler, int32_t (*invoke)(void*, moonbit_bytes_t),
    void* recipient, DeliverReply deliver) {
  OwnerHandlers h = {{handler, invoke}, recipient, deliver};
  EmoonResult r = emoon_node_env_wait_dispatch_replies(
      env, dispatch_window, dispatch_reply, &h);
  emoon_buf_free(r.error);
  return r.status;
}

#pragma once
#include <moonbit.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include "emoon_node_shim.h"

typedef struct {
  void* handler;
  int32_t (*invoke)(void*, moonbit_bytes_t);
} WindowHandler;

static int32_t dispatch_window(void* context, EmoonSlice request) {
  WindowHandler* h = context;
  if (request.len > INT32_MAX) return 0;
  moonbit_bytes_t bytes = moonbit_make_bytes((int32_t)request.len, 0);
  memcpy(bytes, request.ptr, request.len);
  moonbit_incref(h->handler);
  return h->invoke(h->handler, bytes);
}

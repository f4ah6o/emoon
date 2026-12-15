#include <moonbit.h>
#include <stdint.h>
#include <string.h>
#include "emoon_node_shim.h"

int32_t emoon_ffi_should_run_as_node(void) {
  return emoon_should_run_as_node();
}

int32_t emoon_ffi_platform_init(int32_t threads) {
  EmoonResult r = emoon_node_platform_init(threads);
  emoon_buf_free(r.error);
  return r.status;
}

int32_t emoon_ffi_platform_shutdown(void) {
  EmoonResult r = emoon_node_platform_shutdown();
  emoon_buf_free(r.error);
  return r.status;
}

uint64_t emoon_ffi_isolate_create(void) {
  EmoonResult r = emoon_v8_isolate_create();
  emoon_buf_free(r.error);
  return r.status == EMOON_OK ? r.handle : 0;
}

int32_t emoon_ffi_isolate_destroy(uint64_t iso) {
  EmoonResult r = emoon_v8_isolate_destroy(iso);
  emoon_buf_free(r.error);
  return r.status;
}

uint64_t emoon_ffi_context_create(uint64_t iso, int32_t kind) {
  EmoonResult r = emoon_v8_context_create(iso, kind, NULL, NULL);
  emoon_buf_free(r.error);
  return r.status == EMOON_OK ? r.handle : 0;
}

int32_t emoon_ffi_context_revoke_handles(uint64_t ctx) {
  EmoonResult r = emoon_v8_context_revoke_handles(ctx);
  emoon_buf_free(r.error);
  return r.status;
}

int32_t emoon_ffi_context_destroy(uint64_t ctx) {
  EmoonResult r = emoon_v8_context_destroy(ctx);
  emoon_buf_free(r.error);
  return r.status;
}

int32_t emoon_ffi_perform_microtask_checkpoint(uint64_t iso) {
  EmoonResult r = emoon_v8_perform_microtask_checkpoint(iso);
  emoon_buf_free(r.error);
  return r.status;
}

int32_t emoon_ffi_context_bridge_expose(
    uint64_t preload_ctx,
    uint64_t renderer_ctx,
    moonbit_bytes_t api_key,
    int32_t api_key_len,
    moonbit_bytes_t desc_json,
    int32_t desc_json_len) {
  EmoonSlice k = {(const uint8_t*)api_key, (size_t)api_key_len};
  EmoonSlice d = {(const uint8_t*)desc_json, (size_t)desc_json_len};
  EmoonResult r = emoon_v8_context_bridge_expose(preload_ctx, renderer_ctx, k, d);
  emoon_buf_free(r.error);
  return r.status;
}

moonbit_bytes_t emoon_ffi_shim_version(void) {
  EmoonSlice s = emoon_node_shim_version();
  moonbit_bytes_t out = moonbit_make_bytes((int32_t)s.len, 0);
  if (s.len > 0 && s.ptr != NULL) {
    memcpy(out, s.ptr, s.len);
  }
  return out;
}

int32_t emoon_ffi_eval_script(
    uint64_t ctx,
    moonbit_bytes_t source,
    int32_t source_len,
    moonbit_bytes_t filename,
    int32_t filename_len) {
  EmoonSlice s = {(const uint8_t*)source, (size_t)source_len};
  EmoonSlice f = {(const uint8_t*)filename, (size_t)filename_len};
  EmoonOwnedBuf out = {NULL, 0};
  EmoonResult r = emoon_v8_eval_script(ctx, s, f, &out);
  emoon_buf_free(out);
  emoon_buf_free(r.error);
  return r.status;
}

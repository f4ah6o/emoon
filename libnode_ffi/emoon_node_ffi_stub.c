#include <moonbit.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include "emoon_node_shim.h"

int32_t emoon_ffi_should_run_as_node(void) {
  return emoon_should_run_as_node();
}

int32_t emoon_ffi_run_as_node_cli(
    moonbit_bytes_t packed_argv,
    int32_t packed_len,
    int32_t argc) {
  if (argc <= 0 || packed_argv == NULL || packed_len <= 0) {
    return 1;
  }
  char* copy = (char*)malloc((size_t)packed_len + 1);
  if (!copy) return 1;
  memcpy(copy, packed_argv, (size_t)packed_len);
  copy[packed_len] = '\0';

  char** argv = (char**)calloc((size_t)argc + 1, sizeof(char*));
  if (!argv) {
    free(copy);
    return 1;
  }
  int32_t idx = 0;
  char* cur = copy;
  char* end = copy + packed_len;
  while (idx < argc && cur <= end) {
    argv[idx++] = cur;
    char* nul = (char*)memchr(cur, '\0', (size_t)(end - cur));
    if (!nul) break;
    cur = nul + 1;
  }
  int32_t rc = emoon_run_as_node_cli(idx, argv);
  free(argv);
  free(copy);
  return rc;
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

uint64_t emoon_ffi_node_env_start(
    moonbit_bytes_t exec_path,
    int32_t exec_path_len,
    moonbit_bytes_t entry,
    int32_t entry_len,
    moonbit_bytes_t user_data,
    int32_t user_data_len,
    moonbit_bytes_t bootstrap,
    int32_t bootstrap_len) {
  EmoonNodeEnvConfig cfg;
  memset(&cfg, 0, sizeof(cfg));
  cfg.exec_path.ptr = (const uint8_t*)exec_path;
  cfg.exec_path.len = (size_t)exec_path_len;
  cfg.entry_specifier.ptr = (const uint8_t*)entry;
  cfg.entry_specifier.len = (size_t)entry_len;
  cfg.user_data_dir.ptr = (const uint8_t*)user_data;
  cfg.user_data_dir.len = (size_t)user_data_len;
  cfg.bootstrap = (EmoonSlice){(const uint8_t*)bootstrap, (size_t)bootstrap_len};
  EmoonResult r = emoon_node_env_start(&cfg);
  emoon_buf_free(r.error);
  return r.status == EMOON_OK ? r.handle : 0;
}

int32_t emoon_ffi_node_env_shutdown(uint64_t env) {
  EmoonResult r = emoon_node_env_shutdown(env);
  emoon_buf_free(r.error);
  return r.status;
}

int32_t emoon_ffi_node_env_wait(uint64_t env) {
  EmoonResult r = emoon_node_env_wait(env);
  emoon_buf_free(r.error);
  return r.status;
}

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

int32_t emoon_ffi_wait_dispatch(uint64_t env, void* handler,
                                int32_t (*invoke)(void*, moonbit_bytes_t)) {
  WindowHandler h = {handler, invoke};
  EmoonResult r = emoon_node_env_wait_dispatch(env, dispatch_window, &h);
  emoon_buf_free(r.error);
  return r.status;
}

// Empty bytes signal failure or an absent JSON result.
moonbit_bytes_t emoon_ffi_eval_json(uint64_t ctx, moonbit_bytes_t source,
                                   int32_t len, moonbit_bytes_t name, int32_t n) {
  EmoonOwnedBuf out = {NULL, 0};
  EmoonResult r = emoon_v8_eval_script(ctx, (EmoonSlice){source, (size_t)len},
                                      (EmoonSlice){name, (size_t)n}, &out);
  int32_t size = r.status == 0 && out.len <= INT32_MAX ? (int32_t)out.len : 0;
  moonbit_bytes_t result = moonbit_make_bytes(size, 0);
  if (size) memcpy(result, out.ptr, size);
  emoon_buf_free(out);
  emoon_buf_free(r.error);
  return result;
}

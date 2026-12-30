#define _XOPEN_SOURCE 700
#include "window_handler.h"
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

void emoon_ffi_sleep_ms(int32_t ms) {
  if (ms <= 0) return;
  struct timespec ts;
  ts.tv_sec = ms / 1000;
  ts.tv_nsec = (long)(ms % 1000) * 1000000L;
  nanosleep(&ts, NULL);
}

uint64_t emoon_ffi_now_ms(void) {
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) return 0;
  return (uint64_t)ts.tv_sec * 1000ULL + (uint64_t)(ts.tv_nsec / 1000000L);
}

moonbit_bytes_t emoon_ffi_random_hex_16(void) {
  uint8_t raw[16];
  FILE* f = fopen("/dev/urandom", "rb");
  if (!f) return moonbit_make_bytes(0, 0);
  size_t got = fread(raw, 1, sizeof(raw), f);
  fclose(f);
  if (got != sizeof(raw)) return moonbit_make_bytes(0, 0);
  static const char hex[] = "0123456789abcdef";
  moonbit_bytes_t out = moonbit_make_bytes(32, 0);
  for (size_t i = 0; i < sizeof(raw); i++) {
    out[i * 2] = (uint8_t)hex[(raw[i] >> 4) & 0x0f];
    out[i * 2 + 1] = (uint8_t)hex[raw[i] & 0x0f];
  }
  return out;
}

moonbit_bytes_t emoon_ffi_real_path(moonbit_bytes_t path, int32_t len) {
  if (path == NULL || len <= 0) return moonbit_make_bytes(0, 0);
  char* copy = (char*)malloc((size_t)len + 1);
  if (!copy) return moonbit_make_bytes(0, 0);
  memcpy(copy, path, (size_t)len);
  copy[len] = '\0';
  char resolved[4096];
  const char* ok = realpath(copy, resolved);
  free(copy);
  if (!ok) return moonbit_make_bytes(0, 0);
  size_t n = strlen(resolved);
  if (n > INT32_MAX) return moonbit_make_bytes(0, 0);
  moonbit_bytes_t out = moonbit_make_bytes((int32_t)n, 0);
  if (n > 0) memcpy(out, resolved, n);
  return out;
}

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
  if (r.status != 0 && r.error.ptr != NULL && r.error.len > 0) {
    const char* diag = getenv("EMOON_RENDERER_DIAGNOSTICS");
    if (diag != NULL && diag[0] == '1') {
      fprintf(stderr, "emoon: v8_eval_script error (%.*s): %.*s\n",
              filename_len, (const char*)filename,
              (int)r.error.len, (const char*)r.error.ptr);
    }
  }
  emoon_buf_free(out);
  emoon_buf_free(r.error);
  return r.status;
}

int32_t emoon_ffi_eval_module(
    uint64_t ctx,
    moonbit_bytes_t source,
    int32_t source_len,
    moonbit_bytes_t specifier,
    int32_t specifier_len) {
  EmoonSlice s = {(const uint8_t*)source, (size_t)source_len};
  EmoonSlice f = {(const uint8_t*)specifier, (size_t)specifier_len};
  EmoonOwnedBuf out = {NULL, 0};
  EmoonResult r = emoon_v8_eval_module(ctx, s, f, &out);
  if (r.status != 0 && r.error.ptr != NULL && r.error.len > 0) {
    const char* diag = getenv("EMOON_RENDERER_DIAGNOSTICS");
    if (diag != NULL && diag[0] == '1') {
      fprintf(stderr, "emoon: v8_eval_module error (%.*s): %.*s\n",
              specifier_len, (const char*)specifier,
              (int)r.error.len, (const char*)r.error.ptr);
    }
  }
  emoon_buf_free(out);
  emoon_buf_free(r.error);
  return r.status;
}

int32_t emoon_ffi_module_register(
    uint64_t ctx,
    moonbit_bytes_t parent,
    int32_t parent_len,
    moonbit_bytes_t specifier,
    int32_t specifier_len,
    moonbit_bytes_t url,
    int32_t url_len,
    moonbit_bytes_t source,
    int32_t source_len) {
  EmoonSlice p = {(const uint8_t*)parent, (size_t)parent_len};
  EmoonSlice s = {(const uint8_t*)specifier, (size_t)specifier_len};
  EmoonSlice u = {(const uint8_t*)url, (size_t)url_len};
  EmoonSlice body = {(const uint8_t*)source, (size_t)source_len};
  EmoonResult r = emoon_node_module_register(ctx, p, s, u, body);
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

int32_t emoon_ffi_wait_dispatch(uint64_t env, void* handler,
                                int32_t (*invoke)(void*, moonbit_bytes_t)) {
  WindowHandler h = {handler, invoke};
  EmoonResult r = emoon_node_env_wait_dispatch(env, dispatch_window, &h);
  emoon_buf_free(r.error);
  return r.status;
}

typedef struct {
  WindowHandler window;
  void* pump;
  int32_t (*pump_invoke)(void*, moonbit_bytes_t);
} PumpHandler;

static void run_owner_pump(void* context) {
  PumpHandler* h = context;
  moonbit_bytes_t empty = moonbit_make_bytes(0, 0);
  moonbit_incref(h->pump);
  (void)h->pump_invoke(h->pump, empty);
}

int32_t emoon_ffi_wait_dispatch_pump(
    uint64_t env, void* handler, int32_t (*invoke)(void*, moonbit_bytes_t),
    void* pump, int32_t (*pump_invoke)(void*, moonbit_bytes_t)) {
  PumpHandler h = {{handler, invoke}, pump, pump_invoke};
  EmoonResult r =
      emoon_node_env_wait_dispatch_pump(env, dispatch_window, run_owner_pump, &h);
  emoon_buf_free(r.error);
  return r.status;
}

typedef int32_t (*DeliverReplyPump)(void*, int32_t, uint64_t, uint64_t, int32_t,
                                    moonbit_bytes_t);

typedef struct {
  WindowHandler window;
  void* pump;
  int32_t (*pump_invoke)(void*, moonbit_bytes_t);
  void* recipient;
  DeliverReplyPump deliver;
} PumpReplyHandler;

static void run_owner_pump_replies(void* context) {
  PumpReplyHandler* h = context;
  moonbit_bytes_t empty = moonbit_make_bytes(0, 0);
  moonbit_incref(h->pump);
  (void)h->pump_invoke(h->pump, empty);
}

static void dispatch_owner_reply(void* context, int32_t window,
                                 uint64_t document, uint64_t request,
                                 int32_t success, EmoonSlice payload) {
  PumpReplyHandler* h = context;
  // The worker applies the narrower ordinary IPC limit before dispatch.
  if (payload.len > 12 * 1024 * 1024 || (payload.len && !payload.ptr)) return;
  moonbit_bytes_t bytes = moonbit_make_bytes((int32_t)payload.len, 0);
  if (payload.len) memcpy(bytes, payload.ptr, payload.len);
  moonbit_incref(h->recipient);
  h->deliver(h->recipient, window, document, request, success, bytes);
}

int32_t emoon_ffi_wait_dispatch_pump_replies(
    uint64_t env, void* handler, int32_t (*invoke)(void*, moonbit_bytes_t),
    void* recipient, DeliverReplyPump deliver, void* pump,
    int32_t (*pump_invoke)(void*, moonbit_bytes_t)) {
  PumpReplyHandler h = {{handler, invoke}, pump, pump_invoke, recipient, deliver};
  EmoonResult r = emoon_node_env_wait_dispatch_pump_replies(
      env, dispatch_window, dispatch_owner_reply, run_owner_pump_replies, &h);
  emoon_buf_free(r.error);
  return r.status;
}

typedef int32_t (*DeliverNotifyPump)(void*, int32_t, uint64_t, uint64_t,
                                     moonbit_bytes_t, moonbit_bytes_t);

typedef struct {
  PumpReplyHandler reply;
  void* notifier;
  DeliverNotifyPump notify;
} NotifyPumpHandler;

static void dispatch_owner_notification(void* context, int32_t window,
                                        uint64_t document, uint64_t send_id,
                                        EmoonSlice channel, EmoonSlice args) {
  NotifyPumpHandler* h = context;
  if (channel.len > 3 * 256 || args.len > 3 * 65536 ||
      (channel.len && !channel.ptr) || (args.len && !args.ptr))
    return;
  moonbit_bytes_t c = moonbit_make_bytes((int32_t)channel.len, 0);
  moonbit_bytes_t a = moonbit_make_bytes((int32_t)args.len, 0);
  if (channel.len) memcpy(c, channel.ptr, channel.len);
  if (args.len) memcpy(a, args.ptr, args.len);
  moonbit_incref(h->notifier);
  (void)h->notify(h->notifier, window, document, send_id, c, a);
}

static void run_owner_pump_notify(void* context) {
  NotifyPumpHandler* h = context;
  moonbit_bytes_t empty = moonbit_make_bytes(0, 0);
  moonbit_incref(h->reply.pump);
  (void)h->reply.pump_invoke(h->reply.pump, empty);
}

int32_t emoon_ffi_wait_dispatch_notify(
    uint64_t env, void* handler, int32_t (*invoke)(void*, moonbit_bytes_t),
    void* recipient, DeliverReplyPump deliver, void* notifier,
    DeliverNotifyPump notify, void* pump,
    int32_t (*pump_invoke)(void*, moonbit_bytes_t)) {
  NotifyPumpHandler h = {{{handler, invoke}, pump, pump_invoke, recipient, deliver},
                         notifier, notify};
  EmoonResult r = emoon_node_env_wait_dispatch_notify(
      env, dispatch_window, dispatch_owner_reply, dispatch_owner_notification,
      run_owner_pump_notify, &h);
  emoon_buf_free(r.error);
  return r.status;
}

uint64_t emoon_ffi_current_document(void) {
  return emoon_node_current_document();
}

uint64_t emoon_ffi_stage_invoke(uint64_t document,
                                moonbit_bytes_t channel, int32_t channel_len,
                                moonbit_bytes_t args, int32_t args_len) {
  EmoonSlice c = {(const uint8_t*)channel, (size_t)channel_len};
  EmoonSlice a = {(const uint8_t*)args, (size_t)args_len};
  return emoon_node_stage_invoke(document, c, a);
}

uint64_t emoon_ffi_stage_live_invoke(int32_t window, uint64_t document,
                                     moonbit_bytes_t channel,
                                     int32_t channel_len,
                                     moonbit_bytes_t args, int32_t args_len) {
  EmoonSlice c = {(const uint8_t*)channel, (size_t)channel_len};
  EmoonSlice a = {(const uint8_t*)args, (size_t)args_len};
  return emoon_node_stage_live_invoke(window, document, c, a);
}

int32_t emoon_ffi_post_window_close(uint64_t id) {
  return emoon_node_post_window_close(id);
}

int32_t emoon_ffi_post_menu_quit(uint64_t id) {
  return emoon_node_post_menu_quit(id);
}

typedef struct {
  void* handler;
  moonbit_bytes_t (*invoke)(void*, moonbit_bytes_t);
} LayoutHandler;

static void release_layout(void* data) {
  LayoutHandler* h = data;
  moonbit_decref(h->handler);
  free(h);
}

static size_t measure_layout(void* data, EmoonSlice input, char* out, size_t cap) {
  LayoutHandler* h = data;
  if (input.len > INT32_MAX) return 0;
  moonbit_bytes_t bytes = moonbit_make_bytes((int32_t)input.len, 0);
  memcpy(bytes, input.ptr, input.len);
  moonbit_incref(h->handler);
  moonbit_bytes_t result = h->invoke(h->handler, bytes);
  size_t len = Moonbit_array_length(result);
  if (len <= cap) memcpy(out, result, len);
  moonbit_decref(result);
  return len <= cap ? len : 0;
}

int32_t emoon_ffi_install_measure(uint64_t ctx, void* handler,
    moonbit_bytes_t (*invoke)(void*, moonbit_bytes_t)) {
  LayoutHandler* h = malloc(sizeof(*h));
  if (!h) return -1;
  moonbit_incref(handler);
  *h = (LayoutHandler){handler, invoke};
  return emoon_v8_install_measure(ctx, h, measure_layout, release_layout);
}

int32_t emoon_ffi_install_send_sync(uint64_t ctx, int32_t window_id) {
  return emoon_v8_install_send_sync(ctx, window_id);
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

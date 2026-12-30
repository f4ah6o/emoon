#define _XOPEN_SOURCE 700
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "moonbit.h"

/*
 * Standalone Pure MoonBit `f4ah6o/heme` FFI stub (E3).
 * Links ZERO libnode, ZERO V8, ZERO QuickJS, and ZERO external JS engine.
 * Provides only POSIX OS utilities (realpath, /dev/urandom, nanosleep,
 * CLOCK_MONOTONIC) and fail-closed stubs for legacy libnode/V8 FFI symbols.
 */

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
  const char* v = getenv("ELECTRON_RUN_AS_NODE");
  return (v != NULL && strcmp(v, "1") == 0) ? 1 : 0;
}

int32_t emoon_ffi_run_as_node_cli(
    moonbit_bytes_t packed_argv, int32_t packed_len, int32_t argc) {
  (void)packed_argv; (void)packed_len; (void)argc;
  return 1;
}

int32_t emoon_ffi_platform_init(int32_t threads) { (void)threads; return 0; }
int32_t emoon_ffi_platform_shutdown(void) { return 0; }

uint64_t emoon_ffi_isolate_create(void) { return 0; }
int32_t emoon_ffi_isolate_destroy(uint64_t iso) { (void)iso; return -1; }
uint64_t emoon_ffi_context_create(uint64_t iso, int32_t kind) {
  (void)iso; (void)kind; return 0;
}
int32_t emoon_ffi_context_revoke_handles(uint64_t ctx) { (void)ctx; return -1; }
int32_t emoon_ffi_context_destroy(uint64_t ctx) { (void)ctx; return -1; }
int32_t emoon_ffi_perform_microtask_checkpoint(uint64_t iso) { (void)iso; return -1; }
int32_t emoon_ffi_context_bridge_expose(
    uint64_t preload_ctx, uint64_t renderer_ctx,
    moonbit_bytes_t api_key, int32_t api_key_len,
    moonbit_bytes_t desc_json, int32_t desc_json_len) {
  (void)preload_ctx; (void)renderer_ctx; (void)api_key;
  (void)api_key_len; (void)desc_json; (void)desc_json_len;
  return -1;
}

moonbit_bytes_t emoon_ffi_shim_version(void) {
  static const char ver[] = "heme-standalone:no-libnode";
  size_t n = sizeof(ver) - 1;
  moonbit_bytes_t out = moonbit_make_bytes((int32_t)n, 0);
  memcpy(out, ver, n);
  return out;
}

int32_t emoon_ffi_eval_script(
    uint64_t ctx, moonbit_bytes_t source, int32_t source_len,
    moonbit_bytes_t filename, int32_t filename_len) {
  (void)ctx; (void)source; (void)source_len; (void)filename; (void)filename_len;
  return -1;
}

int32_t emoon_ffi_eval_module(
    uint64_t ctx, moonbit_bytes_t source, int32_t source_len,
    moonbit_bytes_t specifier, int32_t specifier_len) {
  (void)ctx; (void)source; (void)source_len; (void)specifier; (void)specifier_len;
  return -1;
}

int32_t emoon_ffi_module_register(
    uint64_t ctx, moonbit_bytes_t parent, int32_t parent_len,
    moonbit_bytes_t specifier, int32_t specifier_len,
    moonbit_bytes_t url, int32_t url_len,
    moonbit_bytes_t source, int32_t source_len) {
  (void)ctx; (void)parent; (void)parent_len; (void)specifier; (void)specifier_len;
  (void)url; (void)url_len; (void)source; (void)source_len;
  return -1;
}

uint64_t emoon_ffi_node_env_start(
    moonbit_bytes_t exec_path, int32_t exec_path_len,
    moonbit_bytes_t entry, int32_t entry_len,
    moonbit_bytes_t user_data, int32_t user_data_len,
    moonbit_bytes_t bootstrap, int32_t bootstrap_len) {
  (void)exec_path; (void)exec_path_len; (void)entry; (void)entry_len;
  (void)user_data; (void)user_data_len; (void)bootstrap; (void)bootstrap_len;
  return 0;
}

int32_t emoon_ffi_node_env_shutdown(uint64_t env) { (void)env; return -1; }
int32_t emoon_ffi_node_env_wait(uint64_t env) { (void)env; return -1; }

int32_t emoon_ffi_wait_dispatch(
    uint64_t env, void* handler, int32_t (*invoke)(void*, moonbit_bytes_t)) {
  (void)env; (void)handler; (void)invoke; return -1;
}

int32_t emoon_ffi_wait_dispatch_pump(
    uint64_t env, void* handler, int32_t (*invoke)(void*, moonbit_bytes_t),
    void* pump, int32_t (*pump_invoke)(void*, moonbit_bytes_t)) {
  (void)env; (void)handler; (void)invoke; (void)pump; (void)pump_invoke; return -1;
}

int32_t emoon_ffi_wait_dispatch_replies(
    uint64_t env, void* handler, int32_t (*invoke)(void*, moonbit_bytes_t),
    void* recipient,
    int32_t (*deliver)(void*, int32_t, uint64_t, uint64_t, int32_t, moonbit_bytes_t)) {
  (void)env; (void)handler; (void)invoke; (void)recipient; (void)deliver; return -1;
}

int32_t emoon_ffi_wait_dispatch_pump_replies(
    uint64_t env, void* handler, int32_t (*invoke)(void*, moonbit_bytes_t),
    void* recipient,
    int32_t (*deliver)(void*, int32_t, uint64_t, uint64_t, int32_t, moonbit_bytes_t),
    void* pump, int32_t (*pump_invoke)(void*, moonbit_bytes_t)) {
  (void)env; (void)handler; (void)invoke; (void)recipient; (void)deliver;
  (void)pump; (void)pump_invoke; return -1;
}

int32_t emoon_ffi_wait_dispatch_notify(
    uint64_t env, void* handler, int32_t (*invoke)(void*, moonbit_bytes_t),
    void* recipient,
    int32_t (*deliver)(void*, int32_t, uint64_t, uint64_t, int32_t, moonbit_bytes_t),
    void* notifier,
    int32_t (*notify)(void*, int32_t, uint64_t, uint64_t, moonbit_bytes_t, moonbit_bytes_t),
    void* pump, int32_t (*pump_invoke)(void*, moonbit_bytes_t)) {
  (void)env; (void)handler; (void)invoke; (void)recipient; (void)deliver;
  (void)notifier; (void)notify; (void)pump; (void)pump_invoke; return -1;
}

uint64_t emoon_ffi_current_document(void) { return 0; }
uint64_t emoon_ffi_stage_invoke(
    uint64_t document, moonbit_bytes_t channel, int32_t channel_len,
    moonbit_bytes_t args, int32_t args_len) {
  (void)document; (void)channel; (void)channel_len; (void)args; (void)args_len;
  return 0;
}
uint64_t emoon_ffi_stage_live_invoke(
    int32_t window, uint64_t document, moonbit_bytes_t channel, int32_t channel_len,
    moonbit_bytes_t args, int32_t args_len) {
  (void)window; (void)document; (void)channel; (void)channel_len; (void)args; (void)args_len;
  return 0;
}
int32_t emoon_ffi_post_window_close(uint64_t id) { (void)id; return 0; }
int32_t emoon_ffi_post_menu_quit(uint64_t id) { (void)id; return 0; }

int32_t emoon_ffi_install_measure(
    uint64_t ctx, void* handler,
    moonbit_bytes_t (*invoke)(void*, moonbit_bytes_t)) {
  (void)ctx; (void)handler; (void)invoke; return -1;
}

int32_t emoon_ffi_install_send_sync(uint64_t ctx, int32_t window_id) {
  (void)ctx; (void)window_id; return -1;
}

moonbit_bytes_t emoon_ffi_eval_json(
    uint64_t ctx, moonbit_bytes_t source, int32_t len,
    moonbit_bytes_t name, int32_t n) {
  (void)ctx; (void)source; (void)len; (void)name; (void)n;
  return moonbit_make_bytes(0, 0);
}

int32_t emoon_v8_install_module_root(uint64_t ctx, moonbit_bytes_t root, int32_t length) {
  (void)ctx; (void)root; (void)length; return -1;
}

int32_t emoon_node_test_reply(moonbit_bytes_t data, int32_t len) {
  (void)data; (void)len; return -1;
}

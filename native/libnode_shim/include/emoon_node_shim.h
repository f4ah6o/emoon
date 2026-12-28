#ifndef EMOON_NODE_SHIM_H
#define EMOON_NODE_SHIM_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Error codes returned across the C ABI boundary.
 * Exceptions (C++ or JS) are NEVER allowed to propagate across ABI.
 */
typedef enum EmoonStatus {
  EMOON_OK = 0,
  EMOON_ERR_INVALID_ARG = 1,
  EMOON_ERR_NOT_INITIALIZED = 2,
  EMOON_ERR_ALREADY_INITIALIZED = 3,
  EMOON_ERR_JS_EXCEPTION = 4,
  EMOON_ERR_MODULE_NOT_FOUND = 5,
  EMOON_ERR_HANDLE_REVOKED = 6,
  EMOON_ERR_SHUTDOWN_IN_PROGRESS = 7,
  EMOON_ERR_INTERNAL = 99
} EmoonStatus;

typedef struct EmoonSlice {
  const uint8_t* ptr;
  size_t len;
} EmoonSlice;

typedef struct EmoonOwnedBuf {
  uint8_t* ptr;
  size_t len;
} EmoonOwnedBuf;

typedef struct EmoonResult {
  int32_t status;      /* EmoonStatus */
  uint64_t handle;     /* Opaque handle or 0 on error */
  EmoonOwnedBuf error; /* Non-empty UTF-8 diagnostic on error; free with emoon_buf_free */
} EmoonResult;

typedef uint64_t EmoonNodeEnvHandle;
typedef uint64_t EmoonV8IsolateHandle;
typedef uint64_t EmoonV8ContextHandle;
typedef uint64_t EmoonJsValueHandle;

typedef enum EmoonContextKind {
  EMOON_CTX_PRELOAD = 1,
  EMOON_CTX_RENDERER = 2
} EmoonContextKind;

/** Free an owned buffer allocated by the shim. */
void emoon_buf_free(EmoonOwnedBuf buf);

/**
 * Check whether ELECTRON_RUN_AS_NODE is set in the process environment.
 * Must be checked BEFORE any GUI / GPUI initialization.
 */
int32_t emoon_should_run_as_node(void);

/**
 * Run embedded libnode in Node CLI mode (for Host child process).
 * Preserves argc/argv (including empty strings and --expose-internals),
 * stdio (including IPC fd), environment, and process exit code.
 */
int32_t emoon_run_as_node_cli(int argc, char** argv);

/**
 * Initialize the single shared V8/Node platform for the entire process.
 * Must be called once before creating any Node Environment or Window V8 Isolate.
 */
EmoonResult emoon_node_platform_init(int32_t thread_pool_size);

/** Shut down the shared V8/Node platform after all environments & isolates are destroyed. */
EmoonResult emoon_node_platform_shutdown(void);

/**
 * Host callback invoked when Main JS calls into the virtual 'electron' module
 * or reads from the read-only VFS.
 * Returns 0 on success (writing response JSON/bytes into out_buf), non-zero on error.
 */
typedef int32_t (*EmoonHostCallFn)(
    void* user_data,
    const uint8_t* target_ptr,
    size_t target_len,
    const uint8_t* payload_ptr,
    size_t payload_len,
    EmoonOwnedBuf* out_buf);

typedef void (*EmoonWakeupFn)(void* user_data);

typedef struct EmoonNodeEnvConfig {
  EmoonSlice exec_path;
  EmoonSlice entry_specifier; /* e.g. "lib/main.js" */
  EmoonSlice user_data_dir;
  EmoonHostCallFn electron_dispatch;
  EmoonHostCallFn vfs_read;
  EmoonWakeupFn ui_wakeup;
  void* user_data;
  EmoonSlice bootstrap; /* trusted loader and serialized embedded sources, copied at start */
} EmoonNodeEnvConfig;

/**
 * Spawn the Main Node Environment + libuv loop on a dedicated OS thread.
 * The supplied loader resolves embedded modules and the virtual electron API.
 */
EmoonResult emoon_node_env_start(const EmoonNodeEnvConfig* config);

/**
 * Post an asynchronous JSON/byte message from the UI thread into the Main Node
 * Environment via uv_async_send (non-blocking, no mutual sync-wait).
 */
EmoonResult emoon_node_env_post_message(
    EmoonNodeEnvHandle env,
    EmoonSlice channel,
    EmoonSlice payload);

/**
 * Ordered teardown of Main Node Environment:
 * 1. Stop accepting new requests
 * 2. Reap Host child processes
 * 3. Unregister callbacks
 * 4. Destroy Node Environment & join Node thread
 */
EmoonResult emoon_node_env_shutdown(EmoonNodeEnvHandle env);

/* Consume the handle and join without interrupting the event loop. */
EmoonResult emoon_node_env_wait(EmoonNodeEnvHandle env);

/* Dispatch synchronous requests on the waiting thread. The request and
 * callback context are borrowed only during the call. */
typedef int32_t (*EmoonWindowDispatch)(void*, EmoonSlice);
typedef void (*EmoonOwnerPump)(void*);
/* Trusted host only, scoped to the current loadFile dispatch. Zero outside
 * a callback-bearing load. Stage copies authorized UTF-8 bytes synchronously.
 * Returns a nonzero request ID on admission only, never a handler result. */
uint64_t emoon_node_current_document(void);
/* Owner only, during a synchronous diagnostic request. Copies data. */
int32_t emoon_node_test_reply(const uint8_t* data, int32_t len);
uint64_t emoon_node_stage_invoke(uint64_t document, EmoonSlice channel, EmoonSlice args_json);
/* Stage after a load has committed, while the owner pump is running. The
 * worker checks the live document token before calling Main. */
uint64_t emoon_node_stage_live_invoke(int32_t window, uint64_t document,
                                      EmoonSlice channel, EmoonSlice args_json);
/* Queue one native window-close request while the owner pump is running. The
 * nonzero ID must be exactly representable as a JS safe integer. Delivery is
 * asynchronous and fire-and-forget: the worker resolves
 * globalThis.__emoonCloseWindow in the Main context at delivery time. No IPC
 * document is consulted. Returns nonzero only when the job was admitted to
 * this environment's owner-to-Main queue. */
int32_t emoon_node_post_window_close(uint64_t id);

/* Queue one native menu-quit accelerator while the owner pump is running. The
 * nonzero native window ID must be exactly representable as a JS safe integer.
 * Delivery is asynchronous and fire-and-forget: the worker resolves
 * globalThis.__emoonMenuQuit in the Main context at delivery time. No IPC
 * document is consulted. Returns nonzero only when the job was admitted to
 * this environment's owner-to-Main queue. */
int32_t emoon_node_post_menu_quit(uint64_t id);

EmoonResult emoon_node_env_wait_dispatch(
    EmoonNodeEnvHandle env, EmoonWindowDispatch dispatch, void* context);

/* Same as wait_dispatch, plus a non-blocking owner-thread pump invoked while
 * no synchronous request is waiting. The pump must never wait on Main. */
EmoonResult emoon_node_env_wait_dispatch_pump(
    EmoonNodeEnvHandle env, EmoonWindowDispatch dispatch, EmoonOwnerPump pump,
    void* context);

/* Optional owner-thread reply turns, outside load dispatch and shim locks.
 * Bytes are borrowed for this call only. Success describes a primitive UTF-8
 * result, never permission. Recheck live window/document/request and policy.
 * Only Promises settled by the enqueue callback checkpoint are sampled.
 * Pending results, revoked work and queued turns at shutdown are discarded.
 * No delivery guarantee or event-loop keepalive. Null restores legacy behavior. */
typedef void (*EmoonInvokeReplyDispatch)(void*, int32_t window, uint64_t document,
    uint64_t request, int32_t success, EmoonSlice bytes);
/* Combined owner pump and reply turns. Replies are delivered outside dispatch
 * and outside shim locks; settlement must recheck live owner state. */
EmoonResult emoon_node_env_wait_dispatch_pump_replies(
    EmoonNodeEnvHandle env, EmoonWindowDispatch dispatch,
    EmoonInvokeReplyDispatch on_reply, EmoonOwnerPump pump, void* context);

/* One-way Main-to-owner notification turn. The worker resolved the target
 * document token at enqueue time; the owner must recheck the live document
 * before entering the preload realm. Slices are borrowed for this call. */
typedef void (*EmoonNotificationDispatch)(void*, int32_t window,
    uint64_t document, uint64_t send_id, EmoonSlice channel, EmoonSlice args);
EmoonResult emoon_node_env_wait_dispatch_notify(
    EmoonNodeEnvHandle env, EmoonWindowDispatch dispatch,
    EmoonInvokeReplyDispatch on_reply,
    EmoonNotificationDispatch on_notification, EmoonOwnerPump pump,
    void* context);
EmoonResult emoon_node_env_wait_dispatch_replies(
    EmoonNodeEnvHandle env, EmoonWindowDispatch dispatch,
    EmoonInvokeReplyDispatch on_reply, void* context);

/**
 * Create a clean V8-only Isolate for a BrowserWindow (NO Node environment).
 * Shares the process-wide V8 platform initialized by emoon_node_platform_init.
 */
EmoonResult emoon_v8_isolate_create(void);
EmoonResult emoon_v8_isolate_destroy(EmoonV8IsolateHandle iso);

/** Create an isolated Preload or Renderer v8::Context inside a Window Isolate. */
EmoonResult emoon_v8_context_create(
    EmoonV8IsolateHandle iso,
    int32_t kind,
    EmoonHostCallFn host_dispatch,
    void* user_data);

/** Invalidate all live handles/proxies associated with a context (navigation/teardown). */
EmoonResult emoon_v8_context_revoke_handles(EmoonV8ContextHandle ctx);
EmoonResult emoon_v8_context_destroy(EmoonV8ContextHandle ctx);

/** Owner-thread layout callback. Consumes user even on failure. Must not enter V8. */
typedef size_t (*EmoonMeasureFn)(void*, EmoonSlice, char*, size_t);
int32_t emoon_v8_install_measure(EmoonV8ContextHandle ctx, void* user,
    EmoonMeasureFn measure, void (*release)(void*));

/** Enable relative JS imports for an app-directory renderer only. */
int32_t emoon_v8_install_module_root(EmoonV8ContextHandle ctx,
    const uint8_t* root, int32_t length);

/** Install synchronous IPC host binding (`__emoonSendSync`) on a Preload Context. */
int32_t emoon_v8_install_send_sync(EmoonV8ContextHandle ctx, int32_t window_id);

/** Evaluate a classic script (e.g. CJS sandboxed preload or IIFE bundle) in a Context. */
EmoonResult emoon_v8_eval_script(
    EmoonV8ContextHandle ctx,
    EmoonSlice source,
    EmoonSlice filename,
    EmoonOwnedBuf* out_json);

/** Register one UTF-8 module source and its parent/specifier resolution edge.
 * The trusted owner supplies canonical resource URLs; V8 module resolution never
 * performs IO or trusts renderer-provided paths. Registration is context-local. */
EmoonResult emoon_node_module_register(
    EmoonV8ContextHandle ctx,
    EmoonSlice parent_url,
    EmoonSlice specifier,
    EmoonSlice url,
    EmoonSlice source);

/** Evaluate an ES module in a Context. */
EmoonResult emoon_v8_eval_module(
    EmoonV8ContextHandle ctx,
    EmoonSlice source,
    EmoonSlice specifier,
    EmoonOwnedBuf* out_json);

/**
 * Expose a Preload API object into the Renderer Context via contextBridge semantics:
 * - Deep-clones and freezes data values into Renderer Realm
 * - Wraps functions as proxy callables retaining re-entrant references
 * - Reconstructs thrown errors in the caller's Realm
 */
EmoonResult emoon_v8_context_bridge_expose(
    EmoonV8ContextHandle preload_ctx,
    EmoonV8ContextHandle renderer_ctx,
    EmoonSlice api_key,
    EmoonSlice descriptor_json);

/** Drain microtasks for a Window Isolate after completing a UI/DOM task. */
EmoonResult emoon_v8_perform_microtask_checkpoint(EmoonV8IsolateHandle iso);

/** Return runtime version string ("libnode:<ver>" or "shim-stub:<ver>"). */
EmoonSlice emoon_node_shim_version(void);

#ifdef __cplusplus
}
#endif

#endif /* EMOON_NODE_SHIM_H */

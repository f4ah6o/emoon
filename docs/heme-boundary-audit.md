# E0: emoon V8/libnode Boundary Audit & Third-Party App Selection

> **Historical Archive (Pre-`heme` Unification):** This E0 audit captured the pre-unification V8/`libnode` boundary at `c344f0dc`. Since PR #44, `emoon` runs entirely on standalone `f4ah6o/heme` with zero `libnode`/V8/C++ runtime linkage. In PR 7 (PR #64), the verified unmodified 3-app CI suite runs Electron Fiddle `v0.39.0`, Gitify `v8.3.0`, and draw.io Desktop `v33.0.9` (Stretchly `v1.22.1` was deferred because it hard-requires the compiled V8/N-API native addon `desktopIdle.node`, which fails closed with `ERR_DLOPEN_FAILED`).

Base commit audited: `f4ah6o/emoon` `main @ c344f0dc054eb03dee1cd2456d7d63468db65b71` (CP94).

## 1. V8 / libnode / nodecute Dependency Table

| File | Symbol / FFI Entry Point | Role | Boundary Notes |
| --- | --- | --- | --- |
| `native/libnode_shim/CMakeLists.txt` | `EMOON_LIBNODE_DIR`, `EMOON_HAS_LIBNODE=1`, `-fno-rtti`, `libnode.rsp` | Build/link | Real link requires `${EMOON_LIBNODE_DIR}/lib/libnode.a`; without it builds ABI stub (`shim-stub:24.22.3`). |
| `libnode_ffi/moon.pkg` | `native-stub: ["emoon_node_ffi_stub.c", "owner_reply.c"]` | MoonBit C link flags | Hardcodes `-L./native/libnode_shim/build -lemoon_node_shim @./native/libnode_shim/build/libnode.rsp -lstdc++ -lpthread -ldl -lm`. |
| `native/libnode_shim/include/emoon_node_shim.h` | `emoon_node_platform_init/shutdown`, `emoon_should_run_as_node`, `emoon_run_as_node_cli` | Platform / CLI | Single shared `node::MultiIsolatePlatform` (`g_platform`). |
| `native/libnode_shim/src/emoon_node_shim.cpp` | `emoon_node_env_start`, `window_call`, `send_ipc`, `InvokeReplyQueue<64>`, `DocumentAuthority` | Main / libuv / IPC worker | Dedicated OS thread runs Main Node Environment + libuv loop; no V8 handles cross threads. |
| `native/libnode_shim/src/emoon_node_shim.cpp` | `emoon_node_env_wait_dispatch_notify` | Owner <-> Main pump | Dispatches sync window calls, async `InvokeReply`, one-way `Notification`, and owner pump. |
| `native/libnode_shim/src/emoon_node_shim.cpp` | `emoon_node_current_document`, `emoon_node_stage_invoke`, `emoon_node_stage_live_invoke`, `emoon_node_post_window_close`, `emoon_node_post_menu_quit` | IPC staging & native events | Load-time and post-load staging with document-token validation. |
| `native/libnode_shim/src/emoon_node_shim.cpp` | `emoon_v8_isolate_create/destroy`, `emoon_v8_context_create/destroy`, `emoon_v8_context_revoke_handles`, `emoon_v8_perform_microtask_checkpoint` | Preload / Renderer lifecycle | Per-window V8-only `v8::Isolate` registered with `g_platform` + per-isolate `uv_loop_t`. |
| `native/libnode_shim/src/emoon_node_shim.cpp` | `emoon_v8_install_send_sync` | Sync IPC (Preload only) | Installs `globalThis.__emoonSendSync` on `EMOON_CTX_PRELOAD`. |
| `native/libnode_shim/src/emoon_node_shim.cpp` | `emoon_v8_context_bridge_expose`, `clone_value_across_realms` | Preload -> Renderer bridge | In-isolate cross-realm clone & revocable proxy (`BridgeFnBinding`); enforces `preload` and `renderer` share one `v8::Isolate`. |
| `native/libnode_shim/src/emoon_node_shim.cpp` | `emoon_v8_install_measure`, `emoon_v8_install_module_root`, `emoon_node_module_register`, `emoon_v8_eval_script`, `emoon_v8_eval_module` | Renderer execution / layout / ESM | `__emoonMeasureSnapshot` restricted to `EMOON_CTX_RENDERER`. |
| `native/libnode_shim/src/emoon_node_shim.cpp` | `emoon_node_shim_version` | Runtime identity | `"libnode:" NODE_VERSION_STRING` when linked; `"shim-stub:24.22.3"` in stub builds. |
| `libnode_ffi/ffi.mbt`, `libnode_ffi/emoon_node_ffi_stub.c` | `emoon_ffi_*` | MoonBit FFI bridge | Thin C ABI wrappers (`moonbit_bytes_t` <-> `EmoonSlice`/`EmoonOwnedBuf`). |
| `electron_v2/electron_api.mbt` | `new_document()`, `ManagedWindow::discard_document()`, `expose_in_main_world()` | Window document lifecycle | Creates one `V8Isolate` per window document and two `v8::Context`s (`Preload` + `Renderer`). |
| `cmd/emoon/preload.mbt` | `run_preload()`, `__emoonPreload`, `__emoonTakeIpcOutbox`, `__emoonSettleIpc`, `__emoonDeliverIpc` | Sandboxed preload runtime | `sandboxRequire` allows only `'electron'`; queues `invoke`/`send` into `ipcOutbox`. |
| `cmd/emoon/ipc_host.mbt` | `ipc_stage_outbox`, `ipc_handle_reply`, `ipc_settle_preload`, `ipc_handle_notification`, `ipc_pump` | Owner IPC pump | Drains preload outbox, settles replies, coalesces DOM publication via `IpcLayouts`. |
| `cmd/emoon/main.mbt` | `main()`, `maybe_handoff_child_runtime()`, `node_env.wait_dispatch_notify(...)` | Runtime entrypoint | Handles `ELECTRON_RUN_AS_NODE` before GUI init; runs `wait_dispatch_notify`. |
| `electron_v2/preload_sandbox_js.mbt` | `preload_sandbox_runtime_js()` / `createPreloadBridge()` | Legacy JS helper | Not used by live `cmd/emoon/preload.mbt`. |

## 2. Preload / Renderer Shared-State Boundary (Implication for E1)

In the current V8 implementation, `preload_ctx` and `renderer_ctx` share one `v8::Isolate`, and `emoon_v8_context_bridge_expose` relies on in-isolate C++ cross-realm proxying (`clone_value_across_realms`). Only the **Main <-> Preload** boundary is serialized over UTF-8/JSON strings.

For **E1** (renderer on `heme`), a raw V8 object/function handle cannot be shared with a `heme` `Context`. Therefore, E1 must either:
1. Introduce an explicit JSON/value serialization bridge across `preload (V8) <-> renderer (heme)` for `contextBridge.exposeInMainWorld`, or
2. Document and verify that minimal serialization boundary explicitly before E2 moves `preload` to its own separate `heme` `Context`.

## 3. Code vs `docs/ipc-transport.md` Discrepancies

1. Historical body sections in `docs/ipc-transport.md` still describe pre-phase-2 stubbed IPC (`-8`, preload rejecting IPC, `wait_dispatch`), whereas the live code uses `wait_dispatch_notify` and full live IPC.
2. `emoon_v8_install_send_sync` / `SyncIpcRequest` (`__emoonSendSync` <-> `__emoonHandleSyncIpc`) is live in `emoon_node_shim.cpp` and `cmd/emoon/preload.mbt` but undocumented in `docs/ipc-transport.md`.
3. `emoon_node_shim.cpp` raises the reply cap to 12 MiB for `emoon:internal:renderer-resource` (vs 65,536 UTF-16 code units cited in docs).
4. `electron_v2/preload_sandbox_js.mbt` advertises `require()` for `electron`, `events`, `timers`, `url`, while live `--app-dir` preload (`cmd/emoon/preload.mbt`) allows only `'electron'`.

## 4. Third-Party Electron App Selection (from `docs/target-app-audit.md`)

- **Primary CI-verified unmodified target**: **Electron Fiddle `v0.39.0`** (`electron-fiddle_0.39.0_amd64.deb`, MIT, already unpacked and booted under Xvfb in `.github/workflows/fiddle-linux-verify.yml`).
- **Primary non-React adoption target**: **Stretchly `v1.22.1`** (`https://github.com/hovancik/stretchly`, BSD-2-Clause; vanilla HTML/CSS/JS renderer, zero React/IME requirement for break windows; optional OS-idle addon).
- **Secondary zero-native-addon React target**: **Gitify `v8.3.0`** (`https://github.com/gitify-app/gitify`, MIT; zero native addons, React + TypeScript + Tailwind + Vite).
- **Deferred**: `todometer v3.0.3` (blocked on `better-sqlite3` C++ N-API addon).
- **Compatibility probe only**: DeepSeek Harness (`deepseek-ai/deepseek-harness @ 5cbf6b8d614020bb10f4c1343b0f26c61a40767f`).

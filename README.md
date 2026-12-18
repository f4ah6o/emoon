# emoon

Lightweight, single-binary Electron-compatible runtime written in MoonBit.

Instead of bundling Chromium (~120–150+ MB uncompressed / ~80–100 MB zipped) or relying on OS WebViews (which cannot implement synchronous `contextBridge` with isolated JS realms), `emoon` provides two complementary stacks in one repository:

1. **Generic Electron Runtime (`cmd/emoon`, v0.2 stack)** — An app-agnostic single-binary runtime combining statically linked **`libnode`** (Node.js `v24.22.3` or selective **`f4ah6o/nodecute`** `cute-emoon` Node.js `v26.15.0`), **`mizchi/crater-renderer`** (`css_prepare` + `display_list`), panic-safe Rust **`gpui_ffi`** (`native/gpui_ffi`), and optional Linux self-extracting packed distributions (`native/packed`), verified against unmodified Electron applications including DeepSeek Harness Desktop (`@deepseek-ai/dsh-desktop@0.3.0-rc.2`).
2. **Pure MoonBit Stack (`assets/`, `electron/`, `paint_bridge/`, `host/`, `cmd/demo*`, `cmd/bench`, `cmd/snapshot`)** — A zero-C++/Rust single-binary PoC composing `dowdiness/js_engine` (three isolated JS realms: `main`, `preload`, `page`), `mizchi/crater-renderer`, and `f4ah6o/gpui` (`gpui.mbt`) across macOS, Linux (Wayland/X11), and Windows.

> **Final macOS arm64 deliverable (Phase 9):** `dist/dsh` is a single ad-hoc-signed arm64 Mach-O (487,922,992 bytes, SHA-256 `da9435b65726eda60c445ef622af92742e1cc855238ab6f7eaa73d6ece2233e5`, mode `0755`) built from HEAD `2d0bf05` that self-extracts and launches DeepSeek Harness Desktop without Electron/Chromium, Node, pnpm, MoonBit, or the DSH checkout. Phase 9 regression and isolated real cold/warm launches passed; see [`docs/emoon-pack-final-report.md`](docs/emoon-pack-final-report.md) for evidence, performance, the verified/unverified matrix, and remaining blockers.

## Architecture & Package Layout

### Generic Electron Runtime (v0.2)

- `native/libnode_shim/` & `libnode_ffi/` — C ABI shim for statically linked `libnode` (`v24.22.3` or `nodecute` `cute-emoon` `v26.15.0` with automatic V8 15+ compatibility), supporting pre-GUI `ELECTRON_RUN_AS_NODE=1` CLI dispatch, a dedicated Main Node thread, and per-window V8 Isolates (`Preload` / `Renderer` contexts + `contextBridge`).
- `nodecute_libnode/` — Pure MoonBit Lockfile v1 plan parser, DeepSeek Harness capability contract validator, static `libnode.a` flag adapter, and `nodecute-manifest.json` generator for [`f4ah6o/nodecute`](https://github.com/f4ah6o/nodecute).
- `css_prepare/` — CSS Color 4/5 preparation (`light-dark()`, `color-mix()`, `#RRGGBBAA`, space-separated `rgb()`), custom property resolution, and inactive dark-theme/media filtering for Crater.
- `display_list/` — Backend-agnostic Crater → Rust GPUI 48-byte `DisplayList` encoder, SVG/icon rendering, text metrics, and dirty-flag synchronous `LiveDomLayout::get_bounding_client_rect` (zero `gpui.mbt` dependency).
- `native/gpui_ffi/` & `gpui_rs/` — Panic-safe Rust C ABI staticlib for native windowing (X11 backend), Porter-Duff alpha compositing, rounded corners, PangoCairo/system text rendering, IME state, clipboard, `nativeTheme`, and headless RGBA8 capture.
- `electron_v2/` — Generic Electron runtime (`resolve_app_manifest`, `verify_manifest_json`, `ScopedSessionAuth`, `IpcRouter`, `protocol_router`, `network_guard`, `ws_owner`/`ws_wire`, virtual `electron` ESM/CJS module, sandboxed Preload CJS runtime, and React 19 DOM shim).
- `native/packed/` — Legacy Linux C++20 packed-distribution v1 builder (`emoon-pack`) and runtime self-extractor (`libemoon_unpack.a`). Retained unchanged for reference/compatibility; the macOS runtime build does not link it, and real Linux execution plus a real C++ v1 differential of the MoonBit port remain unverified (see the Phase 9 report).
- `cmd/emoon/` — Generic single-binary entrypoint supporting `--app-dir <dir>`, `--self-test`, `--dump-rgba <path>`, `--dump-layout <path>`, `--html-file <path>`, `--css-file <path>`, `--width <w>`, `--height <h>`, `--verify-manifest <manifest.json>`, zero-arg packed execution, and `ELECTRON_RUN_AS_NODE=1`.

### Pure MoonBit PoC Stack

- `assets/` — Embedded asset bundles (`stretchly_real_bundle.mbt`, `gitify_compat_bundle.mbt`, `gitify_real_bundle.mbt`, `demo_bundle.mbt`), read-only `vfs.mbt`, and filesystem directory loader (`fs_loader.mbt`).
- `electron/` — 3-realm Pure MoonBit Electron runtime (`app`, `BrowserWindow`, `ipcMain`, `ipcRenderer`, `contextBridge.exposeInMainWorld`, multi-realm `TimerScheduler`, HTML/ESM loader, and live DOM bridge).
- `paint_bridge/` — Converts Crater `PaintNode` trees into `gpui.mbt` `SceneSnapshot` primitives, logical-coordinate `HitEntry` tables, `css_viewport.mbt` unit resolution, and standalone SVG + layout JSON snapshots (`snapshot_svg.mbt`).
- `host/` — Portable `gpui.mbt` `@app.WindowView` (`ElectronWindowView`) and native OS runners:
  - `host/macos/` — macOS AppKit + Metal (`@macos_app.run_main_window`).
  - `host/linux_wayland/` — Linux Wayland + EGL/GLESv2 (`@ubuntu.Host`).
  - `host/linux_x11/` — Linux X11 + EGL/GLESv2 (`@x11.Host`).
  - `host/windows/` — Windows Win32 + D3D11 (`@windows_app.run_main_window`).
- `cmd/` — Single-binary PoC executables: `cmd/demo`, `cmd/pack`, `cmd/bench`, `cmd/snapshot`, `cmd/demo_macos`, `cmd/demo_linux`, `cmd/demo_x11`, and `cmd/demo_windows`.

### Tooling, Verification & Packaging

- `env/dsh-sandbox/` — Lightweight isolated verification environments as code (Intel Linux OCI container & `unshare`, arm64 macOS Seatbelt `sandbox-exec` & Lima, Intel Windows `.wsb` & PowerShell) with a zero-dependency loopback dummy API & egress-blocking proxy (`dummy-proxy.mjs`). See [`env/dsh-sandbox/README.md`](env/dsh-sandbox/README.md).
- `scripts/` — Build, linking, packaging, and benchmark utilities (`build_libnode.mbtx`, `link_with_libnode.mbtx`, `build_linux_runtime.sh`, `stage_electron_dist.mjs`, `pack_vfs.mjs`, `vlmkit_diff.mbtx`, `vlmkit_verify_dsh.mjs`, `size_report.mbtx`, `bench_compare.mbtx`).
- `scripts/build_macos_runtime.sh` & `scripts/build_macos_dsh.sh` — macOS arm64 runtime/relink-plan builder and single-file DSH packager (atomic publish, ad-hoc sign, strict verify, build metadata).
- `scripts/test_macos_port.sh` — Phase 9 macOS arm64 regression runner: MoonBit native/wasm-gc packed tests, pack/unpack/legacy-v1 e2e, helper/staging acceptance, DSH build acceptance and Mach-O relink acceptance; explicit PASS/FAIL/SKIP and `summary.json`.
- `scripts/bench_macos_packed.mjs` — reproducible synthetic packed-distribution microbenchmark (store/deflate/zstd, wall time, `/usr/bin/time -l` maximum RSS, image geometry, probe verify, cold/warm extraction).
- `scripts/vrt/` — Linux x64 visual regression and 3-run repeatability suite (`dsh_vrt.mjs`, `repeat.mjs`, `before-after.mjs`).
- `targets/deepseek-harness/` — Isolated DeepSeek Harness Desktop PoC baseline (`pin_baseline.mjs`), API coverage audit (`audit_api_coverage.mjs`), Host IPC gate (`gate2_host_ipc.mjs`), and selective `nodecute` `libnode` verifier (`verify_nodecute_libnode.mjs`).
- `tests/acceptance/` — End-to-end acceptance suites covering IPC, preload sandbox isolation, virtual `electron` module, React 19 V8 vertical slice, V8→Crater→GPUI E2E, WebSocket, protocol/`webRequest`, Landlock packed startup, and host crash recovery.
- `flake.nix` — Reproducible Nix `devShell` and cacheable `packages.libnode-static` derivation.

## Build, Test & Run

### 1. Native Components, MoonBit Packages & Acceptance Suites (CI Flow)

On Linux, install `cmake`, `ninja-build`, `pkg-config`, `libx11-dev`, `libzstd-dev`, `libssl-dev`, Rust (`cargo`), Node.js, and MoonBit (`moon`):

```sh
# Build native C++ libnode_shim (stub mode) & run smoke test
cmake -S native/libnode_shim -B native/libnode_shim/build -G Ninja
cmake --build native/libnode_shim/build
./native/libnode_shim/build/emoon_node_smoke

# Build & test native C++ packed-distribution extractor (libemoon_unpack.a)
make -C native/packed all test

# Test & build native Rust gpui_ffi staticlib
cargo test --manifest-path native/gpui_ffi/Cargo.toml
cargo build --release --manifest-path native/gpui_ffi/Cargo.toml

# Type-check & test all 10 MoonBit packages
moon update
moon check --target native
moon run scripts/patch_gpui_mbtx.mbtx --target native
moon test --target native \
  -p f4ah6o/emoon/assets \
  -p f4ah6o/emoon/css_prepare \
  -p f4ah6o/emoon/paint_bridge \
  -p f4ah6o/emoon/electron \
  -p f4ah6o/emoon/host \
  -p f4ah6o/emoon/libnode_ffi \
  -p f4ah6o/emoon/gpui_rs \
  -p f4ah6o/emoon/display_list \
  -p f4ah6o/emoon/electron_v2 \
  -p f4ah6o/emoon/nodecute_libnode

# Build release cmd/emoon & run headless self-test / acceptance suite
moon build --target native --release cmd/emoon
_build/native/release/build/cmd/emoon/emoon.exe --self-test
node tests/acceptance/run_suite.mjs
```

### 2. Selective Static `libnode.a` via `nodecute` (`cute-emoon`)

`emoon` integrates [`f4ah6o/nodecute`](https://github.com/f4ah6o/nodecute) (`cute-emoon` profile, Node.js `v26.15.0`, `mode = "libnode-static"`, `--with-intl=small-icu`) to physically eliminate unused Node.js subsystems (`wasi`/`uvwasi`, `sqlite`, `inspector`, `ffi`, `amaro`, `lief`, `sea`, `npm`, `snapshot`, `code_cache`, `brotli`, `zstd`, and excluded JS builtins) while keeping all capabilities required by `emoon` and DeepSeek Harness Desktop. See [`docs/nodecute-selective-libnode.md`](docs/nodecute-selective-libnode.md).

```sh
# Preview the static build plan without compiling Node.js
moon run scripts/build_libnode.mbtx --target native -- \
  --nodecute-dir /path/to/nodecute --profile cute-emoon --plan-only

# Build & stage selective static libnode.a
moon run scripts/build_libnode.mbtx --target native -- \
  --nodecute-dir /path/to/nodecute --profile cute-emoon

# Link emoon_node_shim + cmd/emoon and run symbol & capability verification
moon run scripts/link_with_libnode.mbtx --target native -- \
  third_party/libnode-v26.15.0-nodecute-cute-emoon-linux-x64
```

### 3. Linux Single-File Packed Runtime

Package an unpacked Electron application directory together with a statically linked `cmd/emoon` runtime into a single self-extracting executable. See [`docs/linux-packed-runtime.md`](docs/linux-packed-runtime.md) and [`native/packed/README.md`](native/packed/README.md).

```sh
BUILD=$(mktemp -d)/runtime
bash scripts/build_linux_runtime.sh "$BUILD"
EMOON="$BUILD/moon/native/release/build/cmd/emoon/emoon.exe"

make -C native/packed all
native/packed/build/emoon-pack --runtime "$EMOON" --dir "$DIST" --out "$OUT"
```

### 4. macOS arm64 Single-File DSH (Final, Phase 9)

Requires a native Apple Silicon Mac, MoonBit, Node 26.15.1, a staged Darwin arm64 `libnode` directory (`EMOON_LIBNODE_DIR`, including `lib/libzstd.a`), a packaged DSH `.app` and its installed `@electron/asar`. `build_macos_runtime.sh` builds the bare runtime, helper and relink plan into a new directory; `build_macos_dsh.sh` packs the staged DSH resources into the runtime's `__EMOON,__packed` section and atomically publishes one executable. The regression runner needs no network and reports missing optional dependencies as explicit SKIP.

```sh
export EMOON_LIBNODE_DIR=/path/to/darwin-node24-stage
export EMOON_NODE=/path/to/node

# Build the latest runtime and the single-file final artifact from a packaged DSH input
bash scripts/build_macos_runtime.sh _build/check/phase9-macos-dsh-runtime
bash scripts/build_macos_dsh.sh --dsh-dir /path/to/deepseek-harness --out ./dist/dsh \
  --runtime-build _build/check/phase9-macos-dsh-runtime \
  --asar-module /path/to/@electron/asar/lib/asar.js \
  --verify-input-hashes --metadata _build/check/phase9-dsh-build.json

# Full macOS port regression (PASS/FAIL/SKIP summary; non-zero on FAIL)
bash scripts/test_macos_port.sh --runtime-build _build/check/phase9-macos-dsh-runtime

# Synthetic packed-tool microbenchmark (host reference values, one run per point)
"$EMOON_NODE" scripts/bench_macos_packed.mjs --out _build/check/bench-macos-packed.json
```

### 5. Pure MoonBit PoC Benchmark, Snapshots & OS GPU Runners

```sh
# Single-binary benchmark & visual snapshot exporter
moon build --target native --release cmd/bench
moon run --target native --release cmd/bench
moon run --target native cmd/snapshot -- --stretchly-real --tick-ms 2000 --out /tmp/emoon-stretchly
moon run --target native cmd/snapshot -- --gitify --out /tmp/emoon-gitify

# Native OS GPU windows (default: unmodified Stretchly v1.22.1; pass --gitify for Gitify)
moon run --target native cmd/demo_macos    # macOS (AppKit + Metal)
moon run --target native cmd/demo_linux    # Linux (Wayland + EGL/GLESv2)
moon run --target native cmd/demo_x11      # Linux (X11 + EGL/GLESv2)
moon run --target native cmd/demo_windows  # Windows (Win32 + D3D11)
```

## Verified Baselines

- **CI (`emoon CI` on `ubuntu-24.04`)**: Builds and verifies native C++ `libnode_shim` + smoke test, `libemoon_unpack.a`, Rust `gpui_ffi`, all 10 MoonBit packages, release `cmd/emoon` RGBA capture, acceptance & isolation suites, DeepSeek Harness Host IPC / API audits, `vlmkit_diff.mbtx`, and VRT unit tests.
- **Pure MoonBit single-binary footprint (`cmd/bench`, unmodified Stretchly v1.22.1 `miniBreak`, `x86_64-linux`)**: **8.96 MiB** unstripped / **7.44 MiB** stripped / **2.88 MiB** `gzip -9` (`ldd`: `libc.so.6` and `libm.so.6` only).
- **Performance & Memory (`--release --once`)**: **80.34 ms** cold startup to first frame (`73 ms` boot + `2 ms` render), **0.60 ms/frame** steady-state Crater+GPUI render, **15.42 MiB** single-instance peak RSS. See [`docs/benchmark-vs-electron.md`](docs/benchmark-vs-electron.md).
- **Visual Comparison vs. Chromium 156**: Stretchly v1.22.1 `5.98%` diff (`5.99/255` MAE, exact `#478484` BG, all controls + `<progress>` bar in-viewport); Gitify v8.3.0 compat `7.34%` diff (`3.07/255` MAE, exact `#0d1117` BG, 1–4 px alignment); Gitify real ESM `9.70%` diff (`4.76/255` MAE). See [`docs/visual-comparison.md`](docs/visual-comparison.md).
- **macOS arm64 single-file DSH (Phase 9)**: `dist/dsh` **487,922,992 bytes** (465.32 MiB), SHA-256 `da9435b65726eda60c445ef622af92742e1cc855238ab6f7eaa73d6ece2233e5`; two independent rebuilds from HEAD `2d0bf05` were byte-identical. Staged distribution 29,746 files / 1,060,827,974 bytes → deflate-6 image **382,758,875 bytes** (36.08%). Isolated real launch on one disposable HOME: cold cache `resources/app/package.json` at 24.9 s, first on-screen main window 27.3 s; warm first on-screen main window 13.9 s with cache tree/inode/mtime unchanged (no re-extraction). Phase 9 regression **9/9 suites PASS, 298 passed / 0 failed / 2 explicit host-filesystem skips**; real DSH smoke **22/22 checks PASS**. Interactive UI actions (NSOpenPanel, chat send) remain unverified. See [`docs/emoon-pack-final-report.md`](docs/emoon-pack-final-report.md).

> **Upstream `f4ah6o/gpui@0.10.6` notes**:
> 1. Run `moon run scripts/patch_gpui_mbtx.mbtx --target native` before native tests/builds to patch `f4ah6o/gpui`'s prebuild script frontmatter on recent `moon` toolchains.
> 2. Building the legacy `cmd/demo_linux` / `cmd/demo_x11` binaries links `f4ah6o/gpui/platform/linux_text`, which expects `pangoft2 >= 1.50`, `fontconfig`, `wayland`/`x11`, `EGL`/`GLESv2`/`xkbcommon` dev libraries, and `gpui`'s `script/linux_text_cc.sh` wrapper.

## Documentation

- [`env/dsh-sandbox/README.md`](env/dsh-sandbox/README.md) — Lightweight isolated DSH verification environments (Intel Linux, arm64 macOS, Intel Windows) with loopback dummy API proxy.
- [`docs/nodecute-selective-libnode.md`](docs/nodecute-selective-libnode.md) — Selective static `libnode.a` build pipeline with `f4ah6o/nodecute` (`cute-emoon`).
- [`docs/linux-packed-runtime.md`](docs/linux-packed-runtime.md) — Linux x86-64 static runtime rebuild and single-file packed distribution guide.
- [`docs/emoon-pack-final-report.md`](docs/emoon-pack-final-report.md) — Phase 9 final report: final artifact and determinism, regression and cold/warm smoke evidence, performance/size tables, verified/unverified matrix, zstd linking/license, legacy `native/packed` retention decision, and remaining blockers.
- [`docs/macos-arm64-packed.md`](docs/macos-arm64-packed.md) & [`docs/macos-arm64-dsh.md`](docs/macos-arm64-dsh.md) — macOS arm64 packed Mach-O runtime and single-file DeepSeek Harness Desktop distribution (staging, helper packaging, isolated launch evidence).
- [`docs/emoon-pack-v1-compat.md`](docs/emoon-pack-v1-compat.md) — read-only MoonBit packed-v1 compatibility reader/extractor and optional native libzstd backend (staging, license, cache differences, verification limits).
- [`docs/ipc-transport.md`](docs/ipc-transport.md) & [`docs/linux-renderer-port.md`](docs/linux-renderer-port.md) — IPC transport and Linux renderer architecture notes.
- [`docs/dsh-desktop-baseline.md`](docs/dsh-desktop-baseline.md) & [`docs/dsh-desktop-vlmkit-verification.md`](docs/dsh-desktop-vlmkit-verification.md) — DeepSeek Harness Desktop API baseline and `mizchi/vlmkit` visual verification workflow.
- [`scripts/vrt/README.md`](scripts/vrt/README.md) — Linux x64 visual regression and repeatability runner.
- [`docs/target-app-audit.md`](docs/target-app-audit.md), [`docs/benchmark-vs-electron.md`](docs/benchmark-vs-electron.md), & [`docs/visual-comparison.md`](docs/visual-comparison.md) — Target app API audits, benchmarks vs. Electron, and Chromium visual comparisons.

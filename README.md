# emoon

`emoon` is an experimental hobby project that explores running unmodified Electron apps as a single executable on Linux and Apple Silicon Macs without bundling Chromium, Node.js, `libnode`, V8, or QuickJS.

> **Disclaimer:** This is a personal hobby project, not a production-ready replacement for Electron.
> Many Electron APIs, browser features, and interactive desktop workflows are still missing or untested.

## Demo: unmodified DeepSeek Harness Desktop on heme standalone (macOS arm64)

These are real screen recordings of an unmodified DeepSeek Harness Desktop package running on emoon's pure-MoonBit `heme` runtime as a single arm64 executable, driven with real OS mouse and keyboard events: onboarding (Add API Key → Set up later), text entry and replacement, opening Settings and switching Appearance from System to Light, and exploring the Plugins page.

![Composer text entry and replacement, then Settings with Appearance changed from System to Light](docs/assets/emoon-macos-dsh-settings-operation.gif)

*Composer editing and the Settings dialog: type `hello emoon`, select it with Shift+Home, replace it, open Settings, pick Light, and close Settings.*

![Opening the Plugins page, waiting for the plugin list to load, and returning to the main screen](docs/assets/emoon-macos-dsh-plugins-exploration.gif)

*Plugins: open the Plugins page, let the plugin list load, and return to the main screen.*

> Recording notes: the DSH package is unmodified, but these preview runs used a disposable `HOME` with a profile patch that extends the gateway heartbeat and disables optional client plugins, because the current pure-MoonBit JavaScript engine is much slower than V8. Rendering is incomplete in places: some labels are clipped, opening a plugin detail view does not paint yet, and CPU usage stays high. See the release notes for the current status and limitations.

## Concept

Electron makes cross-platform desktop apps easy to build, but shipping Chromium and Node.js with every app adds significant distribution size and process overhead.
OS WebViews are smaller, but faithfully reproducing Electron's execution model, including isolated `contextBridge` behavior across Main, Preload, and Renderer contexts, is difficult with standard WebView APIs.

`emoon` explores a third approach.

It replaces Chromium and Node.js/V8 with a custom runtime written primarily in MoonBit, combining the Pure MoonBit JavaScript engine [`f4ah6o/heme`](https://github.com/f4ah6o/heme), a lightweight HTML/CSS layout engine (`mizchi/crater-renderer`), and a native GPU window backend ([`gpui.mbt`](https://github.com/gpui-mbt/gpui.mbt)).

The goal is to take an unmodified Electron app and package it into a single self-extracting executable, while preserving compatibility with existing Electron application code.

## How It Works

```mermaid
flowchart TD
    app["Unmodified Electron App"]
    emoon["emoon (Electron API / IPC / contextBridge)"]

    app --> emoon

    subgraph runtime["Pure MoonBit JS Runtime (f4ah6o/heme)"]
        main["Main Process (CJS + Token-Aware ESM)"]
        preload["Preload (Isolated Context)"]
        renderer["Renderer (Isolated Context)"]
        heme["f4ah6o/heme (Zero libnode / Zero V8)"]
        main --> heme
        preload --> heme
        renderer --> heme
    end

    emoon --> main
    emoon --> preload
    emoon --> renderer

    renderer --> dom["DOM / CSS / Layout (crater-renderer)"]
    dom --> gpui["gpui.mbt (Native GPU Rendering)"]
    gpui --> x11["Linux X11 / Wayland (EGL) & macOS AppKit / Metal"]
```

`emoon` turns an unmodified Electron app into a single binary through three layers.

### 1. Pure MoonBit JavaScript Runtime (`f4ah6o/heme`) and Electron Compatibility

[`f4ah6o/heme`](https://github.com/f4ah6o/heme) provides the embedded JavaScript engine for Main, Preload, Renderer, and `ELECTRON_RUN_AS_NODE=1` CLI execution—with zero runtime dependency on `libnode`, V8, QuickJS, or external `node`/`electron` binaries.

The application's main process (supporting CommonJS and token-aware ESM), preload scripts, and renderer JavaScript run in isolated `heme` contexts.
`emoon` supplies a compatibility layer for core Electron APIs, including IPC (`invoke`/`handle`, `send`/`on`, `sendSync`), serialized `contextBridge`, and a virtual `electron` module, allowing existing application code to boot without source modifications.

### 2. Lightweight CSS Layout and Native GPU Rendering

`emoon` uses a custom rendering pipeline built around the Crater ecosystem and [`gpui.mbt`](https://github.com/gpui-mbt/gpui.mbt).

- **DOM and layout:** `mizchi/crater-renderer` and related Crater packages handle DOM representation, CSS processing, and layout computation.
- **Display list:** `emoon` converts layout and painting results into rendering commands.
- **Native rendering:** `gpui.mbt` (`v0.11.0`) renders the UI into a native Linux X11 or Wayland window (OpenGL ES / EGL) or macOS Apple Silicon window (AppKit / Metal) using system fonts.

This allows `emoon` to render application interfaces without embedding Chromium or relying on an OS WebView.

### 3. Single-File Self-Extracting Executable & Built-in VFS

The Linux packaging pipeline (`emoon-pack`) compresses unmodified Electron application files with zstd and appends them to the compiled `emoon` runtime binary (on macOS, `scripts/pack_macos.sh` produces a signed arm64 single binary).

```mermaid
flowchart LR
    runtime["emoon Runtime (heme)"]
    app["Unmodified App Files"]
    payload["zstd-compressed Payload"]
    binary["Single Executable"]
    cache["Verified Local Cache"]

    app --> payload
    runtime --> binary
    payload --> binary
    binary -->|First launch| cache
    binary -->|Subsequent launches| cache
```

On first launch, the executable extracts the application payload into `$XDG_CACHE_HOME/emoon/packed-v1` or `~/.cache/emoon/packed-v1`, verifies SHA-256 integrity, and forwards CLI arguments to the application. When launched unpacked without `--app-dir`, `emoon` mounts its built-in VFS (`/@emoon-vfs`).

## Ecosystem Repositories

| Repository | Role |
| --- | --- |
| [`f4ah6o/emoon`](https://github.com/f4ah6o/emoon) | Electron compatibility layer, runtime integration, rendering pipeline, and single-binary packaging |
| [`f4ah6o/heme`](https://github.com/f4ah6o/heme) | Pure MoonBit JavaScript engine powering Main, Preload, Renderer, and `ELECTRON_RUN_AS_NODE=1` |
| [`f4ah6o/bmoon`](https://github.com/f4ah6o/bmoon) | Underlying MoonBit JavaScript engine substrate used by `heme` |
| [`gpui-mbt/gpui.mbt`](https://github.com/gpui-mbt/gpui.mbt) | Native GPU windowing and text rendering backend |

## Building from Source

```sh
# 1. Bootstrap sibling f4ah6o/heme and gpui.mbt checkouts pinned in integration.lock.json
bash scripts/bootstrap_workspace.sh --mode locked --lock "$PWD/integration.lock.json"

# 2. Build native packed unpacker & MoonBit runtime (Linux x86_64)
make -C native/packed all
moon update
moon build --target native --release cmd/emoon

# 3. Verify zero libnode/V8/QuickJS and zero C++ runtime linkage
node scripts/audit_no_libnode.mjs --binary _build/native/release/build/f4ah6o/emoon/cmd/emoon/emoon.exe
node scripts/audit_no_cpp_runtime.mjs --binary _build/native/release/build/f4ah6o/emoon/cmd/emoon/emoon.exe
```

On Apple Silicon macOS:

```sh
bash scripts/bootstrap_workspace.sh --mode locked --lock "$PWD/integration.lock.json"
bash scripts/build_macos_runtime.sh /tmp/emoon-macos
```

## Prerequisites

You do not need to install Node.js, Electron, MoonBit, or the application's source tree to run a packed executable.

Running a packed executable currently requires:

- Linux on x86_64 (with an X11 or native Wayland display environment and standard desktop shared libraries: X11, Wayland, EGL/GLESv2, xkbcommon, Pango, Fontconfig, OpenSSL, zstd, glibc) or macOS on Apple Silicon (`arm64`, system frameworks/dylibs only).
- A writable user cache directory (`~/.cache` or `$XDG_CACHE_HOME`) with sufficient free space for the extracted application.

## Comparing desktop behavior on Linux

[emoon Pair](scripts/pair/README.md) replays the same X11 input against an Electron app and its emoon build. It records paired screenshots, element bounds, movement and scroll offsets. Run the JavaScript tests with Node 22 or later:

```sh
cd scripts/pair
npm ci
npm test
node cli.mjs check --scenario examples/scroll.json
```

## Current Status

`emoon` runs Main, Preload, Renderer, and `ELECTRON_RUN_AS_NODE=1` entirely on `f4ah6o/heme` with zero `libnode`, V8, or QuickJS linkage, and zero C++ runtime linkage across all Linux x86_64 and macOS arm64 builds (`host_ffi`, C11 `native/packed` unpacker, and `emoon.exe`):

- **Targets verified on `heme` standalone**: `app-dir-e0-vertical` (5/5 runs), unmodified `electron/minimal-repro` (`3a4fa9365b6278a7a4165295b1e667ddf479b53a`, 5/5 runs + single-binary zstd packed), unmodified Electron Fiddle `v0.39.0` (5/5 runs), unmodified Gitify `v8.3.0` (5/5 runs), and unmodified draw.io Desktop `v33.0.9` (5/5 runs on Linux x86_64).
- **Display & stability verification**: Native Wayland verified under headless Weston (`wayland-weston-linux`), plus 1,000-reload convergence verification (`pr2-reload-convergence-linux`).
- **Zero-dependency audit**: `scripts/audit_no_libnode.mjs` and `scripts/audit_no_cpp_runtime.mjs` enforce `0` prohibited `libnode`/V8/QuickJS and `0` C++ runtime findings (`libstdc++` / `libc++`) on both Linux x86_64 and macOS arm64 standalone/packed binaries.

## Known Limitations

- **Native `.node` addons (standalone `heme` boundary)**: Compiled V8/N-API native addons (for example `desktopIdle.node` in Stretchly `v1.22.1` or `better-sqlite3` in `todometer`) cannot be loaded without V8/libnode and fail closed with `ERR_DLOPEN_FAILED`.
- **Browser and Electron compatibility**: Custom DOM/CSS rendering pipeline (`crater-renderer` + `gpui.mbt`) does not cover all CSS Grid/Flexbox edge cases, rich `contenteditable`, Selection/Range, Canvas/WebGL, Web Workers, or full Electron API surface.
- **Japanese IME**: Real desktop OS input method integration has not yet been verified beyond automated adapter and Xvfb tests.
- **Everyday usage**: Full interactive day-to-day operation of large production Electron apps remains an ongoing goal.

## Documentation and Verification

- [Linux Build and Packaging Guide](docs/linux-packed-runtime.md) — Building the runtime, packaging applications, and understanding cache behavior.
- [CI Workflow](https://github.com/f4ah6o/emoon/actions/workflows/ci.yml) — Native C11 checks, MoonBit check/test across all 13 packages, `emoon-pack` v2, zero-`libnode` audit, and ESM/single-binary acceptance tests.
- [Heme Standalone Verification Workflow](https://github.com/f4ah6o/emoon/actions/workflows/e1-heme-renderer.yml) — Zero-`libnode` Linux x86_64 & macOS arm64 standalone/single-binary, X11/Xvfb integration, and Electron Fiddle verification.
- [Electron Fiddle Linux Verification Workflow](https://github.com/f4ah6o/emoon/actions/workflows/fiddle-linux-verify.yml) — X11 layout/pair regression suite and Electron Fiddle boot verification.
- [Unmodified 3-App Verification Workflow](https://github.com/f4ah6o/emoon/actions/workflows/pr7-three-apps-verify.yml) — 5/5 reachability and stability verification for unmodified draw.io Desktop `v33.0.9`, Gitify `v8.3.0`, and Electron Fiddle `v0.39.0` with zero-C++ runtime audit.
- [Native Wayland (Weston) CI Workflow](https://github.com/f4ah6o/emoon/actions/workflows/wayland-weston-ci.yml) — Headless Weston native Wayland launch and display verification on `gpui.mbt` `v0.11.0`.
- [1,000-Reload Convergence CI Workflow](https://github.com/f4ah6o/emoon/actions/workflows/pr2-reload-convergence.yml) — 1,000-cycle document reload memory and handle convergence regression test.
- [Target Application API Audit](docs/target-app-audit.md) — Electron API usage and compatibility analysis.
- [Visual Comparison](docs/visual-comparison.md) — Rendering comparisons and visual verification.
- [MoonBit Packaging Verification](docs/emoon-pack-linux-x64-verification.md) — The separately verified experimental MoonBit packaging implementation.


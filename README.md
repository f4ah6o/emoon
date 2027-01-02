# emoon

`emoon` is an experimental hobby project that explores running unmodified Electron apps as a single executable on Linux and Apple Silicon Macs without bundling Chromium, Node.js, `libnode`, V8, or QuickJS.

> **Disclaimer:** This is a personal hobby project, not a production-ready replacement for Electron.
> Many Electron APIs, browser features, and interactive desktop workflows are still missing or untested.

## Demo: unmodified DeepSeek Harness Desktop on heme standalone (macOS arm64)

These are real screen recordings of an unmodified DeepSeek Harness Desktop package running on emoon's pure-MoonBit `heme` runtime as a single arm64 executable, driven with real OS mouse and keyboard events on an Apple Silicon Mac. The recording script first completes onboarding (Add API Key → Set up later) in a fresh disposable `HOME`, then records composer text entry and replacement, Settings Appearance System → Light, and the Plugins page.

![Composer text entry and replacement, then Settings with Appearance changed from System to Light](docs/assets/emoon-macos-dsh-settings-operation.gif)

*Composer editing and the Settings dialog: type `hello emoon`, select it with Shift+Home, replace it, open Settings, pick Light, and close Settings.*

![Opening the Plugins page, waiting for the plugin list to load, and returning to the main screen](docs/assets/emoon-macos-dsh-plugins-exploration.gif)

*Plugins: open the Plugins page, let the plugin list load, and return to the main screen.*

> Recording notes: these GIFs were recorded with `scripts/record_dsh_heme_gifs_macos.mjs` (real `CGEvent` OS input, window `screencapture`, ffmpeg; frames are not composited or reused) from the release binary published in [v0.1.0-rc.3](https://github.com/f4ah6o/emoon/releases/tag/v0.1.0-rc.3). The DSH package is unmodified. The run used a disposable `HOME` and a **demo-only** DSH profile patch (`scripts/dsh-heme-recording-profile.patch.yml`, attached to the release) that extends the gateway heartbeat and disables 54 client plugins (including approval, secret masking, and user-question UI), because the current pure-MoonBit JavaScript engine is much slower than V8. Do not use this profile patch with an existing DSH profile or real data; see the warning in Download and run. Rendering is incomplete in places: some labels are clipped (`Plu...`, `replaced tex`, etc.), opening the Add plugin detail page does not paint the detail page yet (only a trust banner appears over the plugin list), and CPU usage stays high. No real API key was used and no model inference was sent; the recording verifies Workspace/UI operations and Host WebSocket round-trips only. See the [Pre-release notes](https://github.com/f4ah6o/emoon/releases/tag/v0.1.0-rc.3) and [verification record](https://github.com/f4ah6o/emoon/releases/download/v0.1.0-rc.3/VERIFICATION.md) for details.

## Download and run (macOS arm64 Pre-release)

- **Release**: [emoon v0.1.0-rc.3 — Heme Standalone DSH (macOS arm64 Pre-release)](https://github.com/f4ah6o/emoon/releases/tag/v0.1.0-rc.3)
- **Direct download**: [emoon-dsh-heme-darwin-arm64](https://github.com/f4ah6o/emoon/releases/download/v0.1.0-rc.3/emoon-dsh-heme-darwin-arm64) (~780 MiB, ~817 MB)
- **Checksums**: [SHA256SUMS.txt](https://github.com/f4ah6o/emoon/releases/download/v0.1.0-rc.3/SHA256SUMS.txt)
- **Verification record**: [VERIFICATION.md](https://github.com/f4ah6o/emoon/releases/download/v0.1.0-rc.3/VERIFICATION.md)
- **Detailed local verification record**: [docs/emoon-macos-dsh-arm64-verification.md](docs/emoon-macos-dsh-arm64-verification.md)
- **Demo-only profile patch (do not install into an existing DSH profile)**: [emoon-dsh-heme-profile.patch.yml](https://github.com/f4ah6o/emoon/releases/download/v0.1.0-rc.3/emoon-dsh-heme-profile.patch.yml)
- **Licenses and notices**: [LICENSE-deepseek-harness.txt](https://github.com/f4ah6o/emoon/releases/download/v0.1.0-rc.3/LICENSE-deepseek-harness.txt), [LICENSE-heme.txt](https://github.com/f4ah6o/emoon/releases/download/v0.1.0-rc.3/LICENSE-heme.txt), [LICENSE-bmoon.txt](https://github.com/f4ah6o/emoon/releases/download/v0.1.0-rc.3/LICENSE-bmoon.txt), [LICENSE-gpui.txt](https://github.com/f4ah6o/emoon/releases/download/v0.1.0-rc.3/LICENSE-gpui.txt), [THIRD_PARTY_NOTICES.txt](https://github.com/f4ah6o/emoon/releases/download/v0.1.0-rc.3/THIRD_PARTY_NOTICES.txt)

Requirements: Apple Silicon (macOS arm64), macOS 15 (Sequoia) or later (the binary has a macOS 15.0 minimum deployment target and was built/smoke-tested on a macOS 15 arm64 runner and operated locally on an Apple Silicon Mac running macOS 26.5). The binary is ad-hoc signed and not notarized; allow it in System Settings → Privacy & Security, or right-click → Open, if Gatekeeper blocks the first launch. No external Node.js, Electron, Chromium, WebView, or shared libraries beyond macOS system frameworks are required.

```bash
shasum -a 256 -c SHA256SUMS.txt
chmod +x emoon-dsh-heme-darwin-arm64
xattr -d com.apple.quarantine emoon-dsh-heme-darwin-arm64 2>/dev/null || true

# Demo-only procedure: run inside a fresh disposable HOME and never modify your existing ~/.dsh.
DEMO_HOME="$(mktemp -d "${TMPDIR:-/tmp}/emoon-dsh-demo.XXXXXX")"
mkdir -p "$DEMO_HOME/.dsh/profiles/desktop" "$DEMO_HOME/tmp"
cp emoon-dsh-heme-profile.patch.yml "$DEMO_HOME/.dsh/profiles/desktop/cordis.patch.yml"

HOME="$DEMO_HOME" TMPDIR="$DEMO_HOME/tmp" \
  DSH_HOME="$DEMO_HOME/.dsh" \
  DSH_DESKTOP_PRIMARY_RUNTIME_DIR="$DEMO_HOME/primary" \
  EMOON_USER_DATA_DIR="$DEMO_HOME/userdata" \
  DSH_TELEMETRY_DISABLED=1 \
  DSH_PRODUCT_ANALYTICS_OTLP_URL=http://127.0.0.1:9/v1/logs \
  ./emoon-dsh-heme-darwin-arm64

# After closing the demo: rm -rf "$DEMO_HOME"
```

- **Cache and self-extraction**: on macOS the launcher extracts the payload once into `$HOME/Library/Caches/emoon-pack/<payload-hash>` (validated by a marker file) and reuses that tree on later launches. Set `EMOON_PACK_CACHE_DIR` to relocate the cache, `EMOON_PACK_CACHE=0` to disable it, or `EMOON_PACK_TMPDIR` to force a fresh per-launch temporary extraction that is removed on exit (used by CI smoke and packaging tests). The app keeps its own DSH profile/session data under `HOME` (`~/.dsh`) and `EMOON_USER_DATA_DIR` if set.
- **Demo-only profile warning (important)**: with a brand-new default DSH profile, startup on the current pure-MoonBit engine is very slow (the host can take minutes and the UI may not become interactive promptly). The verified operation run and the CI smoke test therefore used the bundled profile patch. **Do not copy this patch into an existing `~/.dsh` profile or use it with real accounts, API keys, conversations, or repositories.** The patch disables 54 client plugins in addition to extending the gateway WebSocket heartbeat; this includes approval (`ui-approval`), secret masking (`ui-secret-mask`), user questions (`ui-user-questions`), tool UI (`ui-tool`), workspace files (`workspace-files`), terminal controller (`terminal-controller`), MCP manager (`mcp-manager`), and other optional panels. The security and data-protection impact of disabling these plugins has not been evaluated. Use it only inside a disposable `HOME` as shown above, and remove that directory after the demo. Without the patch, the current release may not reach an interactive UI promptly (see Known Limitations).
- **Network and scope**: DSH's Desktop Host runs locally and the renderer talks to it over a loopback WebSocket. The recorded run used an isolated `HOME` with telemetry disabled and no API key; real model inference through external services was not tested and is not claimed.
- **Linux x86_64**: the existing Linux DSH packaging path (`emoon #50`) remains a secondary target and is not part of this macOS-arm64 Pre-release.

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
- **Native rendering:** `gpui.mbt` (`v0.11.1`) renders the UI into a native Linux X11 or Wayland window (OpenGL ES / EGL) or macOS Apple Silicon window (AppKit / Metal) using system fonts.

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

- **Unmodified DeepSeek Harness Desktop on `heme` standalone (macOS arm64)**: DeepSeek Harness Desktop `0.3.0-rc.2` (`deepseek-ai/deepseek-harness@5cbf6b8d614020bb10f4c1343b0f26c61a40767f`) builds, packs, launches, and operates as a single macOS arm64 executable via the `v0.1.0-rc.3` Pre-release, with zero libnode/V8/QuickJS and zero C++ runtime findings on both runtime and packed binary. See the Demo section for the recorded operations and the limitations below.
- **Targets verified on `heme` standalone**: `app-dir-e0-vertical` (5/5 runs), unmodified `electron/minimal-repro` (`3a4fa9365b6278a7a4165295b1e667ddf479b53a`, 5/5 runs + single-binary zstd packed), unmodified Electron Fiddle `v0.39.0` (5/5 runs), unmodified Gitify `v8.3.0` (5/5 runs), and unmodified draw.io Desktop `v33.0.9` (5/5 runs on Linux x86_64).
- **Display & stability verification**: Native Wayland verified under headless Weston (`wayland-weston-linux`), plus 1,000-reload convergence verification (`pr2-reload-convergence-linux`).
- **Zero-dependency audit**: `scripts/audit_no_libnode.mjs` and `scripts/audit_no_cpp_runtime.mjs` enforce `0` prohibited `libnode`/V8/QuickJS and `0` C++ runtime findings (`libstdc++` / `libc++`) on both Linux x86_64 and macOS arm64 standalone/packed binaries.

## Known Limitations

- **DeepSeek Harness Desktop on macOS arm64 (experimental, `v0.1.0-rc.3`)**: startup on a fresh default profile is very slow and the UI may not become interactive promptly. The bundled profile patch is for the recorded demo only; it disables 54 plugins (including approval, secret masking, and user-question UI) and must not be used with an existing DSH profile or real data. Some labels are clipped (for example `Plu...`, `replaced tex`), opening the Add plugin detail page does not paint the detail page yet (only a trust banner appears over the plugin list), CPU usage stays high, and long sessions can hit the context heap limit (raised to 4 GiB). No real API key or external model inference was used or verified. Linux x86_64 DSH packaging remains a secondary target and is not included in the macOS arm64 Pre-release.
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
- [Native Wayland (Weston) CI Workflow](https://github.com/f4ah6o/emoon/actions/workflows/wayland-weston-ci.yml) — Headless Weston native Wayland launch and display verification on `gpui.mbt` `v0.11.1`.
- [macOS arm64 DSH Build & Verify Workflow](https://github.com/f4ah6o/emoon/actions/workflows/dsh-heme-release-macos.yml) and [Publish Workflow](https://github.com/f4ah6o/emoon/actions/workflows/dsh-heme-publish-macos.yml) — locked runtime build, unmodified DSH packaging, zero-dependency audits, cold/warm fresh-HOME smoke, and provenance-checked Pre-release publishing.
- [macOS arm64 DSH GIF Recorder](scripts/record_dsh_heme_gifs_macos.mjs) — reproducible real-OS-input recording with layout/screenshot verification and Host WebSocket round-trip checks.
- [1,000-Reload Convergence CI Workflow](https://github.com/f4ah6o/emoon/actions/workflows/pr2-reload-convergence.yml) — 1,000-cycle document reload memory and handle convergence regression test.
- [Target Application API Audit](docs/target-app-audit.md) — Electron API usage and compatibility analysis.
- [Visual Comparison](docs/visual-comparison.md) — Rendering comparisons and visual verification.
- [MoonBit Packaging Verification](docs/emoon-pack-linux-x64-verification.md) — The separately verified experimental MoonBit packaging implementation.

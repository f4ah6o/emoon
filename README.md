# emoon

`emoon` is an experimental hobby project that explores running unmodified Electron apps as a single executable on Linux and Apple Silicon Macs without bundling Chromium.

> **Disclaimer:** This is a personal hobby project, not a production-ready replacement for Electron.
> Automated tests can launch and run basic conversation flows with DeepSeek Harness Desktop, but full day-to-day operation of DeepSeek Harness has not been verified.
> Many Electron APIs, browser features, and interactive desktop workflows are still missing or untested.

## Demo

These recordings show DeepSeek Harness Desktop running on `emoon` without Chromium.

### macOS (Apple Silicon)

The experimental macOS renderer still clips some labels and overlaps controls.

![Settings navigation on macOS](docs/assets/emoon-macos-dsh-settings-operation.gif)

![Exploring plugins on macOS](docs/assets/emoon-macos-dsh-plugins-exploration.gif)

### Linux (X11)

#### Workspace & Settings Navigation

![DeepSeek Harness Desktop workspace and settings operation on emoon](docs/assets/emoon-dsh-settings-operation.gif)

#### Plugins View Exploration

![DeepSeek Harness Desktop plugins view exploration on emoon](docs/assets/emoon-dsh-plugins-exploration.gif)

## Concept

Electron makes cross-platform desktop apps easy to build, but shipping Chromium with every app adds significant distribution size and process overhead.
OS WebViews are smaller, but faithfully reproducing Electron's execution model, including synchronous `contextBridge` behavior across isolated JavaScript contexts, is difficult with standard WebView APIs.

`emoon` explores a third approach.

It replaces Chromium with a custom runtime written primarily in MoonBit, combining a trimmed static Node.js runtime, a lightweight HTML/CSS layout engine, and a native GPU window backend.

The goal is to take an unmodified Electron app and package it into a single self-extracting executable, while preserving compatibility with existing Electron application code.

## How It Works

```mermaid
flowchart TD
    app["Unmodified Electron App"]
    emoon["emoon (Electron API / IPC / contextBridge)"]

    app --> emoon

    subgraph runtime["JavaScript Runtime"]
        main["Main Process"]
        preload["Preload"]
        renderer["Renderer"]
        v8["Embedded Node.js / V8"]
        main --> v8
        preload --> v8
        renderer --> v8
    end

    emoon --> main
    emoon --> preload
    emoon --> renderer

    nodecute["nodecute"] -.->|Build time| v8

    renderer --> dom["DOM / CSS / Layout (crater-renderer)"]
    dom --> gpui["gpui.mbt (Native GPU Rendering)"]
    gpui --> x11["Linux X11 / EGL"]

    main --> child["Node.js Child Processes"]
    child --> default["Default: libnode"]
    child --> optional["Selected entries: node.mbt"]
```

`emoon` turns an unmodified Electron app into a single binary through three layers.

### 1. JavaScript Runtime and Electron Compatibility

A trimmed static Node.js library (`libnode`) built with [`nodecute`](https://github.com/f4ah6o/nodecute) provides the embedded Node.js/V8 runtime.

The application's main process, preload scripts, and renderer JavaScript run in isolated execution environments.
`emoon` supplies a compatibility layer for core Electron APIs, including IPC, `contextBridge`, and a virtual `electron` module, allowing existing application code to boot without source modifications.

By default, Node.js child processes also use the embedded `libnode` runtime.

An experimental MoonBit-based Node.js runtime ([`node.mbt`](https://github.com/f4ah6o/node.mbt)) can optionally run selected child processes, such as the DeepSeek Harness Desktop Host.
The main process, preload scripts, and renderer continue to use the embedded Node.js/V8 runtime.

### 2. Lightweight CSS Layout and Native GPU Rendering

`emoon` uses a custom rendering pipeline built around the Crater ecosystem and [`gpui.mbt`](https://github.com/gpui-mbt/gpui.mbt).

- **DOM and layout:** `mizchi/crater-renderer` and related Crater packages handle DOM representation, CSS processing, and layout computation.
- **Display list:** `emoon` converts layout and painting results into rendering commands.
- **Native rendering:** `gpui.mbt` renders the UI into a native Linux X11 window using OpenGL ES / EGL and system fonts.

This allows `emoon` to render application interfaces without embedding Chromium or relying on an OS WebView.

### 3. Single-File Self-Extracting Executable

The current Linux packaging pipeline compresses the unmodified Electron application files with zstd and appends them to the compiled `emoon` runtime binary.

```mermaid
flowchart LR
    runtime["emoon Runtime"]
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

On first launch, the executable extracts the application payload into `$XDG_CACHE_HOME/emoon/packed-v1` or `~/.cache/emoon/packed-v1`.

Subsequent launches verify the payload and cached files using SHA-256 integrity checks and reuse the existing cache without extracting everything again.

The application can be distributed as a single executable, although additional disk space is required for the extracted files.

## Ecosystem Repositories

| Repository | Role |
| --- | --- |
| [`f4ah6o/emoon`](https://github.com/f4ah6o/emoon) | Electron compatibility layer, runtime integration, rendering pipeline, and single-binary packaging |
| [`f4ah6o/heme`](https://github.com/f4ah6o/heme) | Pure MoonBit JavaScript engine used by the standalone zero-`libnode` runtime path (`scripts/build_emoon_heme.mjs`) |
| [`f4ah6o/bmoon`](https://github.com/f4ah6o/bmoon) | Underlying MoonBit JavaScript engine substrate used by `heme` |
| [`f4ah6o/nodecute`](https://github.com/f4ah6o/nodecute) | Selective static `libnode` builder that removes unused Node.js subsystems |
| [`f4ah6o/node.mbt`](https://github.com/f4ah6o/node.mbt) | Experimental MoonBit-based Node.js runtime for selected child processes |
| [`f4ah6o/qute`](https://github.com/f4ah6o/qute) | Experimental QuickJS ahead-of-time compiler project for `node.mbt` (design stage) |
| [`gpui-mbt/gpui.mbt`](https://github.com/gpui-mbt/gpui.mbt) | Native GPU windowing and text rendering backend |

### Optional compiler development

`qute` is the fifth ecosystem repository. It can be checked out alongside the four repositories managed by [the workspace bootstrap script](scripts/bootstrap_workspace.sh). From the workspace root, run

```sh
git clone https://github.com/f4ah6o/qute.git
```

The existing `moon.work` and [integration lock](integration.lock.json) stay unchanged. Config A and Config B both build without qute. The planned compiler targets functions executed by `node.mbt`. The main process, preload and renderer still run on V8.

## Prerequisites

You do not need to install Node.js, Electron, MoonBit, or the application's source tree to run a packed executable.

However, `emoon` is not a zero-dependency static binary.

Running a packed executable currently requires:

- Linux on x86_64.
- An X11 display environment.
- Standard Linux desktop shared libraries, including X11, EGL/GLESv2, xkbcommon, Pango, Fontconfig, OpenSSL, zstd, and glibc.
- A writable user cache directory (`~/.cache` or `$XDG_CACHE_HOME`) with sufficient free space for the extracted application and permission to execute extracted binaries.

A dedicated GPU is not required for the automated test environment.
Software rendering through Mesa is also used during verification.

## Comparing desktop behavior on Linux

[emoon Pair](scripts/pair/README.md) replays the same X11 input against an Electron app and its emoon build. It records paired screenshots, element bounds, movement and scroll offsets. Use the included nested-scroll example, the existing text-editing fixture, or a JSON scenario for your own app. The DeepSeek Harness example keeps its setup and selectors separate from the runner.

The runner needs a real-libnode build of emoon. Its frame diagnostics are opt-in. Run the JavaScript tests with Node 22.18 or later.

```sh
cd scripts/pair
npm ci
npm test
node cli.mjs check --scenario examples/scroll.json
```

## Current Status

The primary compatibility target is [DeepSeek Harness Desktop](https://github.com/deepseek-ai/deepseek-harness).

Automated verification has successfully packaged and exercised an unmodified version of DeepSeek Harness Desktop using two runtime configurations.

| | Config A (Default) | Config B (Experimental) |
| --- | --- | --- |
| Main process | Embedded Node.js/V8 | Embedded Node.js/V8 |
| Preload and renderer | V8 | V8 |
| Standard Node.js child processes | `libnode` | `libnode` |
| DeepSeek Harness Desktop Host | `libnode` | `node.mbt` |
| Packed executable size | ~332 MiB | ~340 MiB |
| Automated launch | Passed | Passed |
| Automated multi-turn conversation | Passed | Passed |
| Restart and child-process exit checks | Passed | Passed |

These results are from a [pinned release candidate verification run](https://github.com/f4ah6o/emoon/actions/runs/51622193615) on Linux x86_64 using Xvfb.
They describe the specific application and runtime revisions recorded in the [verification manifests](adoption/rc-main/README.md).

The conversation tests use a controlled local mock API.
They do not establish compatibility with live DeepSeek API sessions or guarantee normal day-to-day operation.

The executable sizes include the application's own assets and dependencies.
Actual distribution sizes vary by application and build configuration.

### Standalone `f4ah6o/heme` Runtime (Partial Migration)

`emoon` also includes a standalone pure-MoonBit JavaScript runtime built with [`f4ah6o/heme`](https://github.com/f4ah6o/heme) (`node scripts/build_emoon_heme.mjs`), running Main, Preload, and Renderer in three isolated `heme` contexts with zero runtime dependency on `libnode`, V8, QuickJS, `nodecute`, or external `node`/`electron` binaries.

Verified in the [Heme Standalone Verification Workflow](https://github.com/f4ah6o/emoon/actions/workflows/e1-heme-renderer.yml) (run [`52802516483`](https://github.com/f4ah6o/emoon/actions/runs/52802516483)):

- **Targets verified on `heme` standalone**: `app-dir-e0-vertical` (5/5 runs), unmodified `electron/minimal-repro` (`3a4fa9365b6278a7a4165295b1e667ddf479b53a`, 5/5 runs + single-binary zstd packed), and unmodified Electron Fiddle `v0.39.0` (5/5 runs on Linux x86_64).
- **Zero-dependency footprint**: Linux x86_64 standalone runtime `11.40 MiB` (16 OS shared libraries only; `0` prohibited `libnode`/V8/QuickJS findings vs `11` categories detected on the `libnode` positive control); macOS arm64 standalone runtime `9.75 MiB` and packed `e0-vertical` `9.92 MiB` (Apple system frameworks/dylibs only, `0` prohibited findings).
- **Linux x86_64 ABBA & long-run checks**: vs `libnode` (`80.78 MiB` -> `11.40 MiB`, `-85.88%`), `launchToFirstFrameMs` p50 `318.31 ms` -> `213.17 ms` (`0.67x`), `peakRssKb` p50 `190,808 kB` -> `147,186 kB` (`0.77x`), 1,000x reload `40.45 kB/cycle` with bounded live context/handle/host-function/cache counters, and 3x no-op steady-state idle runs at `0 kB` drift.
- **Why `libnode` remains active for DeepSeek Harness Desktop**: Unmodified DeepSeek Harness Desktop (`5cbf6b8d614020bb10f4c1343b0f26c61a40767f`) currently fails to boot on `heme` standalone (`SyntaxError: Unexpected identifier 'fs'` when loading its bundled ESM entry `resources/app/lib/main.js`) because `heme_main_host.mbt` does not yet support Main-process ESM (`import` / `"type": "module"`). Config A/B (`libnode`) therefore remains the default for DeepSeek Harness Desktop until Main-process ESM and remaining Node/Electron API gaps are closed.

## Known Limitations

### Everyday Usage

Full interactive use of DeepSeek Harness Desktop has not been verified.

Areas requiring further validation include:

- Live API sessions.
- Clipboard operations and copy/paste.
- Settings persistence.
- Keyboard shortcuts and focus management.
- Complex user interactions.
- Long-running stability and recovery.

### Startup Performance

Cold and warm startup performance remains an area of active optimization.
Startup is still slow for an everyday desktop application.

The self-extracting distribution also introduces extraction and integrity verification costs.

A comprehensive, reproducible head-to-head benchmark against official Electron has not yet been established for the current DeepSeek Harness Desktop configuration.

### Distribution Size and Native Dependencies

Removing Chromium does not automatically guarantee a smaller application distribution.

The runtime still statically links a trimmed Node.js library (`libnode`) and dynamically links standard Linux system libraries.
Application assets, bundled dependencies, and optional runtime helpers also contribute to the final executable size.

The extracted application requires additional disk space beyond the size of the distributed executable.

### Browser and Electron Compatibility

Because `emoon` uses a custom DOM/CSS rendering pipeline, compatibility with modern browser features remains incomplete.

Examples of areas with limited support or insufficient verification include:

- CSS Grid and Flexbox edge cases.
- `contenteditable` and rich text editing.
- Selection and Range APIs.
- Canvas and WebGL.
- Web Workers.
- Accessibility.
- Complex browser event handling.
- Electron APIs beyond the currently tested subset.

### Application Coverage

Verification has focused primarily on DeepSeek Harness Desktop.

Running arbitrary unmodified Electron applications without application-specific workarounds remains an open goal.

### Node.js Compatibility

The optional `node.mbt` runtime is experimental and does not provide complete upstream Node.js compatibility.

The pinned verification baseline accepts a documented set of known behavioral differences.
It is currently intended for selected child-process workloads.

### Japanese IME

Real desktop Japanese IME input has not yet been verified.

Automated adapter, protocol, and direct text input tests under Xvfb do not establish compatibility with an actual OS input method.

### Platform Support

`libnode`-based single-binary packaging (including DeepSeek Harness Desktop) is currently supported on Linux x86_64 only.

The standalone `f4ah6o/heme` runtime and single-binary packaging path are verified on both Linux x86_64 and Apple Silicon macOS (experimental).

## Documentation and Verification

- [Linux Build and Packaging Guide](docs/linux-packed-runtime.md) — Building the runtime, packaging applications, and understanding cache behavior.
- [Release Candidate Verification Manifests](adoption/rc-main/README.md) — Pinned repository revisions, verification scope, and known compatibility differences.
- [Delivery Verification Workflow](https://github.com/f4ah6o/emoon/actions/workflows/dsh-delivery-verify.yml) — Automated packaging and end-to-end verification.
- [Heme Standalone Verification Workflow](https://github.com/f4ah6o/emoon/actions/workflows/e1-heme-renderer.yml) — Zero-`libnode` Linux x86_64 & macOS arm64 standalone/single-binary, ABBA, 1,000x reload, and Electron Fiddle verification.
- [Target Application API Audit](docs/target-app-audit.md) — Electron API usage and compatibility analysis.
- [Visual Comparison](docs/visual-comparison.md) — Rendering comparisons and visual verification.
- [MoonBit Packaging Verification](docs/emoon-pack-linux-x64-verification.md) — The separately verified experimental MoonBit packaging implementation.

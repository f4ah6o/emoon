# emoon

Lightweight, single-binary Electron-compatible runtime written in Pure MoonBit.

Instead of bundling Chromium (~120–150+ MB uncompressed / ~80–100 MB zipped) or relying on OS WebViews (which cannot implement synchronous `contextBridge` with isolated JS realms), `emoon` composes three Pure MoonBit building blocks into one native binary:

- **`dowdiness/js_engine`**: Three isolated JS Agents/Realms (`main`, `preload`, `page`) running in-process, enabling genuine synchronous `contextBridge.exposeInMainWorld` with frozen clones, primordial isolation, caller-realm `Error` propagation, multi-realm timers (`setTimeout`/`setInterval`/`Date.now`), ES module loading from embedded bundles, and `ipcMain`/`ipcRenderer` messaging.
- **`mizchi/crater-renderer` (`crater`)**: HTML/CSS parsing, layout, and `PaintNode` generation.
- **`f4ah6o/gpui` (`gpui.mbt`)**: Cross-OS GPU `WindowView` and `SceneSnapshot` rendering + pointer hit-testing across macOS (AppKit + Metal), Linux (Wayland / X11 + EGL/GLESv2), and Windows (Win32 + D3D11).

## Package Layout

- `assets/` — In-memory embedded asset bundle, filesystem directory loader (`fs_loader.mbt`), `stretchly_demo_bundle()`, unmodified Stretchly v1.22.1 `miniBreak` bundle (`stretchly_real_bundle.mbt`), and Gitify v8.3.0 `window.gitify` compatibility bundle (`gitify_compat_bundle.mbt`).
- `electron/` — 3-realm Electron runtime (`app`, `BrowserWindow`, `ipcMain`, `ipcRenderer`, `contextBridge.exposeInMainWorld`, multi-realm `TimerScheduler`, HTML/ESM loader `html_loader.mbt`, and live DOM bridge).
- `paint_bridge/` — Converts Crater `PaintNode` trees into `gpui.mbt` `SceneSnapshot` primitives (quads, borders, text), logical-coordinate `HitEntry` tables (`hit_test_id`), and standalone SVG + layout JSON visual snapshots (`snapshot_svg.mbt`).
- `host/` — Portable `gpui.mbt` `@app.WindowView` (`ElectronWindowView`), `run_on_backend`, and shared CLI bundle selector (`cli.mbt`: default `--stretchly-real`, `--stretchly-dir <path>`, `--gitify`, `--demo`).
  - `host/macos/` — Native macOS AppKit + Metal runner (`@macos_app.run_main_window`).
  - `host/linux_wayland/` — Native Linux Wayland + EGL/GLESv2 runner (`@ubuntu.Host`).
  - `host/linux_x11/` — Native Linux X11 + EGL/GLESv2 runner (`@x11.Host`).
  - `host/windows/` — Native Windows Win32 + D3D11 runner (`@windows_app.run_main_window`).
- `cmd/` — Single-binary executables:
  - `cmd/demo/` — Headless cross-platform scripted smoke binary (supports `--stretchly-real`, `--stretchly-dir <path>`, `--gitify`, `--demo`).
  - `cmd/pack/` — Pure MoonBit single-binary asset packer (packs an app directory into an embedded `.mbt` bundle).
  - `cmd/bench/` — Single-binary benchmark embedding unmodified Stretchly v1.22.1 `miniBreak` HTML/CSS/ESM assets.
  - `cmd/snapshot/` — Pure MoonBit visual snapshot CLI exporting `.svg`, `.json` (layout/a11y tree), and `.html` for VRT / `mizchi/vlmkit`.
  - `cmd/demo_macos/` — Real macOS GPU window binary (defaults to unmodified Stretchly v1.22.1; supports `--gitify`, `--stretchly-dir`, `--demo`).
  - `cmd/demo_linux/` — Real Linux Wayland GPU window binary.
  - `cmd/demo_x11/` — Real Linux X11 GPU window binary.
  - `cmd/demo_windows/` — Real Windows GPU window binary.
- `docs/target-app-audit.md` — Verified source-code API audit of `cassidoo/todometer` v3.0.3, `hovancik/stretchly` v1.22.1, and `gitify-app/gitify` v8.3.0.
- `docs/benchmark-vs-electron.md` — Bundle size and performance comparison of emoon (unmodified Stretchly v1.22.1 `miniBreak`) vs. Electron baselines.
- `docs/visual-comparison.md` — Visual screen comparison (`emoon` vs. headless Chromium 156) and `mizchi/vlmkit` integration guide.

## Build, Test & Run

```sh
# Type-check all packages including macOS / Linux Wayland / Linux X11 / Windows runners
moon check --target native

# Run portable unit & end-to-end tests (works on any OS without GUI headers)
moon test --target native -p f4ah6o/emoon/assets -p f4ah6o/emoon/paint_bridge -p f4ah6o/emoon/electron -p f4ah6o/emoon/host

# Build & run headless single-binary benchmark or visual snapshot exporter
moon build --target native --release cmd/bench
moon run --target native --release cmd/bench
moon run --target native cmd/snapshot -- --stretchly-real --tick-ms 2000 --out /tmp/emoon-stretchly
moon run --target native cmd/snapshot -- --gitify --out /tmp/emoon-gitify

# Run in a real OS GPU window on your host OS (default: unmodified Stretchly v1.22.1; pass --gitify for Gitify)
moon run --target native cmd/demo_macos    # macOS (AppKit + Metal)
moon run --target native cmd/demo_linux    # Linux (Wayland + EGL/GLESv2)
moon run --target native cmd/demo_x11      # Linux (X11 + EGL/GLESv2)
moon run --target native cmd/demo_windows  # Windows (Win32 + D3D11)
```

## Verified Results (`x86_64-linux`, `moon 0.1.20261207`)

- **Check**: `moon check --target native` passes with **0 errors / 0 warnings** across all packages.
- **Tests**: **15/15 passed** (`assets`, `paint_bridge`, `electron` including unmodified Stretchly v1.22.1 ESM & Gitify v8.3.0 `window.gitify` E2E tests, and `host`).
- **Single native binary size** (`cmd/bench`, unmodified Stretchly v1.22.1 `miniBreak` embedded): **8.96 MiB** unstripped / **7.44 MiB** stripped / **2.88 MiB** `gzip -9` (`ldd`: `libc.so.6` and `libm.so.6` only).
- **Performance & Memory (`--release --once`)**: **80.34 ms** cold startup to first frame (`73 ms` boot + `2 ms` render), **0.60 ms/frame** steady-state Crater+GPUI render, **15.42 MiB** single-instance peak RSS. See [`docs/benchmark-vs-electron.md`](docs/benchmark-vs-electron.md).
- **Visual Comparison vs. Chromium 156**: Gitify v8.3.0 aligns within 1–4 px with single-side borders and rounded corners (MAE `3.07/255`, exact `#0d1117` BG); unmodified Stretchly v1.22.1 resolves `85vh`/`10vh` via `paint_bridge/css_viewport.mbt` so all 4 text blocks and `<progress>` render in-viewport (`17` hits, exact `#478484` BG). See [`docs/visual-comparison.md`](docs/visual-comparison.md).

> **Upstream `f4ah6o/gpui@0.10.6` notes**:
> 1. On `moon 0.1.20261207`, `f4ah6o/gpui/script/macos_text_prebuild.mbtx` needs `----` frontmatter around its `import { ... }` block.
> 2. Building the Linux Wayland/X11 native binaries links `f4ah6o/gpui/platform/linux_text`, which expects `pangoft2 >= 1.50`, `fontconfig`, `wayland`/`x11` + `EGL`/`GLESv2`/`xkbcommon` dev libraries and `gpui`'s `script/linux_text_cc.sh` wrapper.

## v0.2 Architecture (Generic Electron Runtime: `libnode` + Crater + Rust GPUI)

For running full, unmodified Electron applications (using DeepSeek Harness Desktop as a reference PoC while keeping the runtime 100% app-agnostic), `emoon` v0.2 adds a clean, zero-double-link product stack alongside the legacy Pure MoonBit comparison packages:

- `native/libnode_shim/` & `libnode_ffi/` — C ABI shim for statically linked `libnode` (`v24.22.3` via `scripts/build_libnode.mbtx` or `flake.nix`), supporting `ELECTRON_RUN_AS_NODE=1` CLI child mode, dedicated Main Node thread, and per-window V8-only Isolates (`Preload` / `Renderer` contexts + `contextBridge`).
- `native/gpui_ffi/` & `gpui_rs/` — Panic-safe Rust C ABI staticlib for native windowing, 48-byte `DisplayList` + UTF-8 text pool submission, IME state, clipboard, nativeTheme, and headless RGBA8 capture.
- `display_list/` — Backend-agnostic Crater → Rust GPUI `DisplayList` encoder and dirty-flag synchronous `LiveDomLayout::get_bounding_client_rect` (zero `gpui.mbt` dependency).
- `electron_v2/` — Generic Electron runtime (`resolve_app_manifest`, `verify_manifest_json`, `ScopedSessionAuth`, `IpcRouter`, `protocol_router`, `network_guard`, `DomImeState`, virtual `electron` ESM/CJS module, sandboxed Preload CJS runtime, and React 19 Renderer DOM bootstrap).
- `cmd/emoon/` — Generic single-binary entrypoint (`--self-test`, `--dump-rgba <path>`, `--verify-manifest <manifest.json>`, and pre-GUI `ELECTRON_RUN_AS_NODE=1` dispatch).
- `targets/deepseek-harness/` — Isolated DeepSeek Harness Desktop PoC baseline & Host IPC contract suite (`pin_baseline.mjs`, `gate2_host_ipc.mjs`).
- `flake.nix` — Reproducible Nix `devShell` and cacheable `packages.libnode-static` derivation.


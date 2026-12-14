# emoon

Lightweight, single-binary Electron-compatible runtime written in Pure MoonBit.

Instead of bundling Chromium (~150–300 MB) or relying on OS WebViews (which cannot implement synchronous `contextBridge` with isolated JS realms), `emoon` composes three Pure MoonBit building blocks into one native binary:

- **`dowdiness/js_engine`**: Three isolated JS Agents/Realms (`main`, `preload`, `page`) running in-process, enabling genuine synchronous `contextBridge.exposeInMainWorld` with frozen clones, primordial isolation, caller-realm `Error` propagation, and `ipcMain`/`ipcRenderer` messaging.
- **`mizchi/crater-renderer` (`crater`)**: HTML/CSS parsing, layout, and `PaintNode` generation.
- **`f4ah6o/gpui` (`gpui.mbt`)**: Cross-OS GPU `WindowView` and `SceneSnapshot` rendering + pointer hit-testing across macOS (AppKit + Metal), Linux (Wayland / X11 + EGL/GLESv2), and Windows (Win32 + D3D11).

## Package Layout

- `assets/` — In-memory embedded asset bundle (`main.js`, `preload.js`, `index.html`, `renderer.js`, CSS) and shared `stretchly_demo_bundle()`.
- `electron/` — 3-realm Electron runtime (`app`, `BrowserWindow`, `ipcMain`, `ipcRenderer`, `contextBridge.exposeInMainWorld`, and tamper-resistant live DOM bridge).
- `paint_bridge/` — Converts Crater `PaintNode` trees into `gpui.mbt` `SceneSnapshot` primitives (quads, borders, text) and a logical-coordinate `HitEntry` table (`hit_test_id`).
- `host/` — Portable `gpui.mbt` `@app.WindowView` (`ElectronWindowView`) and `run_on_backend` helper wiring clicks, `Resized`, `ScaleChanged`, and `Escape` close into Crater → GPUI repaints.
  - `host/macos/` — Native macOS AppKit + Metal runner (`@macos_app.run_main_window`).
  - `host/linux_wayland/` — Native Linux Wayland + EGL/GLESv2 runner (`@ubuntu.Host`).
  - `host/linux_x11/` — Native Linux X11 + EGL/GLESv2 runner (`@x11.Host`).
  - `host/windows/` — Native Windows Win32 + D3D11 runner (`@windows_app.run_main_window`).
- `cmd/` — Single-binary executables sharing `@assets.stretchly_demo_bundle()`:
  - `cmd/demo/` — Headless cross-platform scripted smoke binary (zero GUI dependencies).
  - `cmd/demo_macos/` — Real macOS GPU window binary.
  - `cmd/demo_linux/` — Real Linux Wayland GPU window binary.
  - `cmd/demo_x11/` — Real Linux X11 GPU window binary.
  - `cmd/demo_windows/` — Real Windows GPU window binary.
- `docs/target-app-audit.md` — Verified source-code API audit of `cassidoo/todometer` v3.0.3, `hovancik/stretchly` v1.22.1, and `gitify-app/gitify` v8.3.0.

## Build, Test & Run

```sh
# Type-check all packages including macOS / Linux Wayland / Linux X11 / Windows runners
moon check --target native

# Run portable unit & end-to-end tests (works on any OS without GUI headers)
moon test --target native -p f4ah6o/emoon/paint_bridge -p f4ah6o/emoon/electron -p f4ah6o/emoon/host

# Build & run headless single-binary PoC
moon build --target native --release cmd/demo

# Run in a real OS GPU window on your host OS
moon run --target native cmd/demo_macos    # macOS (AppKit + Metal)
moon run --target native cmd/demo_linux    # Linux (Wayland + EGL/GLESv2)
moon run --target native cmd/demo_x11      # Linux (X11 + EGL/GLESv2)
moon run --target native cmd/demo_windows  # Windows (Win32 + D3D11)
```

## Verified PoC Results (`x86_64-linux`, `moon 0.1.20261207`)

- **Check**: `moon check --target native` passes with **0 errors / 0 warnings** across all packages (including all 4 OS runners).
- **Tests**: **4/4 passed** (`paint_bridge`, `electron`, `host` E2E click→repaint, `run_on_backend` HiDPI `ScaleChanged` + `Escape` close).
- **Headless single native binary size** (`cmd/demo`): **8.9 MB** unstripped / **7.4 MB** stripped (`ldd`: `libc.so.6` and `libm.so.6` only).

> **Upstream `f4ah6o/gpui@0.10.6` notes**:
> 1. On `moon 0.1.20261207`, `f4ah6o/gpui/script/macos_text_prebuild.mbtx` needs `----` frontmatter around its `import { ... }` block.
> 2. Building the Linux Wayland/X11 native binaries links `f4ah6o/gpui/platform/linux_text`, which expects `pangoft2 >= 1.50`, `fontconfig`, `wayland`/`x11` + `EGL`/`GLESv2`/`xkbcommon` dev libraries and `gpui`'s `script/linux_text_cc.sh` wrapper.

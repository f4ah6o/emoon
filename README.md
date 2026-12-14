# emoon

Lightweight, single-binary Electron-compatible runtime written in Pure MoonBit.

Instead of bundling Chromium (~150–300 MB) or relying on OS WebViews (which cannot implement synchronous `contextBridge` with isolated JS realms), `emoon` composes three Pure MoonBit building blocks into one native binary:

- **`dowdiness/js_engine`**: Three isolated JS Agents/Realms (`main`, `preload`, `page`) running in-process, enabling genuine synchronous `contextBridge.exposeInMainWorld` with frozen clones, primordial isolation, caller-realm `Error` propagation, and `ipcMain`/`ipcRenderer` messaging.
- **`mizchi/crater-renderer` (`crater`)**: HTML/CSS parsing, layout, and `PaintNode` generation.
- **`f4ah6o/gpui` (`gpui.mbt`)**: Cross-OS GPU `WindowView` and `SceneSnapshot` rendering + pointer hit-testing.

## Package Layout

- `assets/` — In-memory embedded asset bundle (`main.js`, `preload.js`, `index.html`, `renderer.js`, CSS) baked directly into the native binary.
- `electron/` — 3-realm Electron runtime (`app`, `BrowserWindow`, `ipcMain`, `ipcRenderer`, `contextBridge.exposeInMainWorld`, and tamper-resistant live DOM bridge).
- `paint_bridge/` — Converts Crater `PaintNode` trees into `gpui.mbt` `SceneSnapshot` primitives (quads, borders, text) and a logical-coordinate `HitEntry` table (`hit_test_id`).
- `host/` — `gpui.mbt` `@app.WindowView` implementation wiring pointer clicks → Crater hit-test → DOM click → synchronous `contextBridge` → `ipcMain` → Crater re-layout → GPUI repaint.
- `cmd/demo/` — Stretchly-inspired break-window PoC compiled as a single native executable.
- `docs/target-app-audit.md` — Verified source-code API audit of `cassidoo/todometer` v3.0.3, `hovancik/stretchly` v1.22.1, and `gitify-app/gitify` v8.3.0.

## Verified PoC Results (`x86_64-linux`, `moon 0.1.20261207`)

```sh
moon check --target native
moon test --target native
moon build --target native --release cmd/demo
```

- **Tests**: `3/3` passed (`paint_bridge`, `electron`, `host` end-to-end GPUI click→repaint).
- **Single native binary size** (`cmd/demo`): **8.9 MB** unstripped / **7.4 MB** stripped.
- **Shared library dependencies (`ldd`)**: `libc.so.6` and `libm.so.6` only (zero Chromium, zero WebKit/WebView, zero Node.js).
- **Demo output**:
  ```text
  [emoon] initial frame: title="Stretchly (emoon single-binary PoC)" quads=3 texts=2 hits=6
  [emoon] after click (renders=2): <!doctype html><html><body style="margin:0; padding:24px; background:#1e1e2e;"><div id="card" style="width:560px; height:280px; padding:24px; background:#313244;"><div id="heading" style="width:480px; height:32px; color:#cdd6f4; font-size:20px;">Postponed #1 - 5:00</div><div id="postpone-btn" style="width:180px; height:44px; margin-top:24px; background:#89b4fa; color:#11111b;">Postpone 5m</div></div></body></html>
  ```

> **Toolchain note (`moon 0.1.20261207`)**: `f4ah6o/gpui@0.10.6`'s `script/macos_text_prebuild.mbtx` predates the `----` frontmatter requirement introduced in `moon 0.1.20261207`. Updating that prebuild script in `f4ah6o/gpui` to wrap its `import { ... }` block in `----` resolves native builds/tests on newer `moon` releases.

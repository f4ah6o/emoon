# emoon vs. Electron Benchmark (Unmodified Stretchly v1.22.1 `miniBreak`)

This document compares **emoon** (single-binary native MoonBit build embedding unmodified Stretchly v1.22.1 `miniBreak` assets) against **Electron** baselines (Stretchly v1.22.1 targets `electron: ^45.7.0`).

## What Was Bundled Unmodified

Using `cmd/pack` (Pure MoonBit asset packer), 11 unmodified files from Stretchly v1.22.1 (`BSD-2-Clause`) were embedded verbatim into `assets/stretchly_real_bundle.mbt` (31,480 bytes of Stretchly assets + 3,336 bytes of emoon host bridge = 34,816 bytes total):

- `miniBreak.html` (1,676 B)
- `css/normalize.css` (6,138 B), `css/color-scheme.css` (2,527 B), `css/commons.css` (9,545 B), `css/break.css` (2,978 B)
- `miniBreak-renderer.js` (6,039 B)
- 5 ES modules imported directly by `miniBreak-renderer.js`: `platform.js` (235 B), `utils/htmlTranslate.js` (607 B), `utils/breakHealthEffect.js` (1,053 B), `utils/breakBackground.js` (489 B), `utils/runOnce.js` (195 B)

All 6 JS/ESM files execute verbatim inside `emoon`'s 3-realm `dowdiness/js_engine` runtime (`main_realm`, `preload_realm`, `page_realm`), including relative ES module resolution, `async window.onload`, `HtmlTranslate`, `setInterval(..., 100)` countdown updates, and `#postpone` click handling via `runOnce` + synchronous `contextBridge` + `ipcRenderer.invoke`.

## Measured emoon Metrics vs. Electron Baselines

| Metric | emoon (`cmd/bench`, `--release`, Linux x86_64) | Electron Baseline (Stretchly v1.22.1 / Electron) | Ratio / Notes |
| --- | --- | --- | --- |
| Single binary (unstripped) | **8.96 MiB** (`9,398,088 B`) | ~120–150+ MB uncompressed Chromium + Node.js | **~13–17x smaller** |
| Single binary (`strip`ped) | **7.44 MiB** (`7,801,608 B`) | ~120–150+ MB uncompressed | **~16–20x smaller** |
| Compressed distributable (`gzip -9`) | **2.88 MiB** (`3,018,591 B`) | ~80–100 MB zipped (Electron official docs) | **~28–35x smaller** |
| Dynamic shared libraries (`ldd`) | **2** (`libc.so.6`, `libm.so.6`) | Chromium, V8, Node.js, ICU, GTK/NSS/etc. | Self-contained binary |
| Cold startup to first frame (`--once`) | **80.34 ms** wall-clock (`73 ms` boot + `2 ms` render) | ~500–1,500+ ms typical cold launch | **~6–18x faster** |
| Steady-state boot (20x avg) | **67.20 ms** | N/A | 3-realm init + ESM load |
| Crater + GPUI scene render (50x avg) | **0.60 ms / frame** | GPU compositor frame (~1–16 ms) | Headless `SceneSnapshot` |
| `setInterval(100ms)` tick + repaint (50x avg) | **4.68 ms / tick** (`234 ms` / 50 ticks) | Chromium timer + repaint | Full DOM serialize + Crater layout |
| Click IPC roundtrip (`#postpone`) | **< 1 ms** (`0 ms` measured) | Multi-process IPC hop | In-process cross-realm bridge |
| Single-instance Peak RSS (`ru_maxrss`) | **15.42 MiB** (`15,788 KiB`) | ~100–300 MB idle multi-process RSS | **~6–19x lower** |

## Scope & Fairness Caveats

To keep the comparison transparent, note the following scope differences:

1. **Headless `SceneSnapshot` vs. Live OS GPU Window**: `cmd/bench` measures the complete JS/ESM runtime, DOM mutation, Crater CSS layout/paint tree, and `gpui.mbt` `SceneSnapshot` generation without attaching a live X11/Wayland/Metal/DX12 GPU driver surface. Attaching a real OS window (`cmd/demo_macos`, `cmd/demo_linux`, `cmd/demo_x11`, `cmd/demo_windows`) adds OS GPU driver RSS and platform library links.
2. **Focused Screen Slice vs. Full Stretchly Distribution**: The packed bundle embeds Stretchly's unmodified `miniBreak` screen (11 files, 31.5 KB) with a minimal emoon `main`/`preload` host bridge. Stretchly's full `app/` directory is 88 MB largely due to 64 MB of bundled Noto font files (`app/css/fonts/`) and multi-locale JSON/audio assets; shipping those static assets would add the same byte count to either runtime.
3. **Electron Reference Figures**: Electron's ~80–100 MB zipped baseline is cited from the official Electron documentation ("Why Electron"), and the ~120–150 MB uncompressed / ~100–300 MB idle RAM ranges reflect standard Chromium + Node.js desktop app baselines rather than a live Electron binary execution inside this headless sandbox.

## Reproducing

```bash
# Re-pack unmodified Stretchly assets (optional, already committed in assets/stretchly_real_bundle.mbt)
moon run --target native cmd/pack -- \
  --dir /path/to/stretchly/app \
  --out assets/stretchly_real_bundle.mbt \
  --fn stretchly_real_bundle \
  --only "miniBreak.html,css/normalize.css,css/color-scheme.css,css/commons.css,css/break.css,miniBreak-renderer.js,platform.js,utils/htmlTranslate.js,utils/breakHealthEffect.js,utils/breakBackground.js,utils/runOnce.js" \
  --stretchly-bridge

# Build release single binary and run benchmark
moon build --target native --release cmd/bench
moon run --target native --release cmd/bench
moon run --target native --release cmd/bench -- --once
```

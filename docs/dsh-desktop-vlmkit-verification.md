# DeepSeek Harness Desktop — Visual Fidelity & `mizchi/vlmkit` Verification

This document records the rendering-pipeline fixes added for running `deepseek-ai/deepseek-harness` (`apps/desktop`) on `emoon` and the repeatable visual verification workflow using [`mizchi/vlmkit`](https://github.com/mizchi/vlmkit) and `scripts/vlmkit_diff.mbtx`.

## 1. Visual Fidelity Fixes (App-Agnostic)

Inspecting `deepseek-ai/deepseek-harness` (`apps/desktop/renderer/welcome.html`, `welcome.css`, `assets/window-material.css`, and the workspace web shell) surfaced four generic rendering gaps in `emoon`:

1. **CSS Preparation (`css_prepare/css.mbt`)**
   - Strips inactive `@media (prefers-color-scheme: dark)` blocks and skips dark-mode theme selectors (`[data-ds-dark-theme]`, `[data-theme="dark"]`, `.dark`) during CSS custom property collection so light-mode tokens (`--dsw-alias-label-primary`, `--dsw-desktop-window-tint`, etc.) are not overwritten.
   - Resolves CSS Color 5 `light-dark(light, dark)` to the active light branch.
   - Evaluates `color-mix(in srgb, <c1> [p1%], <c2> [p2%])` (including `transparent`, `rgb(...)`, and nested `var(...)`).
   - Normalizes CSS Color 4 formats (`#RRGGBBAA`, `#RGBA`, and space-separated `rgb(r g b)` / `rgb(r g b / a)`) into `rgba(r, g, b, a)` compatible with Crater.

2. **Display List Bridge (`display_list/crater_to_gpui.mbt`)**
   - Skips hidden / zero-opacity nodes (`node.paint.should_render()`) and propagates inherited parent opacity into fill, border, and text colors.
   - Passes real `border-radius` (`effective_radius`) and `font-size` (`node.paint.font_size`) instead of hardcoded `0.0` / `16.0`.
   - Emits `PUSH_CLIP` / `POP_CLIP` around containers with `node.clips_content()` (`overflow: hidden` / `clip` / `scroll`).

3. **Native Rasterizer (`native/gpui_ffi/src/lib.rs`)**
   - Porter-Duff source-over alpha blending in `put_pixel` so translucent surfaces (`color-mix(...)`, `#0000001a` hairlines) composite cleanly over backgrounds.
   - Rounded-corner clipping for both `FILL_RECT` and `BORDER_RECT` via `cmd.radius`.
   - Common ASCII punctuation glyphs (`.`, `,`, `:`, `;`, `-`, `_`, `/`, `(`, `)`, `!`, `?`, etc.) in `glyph_5x7` while preserving existing `a-z`/`A-Z`/`0-9` glyphs.

4. **Headless Frame Capture CLI (`cmd/emoon/main.mbt`)**
   - Supports `--width <w>`, `--height <h>`, and repeatable `--css-file <path>` alongside `--dump-rgba <out.rgba> --html-file <path>` so any HTML/CSS page can be rasterized at its real window dimensions without tripping the default `200x100` self-test assertions.

## 2. Running Visual Verification with `mizchi/vlmkit`

### Step A — Build `emoon`

```sh
cargo build --manifest-path native/gpui_ffi/Cargo.toml --release
moon build --target native --release cmd/emoon
```

### Step B — Capture & Verify DSH Desktop Welcome (`480×580`)

```sh
# Install @mizchi/vlmkit (Node 24+ & Playwright) on your local machine
npm install -D @mizchi/vlmkit playwright

# Capture emoon RGBA + PNG and run vlmkit verify markup & check integrity
node scripts/vlmkit_verify_dsh.mjs \
  --dsh-dir /path/to/deepseek-harness \
  --emoon-bin _build/native/release/build/cmd/emoon/emoon.exe \
  --width 480 --height 580 \
  --out-dir /tmp/emoon-dsh-vlmkit
```

### Step C — Pixel Diff Against Chromium Reference (`scripts/vlmkit_diff.mbtx`)

If you also export a Chromium reference RGBA frame (`--ref-rgba /tmp/chromium-welcome.rgba`), `scripts/vlmkit_verify_dsh.mjs` invokes the Pure MoonBit diff runner directly:

```sh
moon run scripts/vlmkit_diff.mbtx --target native -- \
  --reference /tmp/chromium-welcome.rgba \
  --candidate /tmp/emoon-dsh-vlmkit/emoon-frame.rgba \
  --width 480 --height 580
```

### Step D — Direct `@mizchi/vlmkit` CLI Checks

```sh
# Visual diff heatmap + structural check against emoon's rendered PNG
npx vlmkit verify markup file:///path/to/deepseek-harness/apps/desktop/renderer/welcome.html \
  --target /tmp/emoon-dsh-vlmkit/emoon-frame.png \
  --viewport 480x580

# Layout integrity & WCAG contrast checks
npx vlmkit check integrity file:///path/to/deepseek-harness/apps/desktop/renderer/welcome.html --viewport 480x580
npx vlmkit check a11y contrast file:///path/to/deepseek-harness/apps/desktop/renderer/welcome.html --viewport 480x580
```

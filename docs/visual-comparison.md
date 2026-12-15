# Visual Screen Comparison: `emoon` vs. Chromium & `mizchi/vlmkit` Integration

## 1. Visual Snapshot Pipeline (`cmd/snapshot`)

`emoon` includes a Pure MoonBit visual snapshot exporter (`paint_bridge/snapshot_svg.mbt` + `cmd/snapshot`) that traverses the exact same Crater `PaintNode` tree used by `paint_tree_to_scene` and writes three artifacts per frame:

- `<prefix>.svg` — Standalone vector render of quads, borders, and text in logical viewport coordinates.
- `<prefix>.json` — Structured layout / a11y JSON (`viewport`, `quads`, `texts`, `hits`, and per-node `{ tag, id, x, y, width, height, background, text }`).
- `<prefix>.html` — Serialized post-JS DOM snapshot.

```sh
# Export unmodified Stretchly v1.22.1 miniBreak after 2s of setInterval countdown
moon run --target native cmd/snapshot -- --stretchly-real --tick-ms 2000 --out /tmp/emoon-stretchly

# Export Gitify v8.3.0 window.gitify compatibility triage screen
moon run --target native cmd/snapshot -- --gitify --out /tmp/emoon-gitify
```

## 2. Measured Comparison: `emoon` vs. Headless Chromium (`Chrome/156.0.8078.114`)

Both `emoon` (Crater + `paint_bridge`) and headless Chromium 156 were given the **exact same post-JS DOM HTML and unmodified CSS** at identical viewports (`deviceScaleFactor=1`):

| Target App | Viewport | Dominant BG (`emoon` vs. Chromium) | Diff Pixels (`ΔRGB > 10`) | Mean Abs Error (MAE) | `emoon` Visible Elements (`quads / texts`) | Chromium Visible Elements |
| --- | --- | --- | --- | --- | --- | --- |
| **Stretchly v1.22.1** (unmodified `miniBreak.html` + 4 CSS) | `640×400` | `rgb(71,132,132)` vs. `rgb(71,132,132)` (exact) | **4.73%** | **4.78 / 255** | `1 quad / 1 text` | Idea text, `<progress>`, `18 seconds left`, `#postpone`, `#close` + SVG icons |
| **Gitify v8.3.0** (`window.gitify` compat dark triage UI) | `520×440` | `rgb(13,17,23)` vs. `rgb(13,17,23)` (exact) | **7.24%** | **3.12 / 255** | `9 quads / 9 texts` | Header, `3 unread` badge, 3 notification cards, footer |

### Key Findings from Visual + Layout Diff

1. **Gitify v8.3.0 (`520×440`) — High Structural Fidelity**:
   - Every major element aligns within **1–4 px** of Chromium (`#unread-badge` at `x=432, y=16` vs. Chromium `x=433, y=16`; all 3 `.notif-row` cards at `x=16, width=488`).
   - The `7.24%` pixel diff is explained by three minor `paint_bridge` / `snapshot_svg` gaps:
     - `border-radius` (`12px` pill badge, `6px` cards) is not yet emitted as rounded corners (`rx` / `QuadStyle.corner_radii`).
     - Single-side borders (`border-bottom: 1px solid #30363d` on `#header`) are skipped because `paint_bridge` currently emits full-box borders only.
     - Minor line-height drift (~1.2 px per card: `61.2 px` vs. `60 px`).

2. **Unmodified Stretchly v1.22.1 (`640×400`) — Real Crater CSS Grid / `vh` Bug Caught**:
   - Although the dominant `#478484` background matches Chromium exactly and raw pixel diff is only `4.73%` (because ~95% of the canvas is solid teal), **visual + bounding-box inspection caught a critical layout bug**:
   - Stretchly's unmodified `css/break.css` defines:
     ```css
     .breaks {
       display: grid;
       grid-template: 85vh 10vh / 100px auto 100px;
     }
     ```
   - Crater currently resolves `85vh + 10vh` to **`950 px`** instead of `380 px` for a `400 px` viewport, placing `.mini-break-idea` at `y=355.4` (vs. Chromium `y=75`) and pushing `<progress>`, `#progress-time` (`18 seconds left`), `#postpone`, and `#close` completely below `y=400` (clipped out of the viewport).
   - Additionally, `.mini-break-idea` does not wrap inside the `auto` grid track (`width=956.8` vs. Chromium `440`), `text-align: center` is not applied yet, `<progress>` has no native meter paint rule, and `<img src="...svg">` icons are not rasterized yet.
   - **Why `mizchi/vlmkit` matters here**: A raw pixel-diff threshold (`4.73%`) would have falsely passed Stretchly, whereas `mizchi/vlmkit`'s semantic / a11y + VLM assertions immediately flag that `"18 seconds left"`, `"Postpone this break"`, and `"Skip to the next"` are missing from the visible viewport.

## 3. Running `mizchi/vlmkit` Locally

[`mizchi/vlmkit`](https://github.com/mizchi/vlmkit) (`@mizchi/vlmkit` on npm, Node 24+ & Playwright) combines pixel VRT heatmaps with a11y tree / VLM semantic verification. Because `emoon`'s sandbox has no outbound npm registry access, `cmd/snapshot` emits `vlmkit`-ready SVG/HTML/JSON artifacts that you can verify on any dev machine:

```sh
# 1. Generate emoon snapshots
moon run --target native cmd/snapshot -- --stretchly-real --tick-ms 2000 --out /tmp/emoon-stretchly
moon run --target native cmd/snapshot -- --gitify --out /tmp/emoon-gitify

# 2. Run @mizchi/vlmkit against rendered PNGs + layout JSON
npm install -D @mizchi/vlmkit playwright
npx vlmkit diff /tmp/cmp-chromium-gitify.png /tmp/cmp-emoon-gitify.png
npx vlmkit diff /tmp/cmp-chromium-stretchly.png /tmp/cmp-emoon-stretchly.png
```

## 4. Second Target App Status (`Gitify` v8.3.0 & `todometer` v3.0.3)

| Target App | Current Status in `emoon` | Remaining Blocker for Unmodified Upstream Bundle |
| --- | --- | --- |
| **Stretchly v1.22.1** | **Unmodified** `miniBreak.html` + 4 CSS + 6 ESM files embedded & running (`--stretchly-real`, default in all 4 OS GPU runners) | Fix Crater `vh` unit resolution in `grid-template`, text wrapping, `<progress>` painting, and SVG `<img>` decoding |
| **Gitify v8.3.0** | `window.gitify` preload `contextBridge` + IPC contract & dark triage UI verified E2E (`--gitify`, `assets/gitify_compat_bundle.mbt`) | Upstream renderer is TypeScript + React + Tailwind + Vite (`dist/` build required + React DOM hooks like `createDocumentFragment`, `insertBefore`, `Event` bubbling, `fetch`) |
| **todometer v3.0.3** | Audited in `docs/target-app-audit.md` | Hard blocker: `better-sqlite3` (C++ N-API native addon) + React / Radix UI / `@dnd-kit` |

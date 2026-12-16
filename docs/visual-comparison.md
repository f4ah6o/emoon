# Visual Screen Comparison: `emoon` vs. Chromium & `mizchi/vlmkit` Integration

## 1. Visual Snapshot Pipeline (`cmd/snapshot`)

`emoon` includes a Pure MoonBit visual snapshot exporter (`paint_bridge/snapshot_svg.mbt` + `cmd/snapshot`) that traverses the exact same Crater `PaintNode` tree used by `paint_tree_to_scene` and writes three artifacts per frame:

- `<prefix>.svg` — Standalone vector render of quads, rounded rects (`rx`), 4-side individual borders, `<progress>` inner fill bars, and text in logical viewport coordinates.
- `<prefix>.json` — Structured layout / a11y JSON (`viewport`, `quads`, `texts`, `hits`, and per-node `{ tag, id, x, y, width, height, background, text }`).
- `<prefix>.html` — Serialized post-JS DOM snapshot.

```sh
# Export unmodified Stretchly v1.22.1 miniBreak after 2s of setInterval countdown
moon run --target native cmd/snapshot -- --stretchly-real --tick-ms 2000 --out /tmp/emoon-stretchly

# Export Gitify v8.3.0 real upstream ESM bundle
moon run --target native cmd/snapshot -- --gitify-real --out /tmp/emoon-gitify-real

# Export todometer v3.0.3 real upstream unmodified db.js + preload/index.js with disk-backed SQLite persistence
moon run --target native cmd/snapshot -- --todometer-real --data-dir /tmp/emoon-todometer-data --out /tmp/emoon-todometer-real

# Direct-load any prebuilt Electron / React 19 dist/ directory with host fetch fixtures & optional --click
moon run --target native cmd/snapshot -- --app-dir /path/to/app-dist --fetch-fixtures /path/to/fixtures.json --tick-ms 100 --click filter-pr --out /tmp/emoon-dist
```

## 2. Measured Comparison: `emoon` vs. Headless Chromium (`Chrome/156.0.8078.114`)

Both `emoon` (Crater + `paint_bridge`) and headless Chromium 156 were given the **exact same post-JS DOM HTML and unmodified CSS** at identical viewports (`deviceScaleFactor=1`):

| Target App | Viewport | Stage | Dominant BG (`emoon` vs. Chromium) | Diff Pixels (`ΔRGB > 10`) | Mean Abs Error (MAE) | `emoon` Visible Elements (`quads / texts / hits`) |
| --- | --- | --- | --- | --- | --- | --- |
| **Stretchly v1.22.1** (unmodified `miniBreak.html` + 4 CSS) | `640×400` | Before `css_viewport.mbt` | `rgb(71,132,132)` (exact) | 4.73% *(misleading: lower UI clipped)* | 4.78 / 255 | `1 / 1 / 5` (idea text only) |
| **Stretchly v1.22.1** (unmodified `miniBreak.html` + 4 CSS) | `640×400` | After `vh`/`vw` resolution (PR #6) | `rgb(71,132,132)` (exact) | 6.49% | 6.33 / 255 | `4 / 4 / 17` (all controls in-viewport) |
| **Stretchly v1.22.1** (unmodified `miniBreak.html` + 4 CSS) | `640×400` | **After `<progress>` fill + `<a>`/`<img>` + `grid` `1fr` fix (PR #7)** | `rgb(71,132,132)` (exact) | **5.98%** | **5.99 / 255** | **`5 / 4 / 17`** (idea, 90% `<progress>` bar, `18 seconds left`, white `#postpone`/`#close`, icon circles) |
| **Gitify v8.3.0** (`window.gitify` compat dark triage UI) | `520×440` | Before border/radius fix | `rgb(13,17,23)` (exact) | 7.24% | 3.12 / 255 | `9 / 9 / 25` |
| **Gitify v8.3.0** (`window.gitify` compat dark triage UI) | `520×440` | **After single-side border + `border-radius` fix** | `rgb(13,17,23)` (exact) | **7.34%** | **3.07 / 255** | **`10 / 9 / 25`** (`#header` bottom border + rounded pills/cards) |
| **Gitify v8.3.0 Real ESM** (`--gitify-real`, upstream `preload` + `main/handlers` + `shared`, `500×400`) | `500×400` | **PR #8–#9 (`WindowConfig` + `#24292e` sidebar + `fetch`/root delegation)** | `rgb(13,17,23)` / `rgb(36,41,46)` (exact) | **9.70%** | **4.76 / 255** | **`13 / 11 / 32`** (sidebar, pill, `#topbar` border, 3 cards, async `safeStorage` footer) |
| **Gitify v8.3.0 Prebuilt React 19.2.4 + Zustand `dist/`** (`--app-dir` + `--fetch-fixtures`, upstream `preload`/`main/config`/`handlers/storage` + `react@19.2.4` + `zustand` + `date-fns`, `500×400`) | `500×400` | **PR #11 (Host `FetchHandler` + multi-pass chained Primer/Tailwind `var()` + `--click filter-pr`)** | `rgb(13,17,23)` / `rgb(36,41,46)` / `rgb(22,27,34)` (exact) | **15.66%** | **8.80 / 255** | **`25 / 16 / 42`** (live React 19.2.4 + Zustand mount, host-fetched GitHub notifications, interactive `#filter-pr` -> `20 / 13 / 35`) |
| **todometer v3.0.3 Real SQLite** (`--todometer-real`, unmodified `src/main/db.js` + `src/preload/index.js`, `480×560`) | `480×560` | **PR #9–#11 (`better-sqlite3` ESM shim + disk-backed `--data-dir` persistence)** | `rgb(64,63,77)` (`#403f4d`, exact) | **18.93%** | **9.86 / 255** | **`26 / 23 / 63`** (date header, dual `#62dca5`/`#f7f879` progress bar, add form, 4 task cards + actions) |
| **todometer v3.0.3 Prebuilt React 19.2.4 `dist/`** (`--app-dir`, unmodified `main.jsx` + `@radix-ui/react-accordion` + `@dnd-kit/react` + `date-fns` + `db.js` + `preload/index.js`, `480×560`) | `480×560` | **PR #10 (`HTMLIFrameElement` / `select.options` / `:root` CSS `var()` resolution + `--click radix-_r_0_`)** | `rgb(64,63,77)` (`#403f4d`, exact) | **18.37%** | **9.61 / 255** | **`8 / 10 / 47`** (live React 19.2.4 mount, SQLite progress bar, Radix Accordion expanded `aria-expanded="true"`) |

### Key Findings from Visual + Layout Diff

1. **Gitify v8.3.0 (`520×440` & React 19.2.4 + Zustand `500×400`) — Live React 19 + Host `fetch()` + Chained Primer Tokens**:
   - Every major element aligns within **1–4 px** of Chromium (`#unread-badge` at `x=432, y=16` vs. Chromium `x=433, y=16`; all 3 `.notif-row` cards at `x=16, width=488`).
   - Multi-pass `resolve_css_variables` (up to 4 passes via `finalize_css_variables` in `paint_bridge/css_viewport.mbt`) resolves chained Primer/Tailwind tokens (`--bgColor-neutral-muted` -> `--gitify-footer`), rendering `#0d1117` main background, `#24292e` sidebar, `#161b22` footer, and blue unread card borders cleanly.
   - MoonBit host `FetchHandler` (`--fetch-fixtures` in `cmd/snapshot`) lets prebuilt React 19 + Zustand bundles call standard `fetch("https://api.github.com/notifications")` without in-page monkey-patching.

2. **Unmodified Stretchly v1.22.1 (`640×400`) — `vh` Grid Clipping, `<progress>` Fill & Controls Fixed**:
   - Visual comparison caught Crater resolving `grid-template: 85vh 10vh / 100px auto 100px` to `950 px` instead of `380 px`, which pushed `<progress>`, `#progress-time`, `#postpone`, and `#close` off-screen.
   - `paint_bridge/css_viewport.mbt` (`resolve_viewport_units`, `normalize_grid_auto_tracks`, `extract_progress_ratio`, and minimal UA rules for `<progress>`, `<a>`, `<img>`) brought all 4 visible text blocks, the 90% white `<progress>` inner bar, white `#postpone`/`#close` labels, and circular icon outlines cleanly into the `640×400` viewport (`hits`: `5 -> 17`, `texts`: `1 -> 4`, `quads`: `1 -> 5`; pixel diff reduced from `6.49%` to `5.98%` and MAE from `6.33` to `5.99`).
   - Remaining Stretchly visual gaps for future Crater / `paint_bridge` work: `text-align: center` inside grid items, multi-line wrapping of long break ideas, and SVG `<img>` icon rasterization (`break-postpone.svg`, `break-skip.svg`).
   - **Why `mizchi/vlmkit` matters**: Raw pixel diff initially *rose* from `4.73%` to `6.49%` when the missing controls appeared inside the viewport (since unaligned text/bars differ from solid teal background) before dropping to `5.98%` with `<progress>` and `<a>`/`<img>` polish—proving that `mizchi/vlmkit`'s semantic / a11y + VLM verification is essential alongside pixel metrics.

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

## 4. Target App Status (`Stretchly` v1.22.1, `Gitify` v8.3.0 & `todometer` v3.0.3)

| Target App | Current Status in `emoon` | Remaining Blocker for Unmodified Upstream Bundle |
| --- | --- | --- |
| **Stretchly v1.22.1** | **Unmodified** `miniBreak.html` + 4 CSS + 6 ESM files embedded & running (`--stretchly-real`, default in all 4 OS GPU runners); all controls + `<progress>` fill visible in-viewport | `text-align: center` + multi-line idea text wrapping and SVG `<img>` decoding |
| **Gitify v8.3.0** | **Real upstream ESM** `src/preload/*`, `src/shared/*`, `src/main/{config,handlers/storage}` + **prebuilt React 19.2.4 + Zustand + `date-fns` `dist/` (`153.2 KB`)** verified E2E via `--app-dir` + `--fetch-fixtures` (host `FetchHandler`, multi-pass chained Primer CSS `var()`, live `#filter-pr` state transitions) | Real OS HTTPS socket transport for `FetchHandler` (replacing offline fixtures) & `dowdiness/js_engine` multi-`await` async chaining |
| **todometer v3.0.3** | **Unmodified** upstream `src/main/db.js` + **unmodified** `src/preload/index.js` + **prebuilt unmodified React 19.2.4 + `@radix-ui/react-accordion` + `@dnd-kit/react` + `date-fns` `dist/` (`384.5 KB`)** + **disk-backed SQLite persistence** (`--data-dir`) verified across runtime restarts | CSS `url(data:image/svg+xml,...)` icon rasterization |

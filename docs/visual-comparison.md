# Visual Screen Comparison: `emoon` vs. Chromium & `mizchi/vlmkit` Integration

## 1. Visual Snapshot Pipeline (`cmd/snapshot`)

`emoon` includes a Pure MoonBit visual snapshot exporter (`paint_bridge/snapshot_svg.mbt` + `paint_bridge/svg_icons.mbt` + `cmd/snapshot`) that traverses the exact same Crater `PaintNode` tree used by `paint_tree_to_scene` and writes three artifacts per frame:

- `<prefix>.svg` — Standalone vector render of quads, rounded rects (`rx`), 4-side individual borders, `<progress>` inner fill bars, decoded `<img src="...svg">` and CSS `url(data:image/svg+xml,...)` vector icons, and text (`font-weight`, `line-height`, `text-align`, multi-line wrap) in logical viewport coordinates.
- `<prefix>.json` — Structured layout / a11y JSON (`viewport`, `quads`, `texts`, `hits`, and per-node `{ tag, id, x, y, width, height, background, text }`).
- `<prefix>.html` — Serialized post-JS DOM snapshot.

```sh
# Export unmodified Stretchly v1.22.1 miniBreak with real decoded SVG icons after 1.5s countdown
moon run --target native cmd/snapshot -- --stretchly-real --tick-ms 1500 --out /tmp/emoon-stretchly

# Export Gitify v8.3.0 real upstream ESM bundle
moon run --target native cmd/snapshot -- --gitify-real --out /tmp/emoon-gitify-real

# Export todometer v3.0.3 real upstream unmodified db.js + preload/index.js with disk-backed SQLite persistence
moon run --target native cmd/snapshot -- --todometer-real --data-dir /tmp/emoon-todometer-data --out /tmp/emoon-todometer-real

# Direct-load any prebuilt Electron / React 19 / Svelte 3 / CJS app directory
moon run --target native cmd/snapshot -- --app-dir /path/to/app-dist --fetch-fixtures /path/to/fixtures.json --tick-ms 100 --click filter-pr --out /tmp/emoon-dist
moon run --target native cmd/snapshot -- --app-dir /path/to/app-dist --live-fetch --out /tmp/emoon-live
```

## 2. Measured Comparison: `emoon` vs. Headless Chromium (`Chrome/156.0.8078.114`)

Both `emoon` (Crater + `paint_bridge`) and headless Chromium 156 were given the **exact same post-JS DOM HTML and unmodified CSS** at identical viewports (`deviceScaleFactor=1`):

| Target App | Viewport | Stage | Dominant BG (`emoon` vs. Chromium) | Diff Pixels (`ΔRGB > 16–20`) | Mean Abs Error (MAE) | `emoon` Visible Elements (`quads / texts / hits`) |
| --- | --- | --- | --- | --- | --- | --- |
| **Stretchly v1.22.1** (unmodified `miniBreak.html` + 4 CSS) | `640×400` | Before `css_viewport.mbt` | `rgb(71,132,132)` (exact) | 4.73% *(misleading: lower UI clipped)* | 4.78 / 255 | `1 / 1 / 5` (idea text only) |
| **Stretchly v1.22.1** (unmodified `miniBreak.html` + 4 CSS) | `640×400` | After `vh`/`vw` resolution (PR #6) | `rgb(71,132,132)` (exact) | 6.49% | 6.33 / 255 | `4 / 4 / 17` (all controls in-viewport) |
| **Stretchly v1.22.1** (unmodified `miniBreak.html` + 4 CSS) | `640×400` | After `<progress>` fill + `<a>`/`<img>` + `grid` `1fr` fix (PR #7) | `rgb(71,132,132)` (exact) | 5.98% | 5.99 / 255 | `5 / 4 / 17` (idea, 90% `<progress>` bar, `18 seconds left`, white `#postpone`/`#close`, placeholder circles) |
| **Stretchly v1.22.1** (unmodified `miniBreak.html` + 4 CSS + real SVG icons) | `640×400` | After SVG `<img>` & CSS `data:image/svg+xml` decoder (PR #12) | `rgb(71,132,132)` (exact) | **5.55%** | **5.39 / 255** | **`5 / 4 / 17`** (real decoded `break-postpone.svg` clock & `break-skip.svg` arrow paths + `filter: invert(100%)` tint) |
| **Stretchly v1.22.1** (unmodified `miniBreak.html` + 4 CSS + real SVG icons) | `640×400` | After `text-align: center` + multi-line wrap + exact grid track (PR #13) | `rgb(71,132,132)` (exact) | **6.05%** *(3-line wrap & exact `x=220` `<progress>` match Chromium)* | **5.61 / 255** | **`5 / 4 / 17`** (3-line centered break idea, centered `<progress>` at `x=220`, centered `19 seconds left`, real SVG icons) |
| **Stretchly v1.22.1** (unmodified `miniBreak.html` + 4 CSS + real SVG icons) | `640×400` | **After `font-weight: 300` + `line-height` typography polish (PR #14)** | `rgb(71,132,132)` (exact) | **6.06%** *(light 300 stroke & `dy=37.2` line height match Chromium)* | **5.76 / 255** | **`5 / 4 / 17`** (`font-weight="300"` break idea & controls, centered `<progress>` at `x=220`, real SVG icons) |
| **Gitify v8.3.0** (`window.gitify` compat dark triage UI) | `520×440` | Before border/radius fix | `rgb(13,17,23)` (exact) | 7.24% | 3.12 / 255 | `9 / 9 / 25` |
| **Gitify v8.3.0** (`window.gitify` compat dark triage UI) | `520×440` | **After single-side border + `border-radius` fix** | `rgb(13,17,23)` (exact) | **7.34%** | **3.07 / 255** | **`10 / 9 / 25`** (`#header` bottom border + rounded pills/cards) |
| **Gitify v8.3.0 Real ESM** (`--gitify-real`, upstream `preload` + `main/handlers` + `shared`, `500×400`) | `500×400` | **PR #8–#9 (`WindowConfig` + `#24292e` sidebar + `fetch`/root delegation)** | `rgb(13,17,23)` / `rgb(36,41,46)` (exact) | **9.70%** | **4.76 / 255** | **`13 / 11 / 32`** (sidebar, pill, `#topbar` border, 3 cards, async `safeStorage` footer) |
| **Gitify v8.3.0 Prebuilt React 19.2.4 + Zustand `dist/`** (`--app-dir` + `--fetch-fixtures`, upstream `preload`/`main/config`/`handlers/storage` + `react@19.2.4` + `zustand` + `date-fns`, `500×400`) | `500×400` | **PR #11 (Host `FetchHandler` + multi-pass chained Primer/Tailwind `var()` + `--click filter-pr`)** | `rgb(13,17,23)` / `rgb(36,41,46)` / `rgb(22,27,34)` (exact) | **15.66%** | **8.80 / 255** | **`25 / 16 / 42`** (live React 19.2.4 + Zustand mount, host-fetched GitHub notifications, interactive `#filter-pr` -> `20 / 13 / 35`) |
| **todometer v3.0.3 Real SQLite** (`--todometer-real`, unmodified `src/main/db.js` + `src/preload/index.js`, `480×560`) | `480×560` | **PR #9–#11 (`better-sqlite3` ESM shim + disk-backed `--data-dir` persistence)** | `rgb(64,63,77)` (`#403f4d`, exact) | **18.93%** | **9.86 / 255** | **`26 / 23 / 63`** (date header, dual `#62dca5`/`#f7f879` progress bar, add form, 4 task cards + actions) |
| **todometer v3.0.3 Prebuilt React 19.2.4 `dist/`** (`--app-dir`, unmodified `main.jsx` + `@radix-ui/react-accordion` + `@dnd-kit/react` + `date-fns` + `db.js` + `preload/index.js`, `480×560`) | `480×560` | **PR #10 (`HTMLIFrameElement` / `select.options` / `:root` CSS `var()` resolution + `--click radix-_r_0_`)** | `rgb(64,63,77)` (`#403f4d`, exact) | **18.37%** | **9.61 / 255** | **`8 / 10 / 47`** (live React 19.2.4 mount, SQLite progress bar, Radix Accordion expanded `aria-expanded="true"`) |
| **Markdownify v1.4.1** (unmodified upstream CJS `main.js` + `tray.js` + jQuery/Bootstrap/Marked/CodeMirror, `1400×800`) | `1400×800` | **PR #13 (`--app-dir` direct-load + CJS `require` + `nodeIntegration`)** | `rgb(255,255,255)` (exact) | **2.15%** | **1.11 / 255** | **`7 / 6 / 31`** (top bar `Light`/`Dark`, `Sync Scrolling`, `HTML`/`Preview` + split editor/preview canvas) |
| **PomodoroApp v1.0.0** (unmodified upstream Svelte 3 + Rollup + Electron CJS `index.js`, `350×450`) | `350×450` | **PR #14 (`--app-dir` direct-load + CSS `@import` + inline `<script>` + `repeat(7, 1fr)` + circular `border-radius: 50%`)** | `rgb(255,255,255)` / `rgb(22,20,119)` (exact) | **9.66%** | **15.76 / 255** | **`3 / 13 / 56`** (indigo `#161477` header card, `Pomodoro App` `500`, `Wednesday , Dec 16`, 7-day `M T W T F S S` grid, `Working`, `25: 00 min`, circular play button `rx=27.4`) |

### Key Findings from Visual + Layout Diff

1. **Real OS HTTP/HTTPS `FetchHandler` (`electron/http_fetch.mbt`, `--live-fetch`)**:
   - `live_http_fetch_handler()` provides a native OS HTTP/HTTPS `FetchHandler` with strict `http://`/`https://` scheme validation, method allowlist normalization, POSIX single-quote escaping, and JSON request/response body handling.
   - Verified end-to-end against a live loopback HTTP server (`--app-dir` + `--live-fetch`), where renderer `fetch("http://127.0.0.1:<port>/api/status")` populates live DOM text directly in `page_realm`.

2. **Unmodified Stretchly v1.22.1 (`640×400`) — SVG Icons, `text-align: center`, Wrap & `font-weight: 300`**:
   - `paint_bridge/svg_icons.mbt` decodes bundled `.svg` `<img>` assets (`Bundle::svg_assets` / `ElectronRuntime::svg_assets`) as well as percent-encoded and Base64 CSS `url(data:image/svg+xml,...)` icons into vector primitives.
   - `paint_bridge/text_layout.mbt` inherits CSS `text-align`, `font-weight`, and `line-height` across element trees, matching Stretchly's `font-weight: 300` break idea, 3-line wrap, centered `x=220` `<progress>` fill, and `dy=37.2` line spacing (`6.06%` diff, MAE `5.76 / 255`).

3. **Unmodified PomodoroApp v1.0.0 (Svelte 3 + Rollup, `350×450`) — CSS `@import`, `repeat(N, track)`, Circular Buttons & Chronological `rAF`**:
   - Direct-loaded unmodified upstream [`HosseinShabani/pomodoro-app`](https://github.com/HosseinShabani/pomodoro-app) via `--app-dir`: recursive CSS `@import` resolution (`main.css` -> `variables.css` / `reset.css` / `public.css`), inline `<script>` execution, `repeat(7, 1fr)` grid track expansion, circular `border-radius: 50%` clamping (`rx="27.4"`), and chronological timer advancement (`performance.now()` + 16ms `requestAnimationFrame`) for Svelte `tweened` animations.
   - Matches Chromium 156 at **`9.66%` diff** (MAE `15.76 / 255`) with exact `#161477` header card and 7-day `M T W T F S S` grid; remaining visual delta is inline DOM `<svg>` element rendering (vertical day bars and circular SVG play ring) and single-line `25:00` flex sizing.

4. **Gitify v8.3.0 (`520×440` & React 19.2.4 + Zustand `500×400`) — Live React 19 + Host `fetch()` + Chained Primer Tokens**:
   - Every major element aligns within **1–4 px** of Chromium (`#unread-badge` at `x=432, y=16` vs. Chromium `x=433, y=16`; all 3 `.notif-row` cards at `x=16, width=488`).
   - Multi-pass `resolve_css_variables` (up to 4 passes via `finalize_css_variables` in `paint_bridge/css_viewport.mbt`) resolves chained Primer/Tailwind tokens (`--bgColor-neutral-muted` -> `--gitify-footer`), rendering `#0d1117` main background, `#24292e` sidebar, `#161b22` footer, and blue unread card borders cleanly.

## 3. Running `mizchi/vlmkit` Locally

[`mizchi/vlmkit`](https://github.com/mizchi/vlmkit) (`@mizchi/vlmkit` on npm, Node 24+ & Playwright) combines pixel VRT heatmaps with a11y tree / VLM semantic verification. Because `emoon`'s sandbox has no outbound npm registry access, `cmd/snapshot` emits `vlmkit`-ready SVG/HTML/JSON artifacts that you can verify on any dev machine:

```sh
# 1. Generate emoon snapshots
moon run --target native cmd/snapshot -- --stretchly-real --tick-ms 1500 --out /tmp/emoon-stretchly
moon run --target native cmd/snapshot -- --gitify --out /tmp/emoon-gitify

# 2. Run @mizchi/vlmkit against rendered PNGs + layout JSON
npm install -D @mizchi/vlmkit playwright
npx vlmkit diff /tmp/cmp-chromium-gitify.png /tmp/cmp-emoon-gitify.png
npx vlmkit diff /tmp/cmp-chromium-stretchly.png /tmp/cmp-emoon-stretchly.png
```

## 4. Target App Status (`Stretchly`, `Markdownify`, `PomodoroApp`, `Gitify` & `todometer`)

| Target App | Current Status in `emoon` | Remaining Blocker for Unmodified Upstream Bundle |
| --- | --- | --- |
| **Stretchly v1.22.1** | **Unmodified** `miniBreak.html` + 4 CSS + 6 ESM + 3 real SVG icons embedded & running (`--stretchly-real`, default in all 4 OS GPU runners); `font-weight: 300`, 3-line centered break idea, exact `x=220` `<progress>` fill, centered countdown, and real clock/skip SVG icons (`6.06%` diff, MAE `5.76/255`) | Sub-pixel system font family metrics |
| **Markdownify v1.4.1** | **Unmodified** upstream CJS `main.js` + `tray.js` + `index.html` + 8 CSS + 14 scripts (jQuery 1.12.2, Bootstrap, Marked, CodeMirror) direct-loaded via `--app-dir` (`2.15%` diff, MAE `1.11/255`) | Native CodeMirror editable canvas focus & rich font-icon (`FontAwesome`) glyph loading |
| **PomodoroApp v1.0.0** | **Unmodified** upstream Svelte 3 + Rollup + Electron CJS `index.js` + CSS `@import` + inline `<script>` direct-loaded via `--app-dir` (`9.66%` diff, MAE `15.76/255`, 7-day `repeat(7, 1fr)` grid + circular play button) | Inline DOM `<svg>` element rendering (vertical day bars & circular timer ring) + single-line `25:00` flex sizing |
| **Gitify v8.3.0** | **Real upstream ESM** `src/preload/*`, `src/shared/*`, `src/main/{config,handlers/storage}` + **prebuilt React 19.2.4 + Zustand + `date-fns` `dist/` (`153.2 KB`)** verified E2E via `--app-dir` + `--fetch-fixtures` / `--live-fetch` (live OS HTTP/HTTPS `FetchHandler`, multi-pass chained Primer CSS `var()`, live `#filter-pr` state transitions) | `dowdiness/js_engine` multi-`await` async chaining in a single `async function` |
| **todometer v3.0.3** | **Unmodified** upstream `src/main/db.js` + **unmodified** `src/preload/index.js` + **prebuilt unmodified React 19.2.4 + `@radix-ui/react-accordion` + `@dnd-kit/react` + `date-fns` `dist/` (`384.5 KB`)** + **disk-backed SQLite persistence** (`--data-dir`) + CSS `url(data:image/svg+xml,...)` icon decoder verified | Crater grid/flex alignment polish for multi-column task rows |

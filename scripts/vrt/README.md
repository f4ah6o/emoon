# DSH visual regression runner (Linux x64)

Run from the emoon checkout, not the DSH checkout. Use a **trusted disposable** DSH development tree with installed pnpm dependencies, Web/client bundles, Desktop/host/CLI builds and `.dsh-build/client-build-environment.json`. The runner accepts the `a686108` build label; this is not a source integrity check. Our local 0.3.0-rc.2 build reported `DSH_CLIENT_GIT_DIRTY=true`, so measurements are *not* a clean upstream baseline. No running personal DSH instance or API key is needed. Use a clean shell. Do not publish raw captures: DOM, text, server state and test artifacts can contain sensitive information. `EMOON_TEST_LAYOUT=1` is an opt-in diagnostic that prints DOM identifiers and text to stdout; use only with synthetic data.

## Setup

Build emoon as in CI (patch the GPUI dependency before the native release build); set `EMOON_BIN` to the resulting executable and put `moon` on PATH. Tested with Node 26.15.0. Install CJK fonts and PangoCairo for Linux non-ASCII rasterization. Desktop and dynamic runs need Xvfb, xauth, xwd, xdotool, stdbuf and the shared libraries for GUI apps. Set `VRT_XVFB_BIN` if Xvfb is not on PATH; set `VRT_ELECTRON_BIN` for a non-default Electron executable (tested 44.11.5). Do not set VRT_DEBUG for authenticated runs.

```sh
npm ci --prefix scripts/vrt --ignore-scripts
PLAYWRIGHT_BROWSERS_PATH="$PWD/scripts/vrt/.browsers" scripts/vrt/node_modules/.bin/playwright install chromium --only-shell
node --test scripts/vrt/*.test.mjs
moon test --target native display_list css_prepare cmd/emoon
cargo test --offline --release --manifest-path native/gpui_ffi/Cargo.toml

vrt() {
  node scripts/dsh_vrt.mjs --dsh-root "$DSH_ROOT" --emoon-bin "$EMOON_BIN" --mode "$1" --case "$2" --out "$3"
}
vrt static all /tmp/static-new
vrt web all /tmp/web-new
vrt desktop all /tmp/desktop-new
```

Use a **new** directory each time. Run commands independently: exit 0 means all selected cases meet initial gates, 1 means comparison completed but at least one failed, 2 indicates at least one measurement error. CI runs the small synthetic and headless tests, not the external DSH suite.

## Repeatability gate

```sh
node scripts/vrt/repeat.mjs --mode web --case all --dsh-root "$DSH_ROOT" --emoon-bin "$EMOON_BIN" --out /tmp/web-repeat-new
node scripts/vrt/repeat.mjs --mode desktop --case D04 --dsh-root "$DSH_ROOT" --emoon-bin "$EMOON_BIN" --out /tmp/desktop-repeat-new
```

Each command creates three independent runs and a `repeat.json` summary. Exit 0 requires `targetMet` every time and identical decoded RGBA and required rectangles across runs on **each side separately**. Exit 1 indicates drift or an unmet gate; 2 indicates a measurement error. This does not require identical pixels between Chromium/Electron and emoon.

## Reproduce the before/after review

The Japanese report template describes this particular Linux, DSH and Electron experiment (including the separate failed shortcut check); update its condition notes for other experiments. Preserve the instrumented baseline binary before rebuilding. Use the same DSH build throughout. The baseline directories below are the original captures; re-running with a later driver does not recreate the earlier W07 route or probe set. `desktop-fixed` refers to captures with window-specific log selection. Set `BASE`, `AFTER` and `REPEAT` to absolute paths, the latter two being output prefixes. The standalone HTML embeds synthetic screenshots; review it locally before sharing.

```sh
# Existing inputs: $BASE/{static,web,desktop-fixed}/<case>/ and $OLD_BIN
for mode in static web desktop; do vrt "$mode" all "$AFTER-$mode"; done
for mode in static web; do
  for n in 2 3; do
    for id in W01 W03 W09; do vrt "$mode" "$id" "$REPEAT-$mode-$n-$id"; done
  done
done
node scripts/vrt/before-after.mjs "$BASE" "$AFTER" "$REPEAT" "$OLD_BIN" "$EMOON_BIN" "$AFTER.html"
```

## Reading results

- Web uses Playwright Chromium, 1280×820, DPR 1, Japanese, UTC, reduced motion, isolated server/profile. W01 new session, W02 workspace tree, W03 draft, W04 Markdown, W05 code, W06 tool details, W07 settings, W08 plugins, W09 dark preference. `static` exercises Chromium only, not emoon input. Chromium without JS must reproduce live Chromium within 1% changed pixels, no missing required elements, ≤1px geometry error. Only then compare replay to emoon. Authored CSS and assets are saved; emoon does not implement all font/image resources, pseudo-elements or CSS semantics. Diagnostic IDs on anonymous nodes may affect ID selectors.
- `web` starts a fresh scaffold per client with the same seed. A real emoon BrowserWindow uses a custom scheme, origin-restricted GET, JSON POST under `/api/` and a WebSocket bridge. A redundant root base tag is removed. The injected test driver sets storage and color preference, clicks DOM controls and waits for a case-specific result. W07 requires the account menu; use `VRT_SETTINGS_SHORTCUT=1` for a separate shortcut-only run. W03 uses X11 typing and verifies the exact draft. W01, W09 and D03 check dominant sidebar and main-panel colors in captured pixels. Both clients use Japanese and UTC. Require three consecutive identical frames and stable geometry before scoring.
- Playwright headless uses `--hide-scrollbars`. For every dynamic Web page, `EMOON_HIDE_SCROLLBARS=1` suppresses automatic scrollbar space while preserving explicit `scrollbar-gutter: stable` reservations. Desktop runs without this flag.
- Dynamic geometry checks visible sidebar, main and editor regions plus the case target: editor (W01/03/09), session row (W02), strong text (W04), code block (W05), expanded process (W06), General (W07), built-in plugin settings (W08). The driver tags the latter non-editor elements after navigation. The driver checks Japanese navigation labels before accepting the case target. A missing postcondition produces an error, not a pixel score: inspect `incomplete.png`, `layout-probe.json` and `transport.json`. There is no static fallback.
- `desktop` compares Electron content to emoon's X11 window by PID in a private Xvfb. D01 Welcome (#api-key), D02 API key form (#key-input, #skip-key), D03 skip and type an unsent dummy draft (editor). D04 skips setup, opens Plugins, leaves for a new session, and reopens Plugins using native input. It checks five Japanese labels and their rectangles (sidebar, title, add button, group and card) with EMOON_TEST_CLASS_TEXT=1. D01–02 are 600×700, D03–04 1280×820. Only listed controls are gated. D03 checks native key handling against exact editable text; a loading screen is not success.
- Open summary.html and each report.json. PNGs are composited over white. Changed means max absolute RGB channel delta >16. Initial thresholds: changed fraction <15%, mean absolute RGB error <15, required rectangle max absolute x/y/w/h error <10 CSS px, no missing required boxes/text, all checked operations successful. `targetMet` additionally requires <3%, <3 and <2px. vlmkit PNG output and MoonBit raw RGBA checks complement the thresholded RGB metrics. Do not infer UI readiness from low pixel error on white backgrounds. Compare multiple independent runs before adopting a baseline; Chromium live timing can vary.

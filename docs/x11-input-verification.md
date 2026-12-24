# X11 input / IME verification (Linux x64)

This document describes the D-owned verification for the emoon X11 window host
and the exact boundary that remains unverified: real OS/physical-keyboard IME.

## Layers and what each proves

| Layer | Command | Proves | Does NOT prove |
| --- | --- | --- | --- |
| MoonBit unit tests | `moon test --target native -p f4ah6o/emoon/cmd/emoon -p f4ah6o/emoon/electron_v2` | `plan_native_key` splits composing Enter/Esc from plain Enter/Esc; DOM IME state transitions; hit-test/layout helpers. | Native X11 event arrival or real IME. |
| Renderer DOM bridge | `node tests/acceptance/ime_bridge.mjs` | `__emoonImeUpdate` / `__emoonImeCommit` / `__emoonImeCancel`: composition events, single committed insertion into input/textarea/contenteditable, `isComposing` on keyboard events, cancel without edit. | Native key arrival or OS IME. |
| Real X11 integration | `bash scripts/run_emoon_x11_integration.sh _build/emoon-x11-integration` | Under isolated Xvfb + Mesa: visible-position clicks on button/overlay/editor, wheel scroll, stale-coordinate rejection after scroll, resize redraw, two-window Busy recovery and isolation, real X11 Enter/Esc delivery through `plan_native_key` with programmatic preedit injection (`window_ime_update`), commit-once/no-submit, cancel-only Esc, plain Esc x 2 as two dispatches. | Real OS IME composition (preedit is injected via the runtime API) and JS execution under a stub libnode build. |
| Real packed app (`dist/dsh`) | A's H2 delivery workflow + `scripts/run_emoon_x11_integration.sh`-style driver; see below | Fixed, unmodified DSH opens under Xvfb with Config A; workspace click, editor click, send, interrupt via D05; programmatic preedit -> Enter commit -> next Enter submit and Esc cancel on the real renderer. | OS/physical-keyboard IME unless a real IME ingress exists. |

## Deterministic test-only IME ingress for a packed app

gpui.mbt's X11 backend does not implement XIM or a Wayland/text-input session.
emoon therefore has no OS preedit event source. For real-window tests only, the
UI pump accepts these opt-in environment variables (ignored unless set):

- `EMOON_TEST_IME_PREEDIT=<utf8 text>`: when the focused window receives
  X11 `PageUp` (keysym `0xff55`), inject the reading through
  `ElectronV2Runtime::window_ime_update` instead of dispatching `PageUp`.
- `EMOON_TEST_IME_CONVERSION=<utf8 candidate>`: if set, a second
  `window_ime_update` immediately applies the conversion update before any key.
- `EMOON_TEST_IME_DIAGNOSTICS=1`: print `emoon: test-ime event=...` lines to
  stdout (UTF-8 byte counts only, no committed content).
- `EMOON_TEST_LAYOUT=1` (existing D05 diagnostic): print layout boxes including
  editor text so the committed Japanese run can be observed after re-layout.

The normal guard then applies: a real X11 `Enter` while composing commits the
preedit into the renderer DOM once via `__emoonImeCommit` and does **not**
dispatch a plain Enter to the page; the next plain `Enter` is dispatched
normally (DSH submits once). A real X11 `Escape` while composing calls
`__emoonImeCancel` and does not reach the page's Escape shortcut; two subsequent
plain Escapes are two separate `__emoonDispatchKey("Escape")` calls (DSH Esc x 2).

This keeps the real X11 key path and the real DOM/JS path intact while the
platform IME event source remains `NOT_RUN`. Do not report a successful DSH run
as a physical/OS IME qualification.

## Required conditions for real IME qualification

1. An X11 (XIM) or Wayland text-input ingress in gpui.mbt's backend, or a
   supported Linux IME transport in emoon, delivering preedit/commit/cancel and
   focus transitions without test environment variables.
2. A physical keyboard or an IME daemon configured for the test display
   (e.g. fcitx5/ibus with an XIM or Wayland text-input frontend).
3. The same packed `dist/dsh` artifact and Xvfb/Mesa profile, with the preedit
   visible in the DSH editor and commit-once / no-submit / cancel checks
   re-run without programmatic injection.

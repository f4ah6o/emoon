# DSH Desktop 0.3.0-rc.2 startup verification on emoon

This note records the unmodified DeepSeek Harness Desktop (DSH) launch through
the generic `emoon --app-dir` path, the runtime changes that made it work, the
reproducible commands, and the measured evidence. The DSH application tree is
read-only; all build products, profiles, logs and screenshots are under the
emoon root.

## 1. Input identity and environment

| Item | Value |
| --- | --- |
| emoon branch | `feat/dsh-desktop-v0.2` (start commit `7dd3364`) |
| DSH Desktop | `0.3.0-rc.2` |
| DSH input | `../../deepseek-harness/.worktrees/latest/apps/desktop` (worktree detached at `a686108f31`; during this session the original `deepseek-harness-latest` path was replaced by the `latest` worktree of `deepseek-harness`, with the same `lib/main.js` SHA-256) |
| DSH entry | `apps/desktop/lib/main.js` |
| `lib/main.js` SHA-256 | `e82fe64425f60a1450b6cb69c2f62b79e54fdc1815350e53c4378d515187ab80` (1,050,174 bytes) |
| Input snapshot | 1,165 files (regular files and symlinks) under `apps/desktop`, unchanged before/after every run (`_work/dsh-desktop-verify/input-snapshot.json`) |
| Embedded Node.js | 24.22.3 (same version as the Electron 44.11.5 baseline) |
| OS / display | Linux 7.0.0-38-generic x86_64, Ubuntu 24.04; X11 `DISPLAY=:10.0` (1920x1080, Xfce window manager) |
| Toolchain | MoonBit `0.1.20261207`, Rust/Cargo, GCC; no CMake/Ninja on this host |

The DSH runtime tree (`_work/dsh-desktop-verify/runtime-project`) is generated
from the same checkout with the official
`apps/desktop/scripts/development-project.ts` (`prepareDevelopmentProject`),
using release fields `schemaVersion: 1`, `version: 0.3.0-rc.2`,
`hostProtocolVersion: 5`, `nodeVersion: 24.22.3`, `pnpmVersion: 11.28.5`, target
`linux-x64`. It contains symlinks back into the read-only DSH checkout (no
copy of DSH source or assets is injected into emoon). The primary runtime
directory is an empty isolated directory and the app runs unpackaged
(`app.isPackaged === false`), as in the official development launch.

## 2. Build

Because CMake/Ninja were not installed on this host, the same static artifacts
were built directly under the emoon root (recorded in `_work/link_emoon.sh`):

1. Static Node.js 24.22.3 in `third_party/build/node-v24.22.3`:
   `./configure --enable-static --without-npm --without-corepack --without-node-snapshot --with-intl=small-icu`
   and `make -j16`. Remaining V8 translation units were compiled with `-O1`
   instead of the generated `-O3` to reduce build time; this only changes the
   host-compiler optimization level.
2. Rust native presentation backend:
   `cargo build --release --manifest-path native/gpui_ffi/Cargo.toml`.
3. C++ libnode shim with `-DEMOON_HAS_LIBNODE=1`, static archives staged to
   `third_party/libnode-v24.22.3-linux-x64`, bundled into
   `native/libnode_shim/build/libemoon_node_shim.a` with `ld -r` and
   `objcopy -w -L '*simdutf*'`, and an empty
   `native/libnode_shim/build/libnode.rsp`. The `emoon_node_smoke` binary
   reports `libnode:24.22.3` and passes the contextBridge checks.
4. `moon build --target native --release cmd/emoon` produces
   `_build/native/release/build/cmd/emoon/emoon.exe` (163,914,768 bytes,
   SHA-256 `9fa3e2df7f8731e28aac576ac33f56aab49b7ad100ac98784d653333ffd07c9d`
   at the time of measurement).

The release link includes `-rdynamic`: DSH's own `DesktopHost` child process
loads the N-API native addon `node-addon-require-builtin-linux-x64-gnu`, which
requires the embedded Node N-API symbols (`napi_*`) to be exported from the
emoon executable. Without it native addons fail with
`undefined symbol: napi_create_error`.

On a normal CMake/Ninja host the existing
`moon run scripts/build_libnode.mbtx --target native` and
`moon run scripts/link_with_libnode.mbtx --target native -- <libnode-dir>` are
the supported build path; the Rust Cargo build is unchanged.

## 3. Launch and verification commands

```sh
ROOT="$(pwd -P)"

# 1. Generic minimal Electron application directory (unmodified input,
#    original and moved placement, real X11 window and real pointer click)
DISPLAY=:10.0 TMPDIR="$ROOT/_work/tmp" \
  node tests/acceptance/app_dir_minimal.mjs \
  "$ROOT/_build/native/release/build/cmd/emoon/emoon.exe"

# 2. Unmodified DSH Desktop, three independent fresh-profile runs
DISPLAY=:10.0 TMPDIR="$ROOT/_work/tmp" \
  node tests/acceptance/dsh_desktop_startup.mjs \
  --binary "$ROOT/_build/native/release/build/cmd/emoon/emoon.exe" \
  --app-dir "$ROOT/../../deepseek-harness/.worktrees/latest/apps/desktop" \
  --dsh-root "$ROOT/../../deepseek-harness/.worktrees/latest" \
  --out "$ROOT/_work/dsh-desktop-verify" --runs 3 \
  --add-key 300,596 --back 241,648

# 3. Same DSH app copied to a different placement (read-only workspace links)
DISPLAY=:10.0 TMPDIR="$ROOT/_work/tmp" \
  node tests/acceptance/dsh_desktop_moved_path.mjs \
  --binary "$ROOT/_build/native/release/build/cmd/emoon/emoon.exe" \
  --app-dir "$ROOT/../../deepseek-harness/.worktrees/latest/apps/desktop" \
  --dsh-root "$ROOT/../../deepseek-harness/.worktrees/latest" \
  --out "$ROOT/_work/dsh-desktop-moved-verify" \
  --reference-out "$ROOT/_work/dsh-desktop-verify"
```

The click coordinates are relative to the 600x700 welcome window:
`api-key` is at `(300,596)` and the key-form back button at `(241,648)`,
measured from the application's own Crater layout boxes. The test scripts use
`xdotool` to activate/raise the native window, wait for stable geometry, focus
and pointer-target validation before issuing a real X11 button click. Because
`DISPLAY=:10.0` is a shared desktop, a bounded retry (up to 3) re-sends the
same real click only if the expected DOM target log/frame did not appear; the
attempt counts are recorded in `results.json`. In the final evidence runs both
clicks needed exactly one attempt (`clickAddAttempts: 1`,
`clickBackAttempts: 1`). Window-manager placement and shared-display
interference are handled by the external test, not by runtime special-casing.

## 4. Results

### 4.1 Generic minimal application (input path independence)

`tests/acceptance/app_dir_minimal.mjs` passed for both the original fixture
path and a moved copy. In both runs the native window appeared at 320x200, the
preload exposed its API, `renderer.js` executed, the real click targeted
`#toggle`, and pixel `(10,90)` changed to `rgb(31,111,235)` (`#1f6feb`) while
the button pixel remained `rgb(35,134,54)` (`#238636`). The input fixture hash
was unchanged before/after the run. Re-run twice with the same result.

### 4.2 Unmodified DSH Desktop: three independent runs

Each run used a fresh HOME, TMPDIR, XDG directories, userData and DSH_HOME
under `_work/dsh-desktop-verify/run-N`, and a new process. All three runs
reached the same state and produced byte-identical native-window framebuffers:

| Run | Window | Initial RGBA SHA-256 | After "Add API Key" click | After "Back" click | Restored diff |
| --- | --- | --- | --- | --- | --- |
| 1 | `DeepSeek Harness`, 600x700, app window id 2 | `02116879256611695a3f10370b949bad3d147d223f5d6b2d9bc10b3f741e0c8b` | `29722bb71458a563a2b5255b80c13206a460f38f0786d4901401014019eebb90` | `02116879256611695a3f10370b949bad3d147d223f5d6b2d9bc10b3f741e0c8b` | 11,525 changed pixels; back = 0 difference |
| 2 | same | same | same | same | same |
| 3 | same | same | same | same | same |

Runtime stdout per run (token query value redacted by the test):

```
emoon: managed window id=1 size=1280x820 count=1
dsh web: http://127.0.0.1:<port>/?token=<redacted>
emoon: managed window id=2 size=600x700 count=2
emoon: executed preload id=2 exposed=1
emoon: submitted document id=2 commands=3
emoon: rendered document id=2 commands=13
emoon: executed renderer id=2 path=lib/welcome/welcome.js
emoon: dispatched click id=2 target=api-key
emoon: dispatched click id=2 target=back-to-login
```

All three final runs recorded `clickAddAttempts: 1`, `clickBackAttempts: 1`,
redacted stdout length 422 bytes and stderr length 1,188 bytes (36 lines),
with identical initial/API-key/restored RGBA hashes.

The first window is the DSH main BrowserWindow (created hidden, 1280x820).
The visible setup window is the second BrowserWindow created by DSH itself:
600x700, title `DeepSeek Harness`, its own `preload-welcome.cjs` executed with
`--dsh-welcome-locale=en`, and the real `lib/welcome/welcome.js` React 19
renderer mounted the official rendered DOM. `stderr` contained only 36
`emoon: ipcMain.handle registered` lines; no fatal errors or unhandled
rejections were emitted. The real DSH `DesktopHost` child process started and
printed its local `dsh web` address (the host side of the unmodified app; the
launch/auth/shutdown child-process IPC contract is also exercised by
`gate2_host_ipc.mjs` and `host_crash_recovery.mjs` against the emoon binary). The
test verified no host processes remained after termination (`hostProcessesRemaining: 0`).
Input snapshots were identical before/after all runs (`inputUnchanged: true`,
1,165 files).

Screenshots from run 1 (all runs have identical SHA-256):
- `_work/dsh-desktop-verify/run-1/01-initial.png` — official entry state with
  "SIGN IN" and "ADD API KEY".
- `_work/dsh-desktop-verify/run-1/02-api-key.png` — official "ADD AN API KEY TO
  GET STARTED" form after clicking `ADD API KEY`.
- `_work/dsh-desktop-verify/run-1/03-back-to-signin.png` — restored entry state
  after clicking "Back"; pixel-identical to 01-initial.

The generated DSH host token is redacted from persisted logs and the ephemeral
`.credentials.yaml` created in the isolated test profile is removed by the test
after each run. Raw XWD captures and PNGs are retained under `run-N/`.

### 4.3 Moved placement

`tests/acceptance/dsh_desktop_moved_path.mjs` copied the 1,165-file
`apps/desktop` tree to
`_work/dsh-desktop-moved-verify/placement/apps/desktop`, preserved the relative
pnpm workspace links via read-only sibling links at the placement root, and
launched that copy through the same `--app-dir` path. The copied app content is
byte-identical to the original (`identicalToOriginal: true`), and the run
produced the same initial, API-key and restored RGBA hashes as the original
placement. `hostProcessesRemaining: 0`.

### 4.4 Other tests run

| Check | Result |
| --- | --- |
| `moon check --target native` | 0 errors |
| `moon test ... assets paint_bridge electron host` | 18 passed, 0 failed |
| `moon test` all 8 CI packages (incl. `electron_v2`) | 41 passed, 0 failed |
| `moon test -p f4ah6o/emoon/cmd/emoon` (added window loader tests) | 3 passed, 0 failed |
| `tests/acceptance/electron_virtual_module.mjs` | PASS |
| `tests/acceptance/main_loader_authority.mjs` | PASS |
| `tests/acceptance/main_loader_ipc.mjs` | PASS |
| `tests/acceptance/preload_sandbox_isolation.mjs` | PASS |
| `tests/acceptance/react19_v8_vertical_slice.mjs` | PASS |
| `tests/acceptance/normal_entry.mjs --minimal/--renderer/--renderer-failure` | PASS (updated for interactive window lifecycle; 3/3 modes) |
| `tests/acceptance/run_suite.mjs` | PASS (real libnode, no forbidden deps, manifest checks, self-test) |
| `targets/deepseek-harness/gate2_host_ipc.mjs <emoon>` | PASS (`starting → ready → quit-inspection → shutdown-complete`, exit 0) |
| `tests/acceptance/host_crash_recovery.mjs <emoon>` | PASS |
| `targets/deepseek-harness/audit_api_coverage.mjs` | PASS |
| `tests/acceptance/v8_crater_gpui_e2e.mjs` | PASS (`vrtMae: 0`) |
| `moon run scripts/vlmkit_diff.mbtx -- --self-test` | PASS |
| `moon run scripts/size_report.mbtx` | PASS |
| `emoon_node_smoke` (real libnode 24.22.3 + contextBridge) | PASS |

Logs for these runs are under `_work/logs/`.

## 5. Runtime changes and rationale

- **`--app-dir` disk launch (`cmd/emoon/main.mbt`, `electron_v2/app_loader.mbt`,
  `cmd/emoon/main_loader_dir.mbt`)**: resolves an ordinary Electron app
  directory from `package.json` (`name`, `version`, `main`, ESM type), sets
  `app.getAppPath()` to that directory and `process.resourcesPath` to its
  parent, and evaluates the real entry through the embedded Node.js ESM loader
  with normal package resolution. Only `electron` is resolved to the virtual
  module. No DSH name, path, hash or channel is special-cased.
- **Real libnode Main + Electron APIs (`electron_v2/electron_module_js.mbt`)**:
  added standard lifecycle/API behavior observed as missing while advancing
  the real main (app info, `window-all-closed`, `before-quit`/`will-quit`,
  `show`/`hide` visibility forwarding, `additionalArguments`, webContents
  methods used by DSH's dispose path, session event methods, native window
  keep-alive only after a document is loaded). N-API export via `-rdynamic`
  lets the app's own child process load its native addon.
- **Native X11 window and input (`native/gpui_ffi/src/window_backend.rs`,
  `lib.rs`, `gpui_rs/ffi.mbt`)**: real X11 window creation, software RGBA
  presentation via `XPutImage`, `_NET_WM_PID` property, visibility, and real
  pointer events polled into the runtime. Headless/self-test backends remain
  the default for `--self-test`/`--dump-rgba`.
- **Isolated Preload + Renderer realms and DOM (`cmd/emoon/preload.mbt`,
  `electron_v2/react_dom_shim.mbt`, `cmd/emoon/window_host.mbt`)**: the
  preload receives a synthetic frozen `process` (argv/platform), the renderer
  boots React 19 without Node globals, scripts and CSS imports run in document
  order, DOM is serialized back to Crater, timers/microtasks are pumped, and
  hit-tested pointer clicks dispatch real DOM MouseEvents into the app's React
  tree. The runtime logs `dispatched click id=... target=...` only after the
  app's own DOM handler ran and the updated DOM was re-rendered.
- **libnode owner pump (`native/libnode_shim/src/emoon_node_shim.cpp`,
  `libnode_ffi/...`)**: while Main is blocked in a synchronous host call, the
  owner thread polls native window events and renderer timers so the visible
  window and real input stay responsive.
- **Regression tests**: added `tests/fixtures/app-dir-minimal/`,
  `tests/acceptance/app_dir_minimal.mjs`, `dsh_desktop_startup.mjs`,
  `dsh_desktop_moved_path.mjs`, and updated `normal_entry.mjs` plus existing
  temp-path handling in `run_suite.mjs`/`v8_crater_gpui_e2e.mjs` to honor
  `TMPDIR` (keeps tests inside the work boundary).

## 6. Limitations

- **Preload↔Main IPC is not implemented.** `ipcRenderer.invoke()` rejects with
  `Error('IPC unavailable')`; `ipcRenderer.on()` registers listeners locally,
  but main-process `webContents.send()` is not delivered to preload. DSH's
  welcome renderer calls `takeNotice`/`analyticsEnabled` on mount and catches
  the rejection, so the official initial screen and client-side
  "Add API Key → Back" navigation work, but actions that require Main IPC
  (Save and Continue, Set Up Later, sign-in/account state updates) remain
  non-functional and were not verified. The real DSH `DesktopHost` child
  process and its Main↔host startup IPC are real and verified by the host
  handshake/gate tests.
- **No workspace/main-window UI yet.** The DSH main BrowserWindow is created
  (hidden) but `loadURL` does not yet execute preload/renderer for arbitrary
  URLs; only `loadFile` renders documents. The verification target is the
  first welcome/setup screen.
- **Rendering fidelity.** The X11 backend is a software Crater rasterizer with
  a subset of CSS/font support; the welcome screen's overall layout, text and
  buttons render and react correctly, but some low-contrast/small text and
  brand-image content are approximate compared with Chromium.
- **No reference Electron comparison was run in this environment.** The
  initial state was confirmed by running the unmodified DSH main/preload/
  renderer and by the application's own DOM/CSS assets.
- **Linux/X11 only** in this verification; Wayland/macOS/Windows were not
  exercised. The static libnode build here used direct make/GCC commands
  (CMake/Ninja absent) and `-O1` for remaining V8 units.

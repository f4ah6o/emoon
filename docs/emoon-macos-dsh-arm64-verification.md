# emoon v0.1.0-rc.3 — macOS arm64 verification record

This record documents the build, verification, real-operation recording, and dependency provenance for the first macOS arm64 Pre-release of unmodified DeepSeek Harness Desktop (DSH) on the Pure MoonBit `f4ah6o/heme` standalone `emoon` runtime.

## Release artifact

- **Release**: https://github.com/f4ah6o/emoon/releases/tag/v0.1.0-rc.3
- **Asset**: `emoon-dsh-heme-darwin-arm64`
- **Size**: 817,050,192 bytes (779.2 MiB)
- **SHA-256**: `8ec4fc843090929b511a7ed2ac50fc81a54e0b71933b894e70ffef3675c2c431`
- **Format**: Mach-O 64-bit executable, arm64; ad-hoc signed (`Signature=adhoc`, no Team ID), not notarized; `LC_BUILD_VERSION minos 15.0`, SDK 15.5
- **Build source commit**: `041479967126dc8bb72fc75982a98bc5df5a86fe` (main, PR #72 merge; tag points here)
- **Build & Verify run**: https://github.com/f4ah6o/emoon/actions/runs/53223149770
- **Release tag**: lightweight `v0.1.0-rc.3` → `041479967126dc8bb72fc75982a98bc5df5a86fe` (the verified build commit). The tag was pre-created with admin git auth because GitHub's `GITHUB_TOKEN` cannot hold the `workflows` scope required to create a release/tag on a commit that changes workflow files.
- **Published Pre-release**: 2027-01-02T02:29:35Z, non-draft, Pre-release, 9 assets; publish workflow run https://github.com/f4ah6o/emoon/actions/runs/53235874234
- **Post-build commits**: main at publish time was `ebc4b3cdbfef010a73a92bef8deb816dc0368855`. Changes after the verified build commit touched only `README.md`, `docs/**`, and `.github/workflows/dsh-heme-publish-macos.yml` (GH_REPO, provenance-check, and release-notes-generation fixes; no runtime, DSH, packaging, recorder, or dependency changes). The Publish workflow verifies this allowed-path set and requires the tag to resolve to the build commit.

### Pinned components

| Component | Version / commit | Notes |
| --- | --- | --- |
| `f4ah6o/heme` | `0.1.2` / `3673df112e3ad56a972453a5242a5d84a86376b6` | Mooncakes published; MIT |
| `f4ah6o/bmoon` | `0.1.2` / `48c284e11ab2b0c9859082c85def0760230a9ab0` | Transitive runtime dependency of heme; MIT (includes the zero-copy `ByteAt` parser performance fix) |
| `f4ah6o/gpui` (`gpui.mbt`) | `0.11.1` / `b834b094229d3a027c45fd4c34a17d8d1e6054a8` | Mooncakes published; Apache-2.0 |
| `deepseek-ai/deepseek-harness` | `5cbf6b8d614020bb10f4c1343b0f26c61a40767f` | Unmodified upstream DSH; `@deepseek-ai/dsh-desktop@0.3.0-rc.2`; MIT |

### Toolchain used by the CI build

- moon 0.1.20261218 (6ec65ea 2026-12-18)
- node v24.24.0 (build/test only; not bundled)
- pnpm 12.31.0 (build only)
- Swift 6.1.2 / Apple clang 17.0.0 (macos-15 arm64 runner, SDK 15.5)

## Automated verification (Build & Verify run 53223149770)

- Locked workspace bootstrap: `scripts/bootstrap_workspace.sh --mode locked --lock integration.lock.json` — passed.
- Runtime VRT DOM + ESM tests: `node --test scripts/vrt/dom-shim.test.mjs scripts/vrt/esm-transform.test.mjs` — **131/131 passed**.
- `editable_keys.mjs` and `ime_bridge.mjs` DOM-shim input/IME tests — passed.
- Zero-libnode/V8/QuickJS audit (`scripts/audit_no_libnode.mjs`): runtime **0** finding categories; packed binary **0** finding categories.
- Zero-C++ runtime audit (`scripts/audit_no_cpp_runtime.mjs`): runtime and packed binary both passed with 0 findings.
- Node-mode tests: `node_mode_reentry.mjs`, `heme_run_as_node.mjs`, `heme_builtins_m2.mjs` on the built heme runtime — passed; further packed-binary `ELECTRON_RUN_AS_NODE=1` probe (180 s timeout) — passed (`process.platform=darwin`, `arch=arm64`, `requireType=function`).
- Unmodified DSH check: `git status --porcelain --untracked-files=no` clean after build; 0 symlinks in the staged tree.
- Cold and warm launch smoke on the GitHub Actions `macos-15` arm64 runner with a fresh isolated `HOME` and the bundled profile patch (`emoon-dsh-heme-profile.patch.yml`), requiring a rendered main layout and DSH Host WebSocket round-trip markers:
  - **cold**: 256.8 s — `ws_connected=1 ui_loaded=1 early_exit=0`
  - **warm**: 292.9 s — `ws_connected=1 ui_loaded=1 early_exit=0`
- Full logs and reports are attached to run 53223149770 as `dsh-heme-macos-arm64-verification-evidence`; the packed binary SHA-256 recorded in its audit is `8ec4fc843090929b511a7ed2ac50fc81a54e0b71933b894e70ffef3675c2c431` (identical to the release asset). The generated `VERIFICATION.md` is also a release asset.

## Clean Mooncakes consumers

Each package was resolved from Mooncakes in an empty directory with no sibling checkout and built/tested cleanly:

- **heme 0.1.2**: external consumer using `f4ah6o/heme/engine` — `moon tree` resolved `f4ah6o/heme@0.1.2` → `f4ah6o/bmoon@0.1.2`; native release tests **2/2 passed**.
- **bmoon 0.1.2**: external consumer reading `MutArrayView` through `f4ah6o/bmoon/runtime` (`bytes_load_u32_le`, `bytes_load_u64_le`) — resolved `f4ah6o/bmoon@0.1.2`; native release test **1/1 passed**.
- **gpui 0.11.1**: external consumer using `f4ah6o/gpui/primitives` — resolved `f4ah6o/gpui@0.11.1`; native release test **1/1 passed**.
- The emoon release was built from the locked sibling commits `heme 0.1.2 (3673df1)` and `gpui 0.11.1 (b834b09)`, with `bmoon 0.1.2` as heme’s transitive dependency; `integration.lock.json` and `moon.mod` in the build commit match the published versions.

## Real-operation verification and GIF recording

Performed on an Apple Silicon Mac (macOS 26.5.2) using the **exact downloaded build artifact** (`emoon-dsh-heme-darwin-arm64`, SHA-256 `8ec4fc843090929b511a7ed2ac50fc81a54e0b71933b894e70ffef3675c2c431`) and the committed recorder `scripts/record_dsh_heme_gifs_macos.mjs` with its Swift `CGEvent` helper. Input was real OS mouse/keyboard input; frames came from `screencapture -x -l <window>` and were encoded with ffmpeg (no compositing or reused assets).

- **Isolation**: fresh disposable `HOME`; telemetry disabled; DSH product analytics endpoint pointed at loopback; no API key; no model inference sent. The unmodified DSH package ran with the demo-only DSH profile patch (`scripts/dsh-heme-recording-profile.patch.yml`, also attached as `emoon-dsh-heme-profile.patch.yml`): gateway heartbeat extended and 54 client plugins disabled. This patch is for the isolated demo only; it disables security- and data-relevant UI plugins (including `ui-approval`, `ui-secret-mask`, `ui-user-questions`, `ui-tool`, `workspace-files`, `terminal-controller`, and `mcp-manager`) and must not be installed into an existing `~/.dsh` profile or used with real data. The impact of disabling them has not been evaluated.
- **Operations verified** (state transitions checked against live layout diagnostics and screenshots):
  1. Fresh launch → Welcome → **Add API Key** → **Set up later** → main Workspace window (Welcome closes).
  2. Composer click → type `hello emoon` → **Shift+Home** select all → type `replaced text`; layout editor text confirmed `replaced text` and the rendered frame changed.
  3. Sidebar **Settings** → Appearance **Light** (System → Light visibly changed the rendered frame; diff ratio 0.0013 full-window) → **Escape** closes Settings → main Workspace.
  4. Sidebar **Plugins** → loading skeletons → **Built-in plugin set** / **Experimental** list rendered from DSH Host data → **New Session** returns to main Workspace.
  5. **Add plugin** click: trust banner appears over the plugin list; hidden detail DOM labels (`Install guide and examples`, `Registry`, `Install`) appear in layout diagnostics, but the **Add plugin detail page itself does not paint** (`detailPagePainted=false`). This remains a known limitation and is not shown as a rendered detail view in the GIFs.
- **DSH Desktop Host ↔ app round-trips**: WebSocket open event observed (1); `emoon: transport ws-event message` events **16**; `emoon-host-ws: recv bytes=` **4**; `emoon-host-ws: send bytes=` **34**.
- **Timings from launch (monotonic, recorded by the script)**: welcome ready 72.6 s; Workspace ready 160.4 s; composer replaced 171.4 s; Settings open 174.0 s; Appearance Light 176.1 s; Settings closed 178.1 s; Plugins page 183.0 s; plugin list loaded 236.0 s; returned to main 241.7 s; Add-plugin attempt 252.5 s.
- **GIFs** (`docs/assets/`):
  - `emoon-macos-dsh-settings-operation.gif` — 960×553, 39 frames, 1,275,589 bytes, SHA-256 `21dc0e3421f6ecc5c1cfa65d89f366428e6bb9ffa79decf116f17ad355e09b3f`
  - `emoon-macos-dsh-plugins-exploration.gif` — 960×553, 29 frames, 1,014,082 bytes, SHA-256 `1b533bc0183551066b18717c40828172778e7572062928a70906f3738bd7c492`
- Decoded contact sheets and representative screenshots were inspected for readability, white screens, clipping, secrets, and loop behavior; `docs/assets/emoon-macos-dsh-recording-metadata.json` holds the machine-readable recording evidence.

## Post-release verification

- Downloaded all 9 assets from the public Release URL and verified `SHA256SUMS.txt`: all OK. The published binary's SHA-256 is `8ec4fc843090929b511a7ed2ac50fc81a54e0b71933b894e70ffef3675c2c431`, identical to the build artifact and recording input.
- The downloaded binary was made executable (release downloads lose the executable bit; the README documents `chmod +x`) and re-run with the recorder in a fresh isolated `HOME`: exit 0, all real-OS operations repeated (`hello emoon` → Shift+Home → `replaced text`, Settings Appearance System → Light → Escape, Plugins list → main, Add plugin attempt), Host WebSocket round-trips identical (open 1, message 16, recv 4, send 34). Timings from launch: welcome 73.3 s, Workspace 161.1 s, composer replaced 172.4 s, Settings open 174.8 s, Appearance Light 176.9 s, Settings closed 178.9 s, Plugins page 184.0 s, plugin list loaded 236.6 s, returned 241.8 s, Add-plugin attempt 252.5 s.
- Re-recorded GIFs from the published binary: settings 39 frames, 1,313,122 bytes, SHA-256 `c8dc49933e425a72a455eabb6c2f4b92f0b452f858aa90f2de950d38fc515970`; plugins 29 frames, 1,069,785 bytes, SHA-256 `3ebf97a702e3649a784781d7d22b1763c13ae1b60395313c970b6ad3dc947d3a` (same transitions; minor frame timing variance). The README GIFs are the earlier recording from the identical build artifact hash.
- Warm launch using the same kept `HOME`: 137.2 s to both Host WebSocket round-trip markers and rendered UI (`wsConnected=true uiLoaded=true`).
- GitHub display checks: Release page HTTP 200; README blob HTTP 200 with both GIF `<img>` tags and release links; direct Release asset URLs and raw GIF URLs HTTP 200. Release body includes GIF links, quick start, profile instructions, pinned revisions, verification links, and limitations.
- **Linux x86_64 secondary status**: inspected and intentionally not included in this Pre-release. PR #50 (open, head `1131114d`) still has a single build/record/publish job with a write token, old pre-heme-0.1.2 pins, and failed run 53103744249 (11m44s); PR #70 is also open. Remaining blockers: rebase/port the Linux pipeline to current main, split read-only build from write-only publish, update to heme 0.1.2 / bmoon 0.1.2, verify the same real operations and GIFs on Linux Xvfb (plugin detail rendering remains unresolved), and ship a separately verified Linux binary in a new release version rather than altering this one.

## Known limitations of this Pre-release

- Experimental project; not production-ready.
- A fresh default DSH profile is very slow to become interactive (the host can take minutes on the pure-MoonBit engine). The bundled DSH profile patch is **demo-only**: it disables 54 client plugins (including approval, secret masking, and user-question UI) and must only be used in a disposable `HOME`, never installed into an existing DSH profile or used with real accounts/data.
- Rendering is incomplete: several labels are clipped (`Plu...`, `replaced tex`, `Into the L`, etc.); the Add plugin detail page does not paint (a trust banner appears over the list); CPU usage stays high; long sessions can hit the 4 GiB heme context heap limit.
- No real API key or external model inference was used or verified; the recording verifies UI/Workspace operations and loopback Host WebSocket round-trips only.
- macOS arm64 only in this Pre-release; ad-hoc signed, not notarized, no auto-updater. Linux x86_64 DSH packaging remains a secondary target (existing Linux pipeline in emoon #50 remains open and unverified) and is not included in this release.

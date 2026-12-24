# emoon

Lightweight, single-binary Electron-compatible runtime written in MoonBit.

Instead of bundling Chromium (~120–150+ MB uncompressed / ~80–100 MB zipped) or relying on OS WebViews (which cannot implement synchronous `contextBridge` with isolated JS realms), `emoon` provides an app-agnostic single-binary Electron runtime (`cmd/emoon`) combining statically linked **`libnode`** (Node.js `v24.22.3` or selective **`f4ah6o/nodecute`** `cute-emoon` Node.js `v26.15.0`), **`mizchi/crater-renderer`** (`css_prepare` + `display_list`), **`f4ah6o/gpui`** (`gpui.mbt` via `display_list_gpui`, `headless_egl`, `x11`, and `linux_text`), and optional Linux self-extracting packed distributions (`native/packed` & `packed/`), verified against unmodified Electron applications including DeepSeek Harness Desktop (`@deepseek-ai/dsh-desktop@0.3.0-rc.2`).

## Architecture & Package Layout

### Generic Electron Runtime

- `native/libnode_shim/` & `libnode_ffi/` — C ABI shim for statically linked `libnode` (`v24.22.3` or `nodecute` `cute-emoon` `v26.15.0` with automatic V8 15+ compatibility), supporting pre-GUI `ELECTRON_RUN_AS_NODE=1` CLI dispatch, a dedicated Main Node thread, and per-window V8 Isolates (`Preload` / `Renderer` contexts + `contextBridge`).
- `nodecute_libnode/` — Pure MoonBit Lockfile v1 plan parser, DeepSeek Harness capability contract validator, static `libnode.a` flag adapter, and `nodecute-manifest.json` generator for [`f4ah6o/nodecute`](https://github.com/f4ah6o/nodecute).
- `css_prepare/` — CSS Color 4/5 preparation (`light-dark()`, `color-mix()`, `#RRGGBBAA`, space-separated `rgb()`), custom property resolution, and inactive dark-theme/media filtering for Crater.
- `display_list/` — Crater → `DisplayList` encoder, SVG/icon rendering, `f4ah6o/gpui/platform/linux_text` styled text measurement, and dirty-flag synchronous `LiveDomLayout::get_bounding_client_rect`.
- `display_list_gpui/` — Bridges `display_list` into `f4ah6o/gpui` (`headless_egl` headless RGBA8 capture, `x11` native windowing, and `platform/linux_text` text rendering).
- `paint_bridge/` — Converts Crater `PaintNode` trees into `gpui.mbt` `SceneSnapshot` primitives, logical-coordinate `HitEntry` tables, `css_viewport.mbt` unit resolution, and standalone SVG + layout JSON snapshots (`snapshot_svg.mbt`).
- `assets/` — Embedded asset bundles, read-only `vfs.mbt`, and filesystem directory loader (`fs_loader.mbt`).
- `native/macos_dialog/` — Standalone Objective-C AppKit open-dialog helper (`open_dialog.m`, `open_dialog_options.m`) for macOS.
- `electron_v2/` — Generic Electron runtime (`resolve_app_manifest`, `verify_manifest_json`, `ScopedSessionAuth`, `IpcRouter`, `protocol_router`, `network_guard`, `ws_owner`/`ws_wire`, virtual `electron` ESM/CJS module, sandboxed Preload CJS runtime, and React 19 DOM shim).
- `native/packed/` — Self-contained Linux C++20 packed-distribution builder (`emoon-pack`) and runtime self-extractor (`libemoon_unpack.a`) with zstd compression, SHA-256 verification, and atomic cache publication.
- `packed/` — Pure MoonBit packed v2 builder stack (`format`, `compression`, `builder`, `platform`, `cmd/emoon_pack`) with SHA-256, store/raw-DEFLATE chunking, strict path policy, and atomic output publication. Linux x64 builder verification is recorded in [`docs/emoon-pack-linux-x64-verification.md`](docs/emoon-pack-linux-x64-verification.md).
- `cmd/emoon/` — Generic single-binary entrypoint supporting `--app-dir <dir>`, `--self-test`, `--dump-rgba <path>`, `--dump-layout <path>`, `--html-file <path>`, `--css-file <path>`, `--width <w>`, `--height <h>`, `--verify-manifest <manifest.json>`, zero-arg packed execution, and `ELECTRON_RUN_AS_NODE=1`.
- `cmd/emoon_pack/` & `cmd/pack/` — Packaging CLIs for packed distributions and embedded VFS assets.

### Tooling, Verification & Packaging

- `env/dsh-sandbox/` — Lightweight isolated verification environments as code (Intel Linux OCI container & `unshare`, arm64 macOS Seatbelt `sandbox-exec` & Lima, Intel Windows `.wsb` & PowerShell) with a zero-dependency loopback dummy API & egress-blocking proxy (`dummy-proxy.mjs`). See [`env/dsh-sandbox/README.md`](env/dsh-sandbox/README.md).
- `scripts/` — Build, linking, packaging, and benchmark utilities (`build_libnode.mbtx`, `link_with_libnode.mbtx`, `build_linux_runtime.sh`, `stage_electron_dist.mjs`, `pack_vfs.mjs`, `vlmkit_diff.mbtx`, `vlmkit_verify_dsh.mjs`, `size_report.mbtx`, `bench_compare.mbtx`).
- `scripts/vrt/` — Linux x64 visual regression and 3-run repeatability suite (`dsh_vrt.mjs`, `repeat.mjs`, `before-after.mjs`).
- `targets/deepseek-harness/` — Isolated DeepSeek Harness Desktop PoC baseline (`pin_baseline.mjs`), API coverage audit (`audit_api_coverage.mjs`), Host IPC gate (`gate2_host_ipc.mjs`), and selective `nodecute` `libnode` verifier (`verify_nodecute_libnode.mjs`).
- `tests/acceptance/` — End-to-end acceptance suites covering IPC, preload sandbox isolation, virtual `electron` module, React 19 V8 vertical slice, V8→Crater→GPUI E2E, WebSocket, protocol/`webRequest`, Landlock packed startup, and host crash recovery.
- `flake.nix` — Reproducible Nix `devShell` and cacheable `packages.libnode-static` derivation.

## Build, Test & Run

### 1. Native Components, MoonBit Packages & Acceptance Suites (CI Flow)

On Linux, install `cmake`, `ninja-build`, `pkg-config`, `libx11-dev`, `libzstd-dev`, `libssl-dev`, `libegl1-mesa-dev`, `libgles2-mesa-dev`, `libxkbcommon-dev`, `libpango1.0-dev`, `libfontconfig1-dev`, `fontconfig`, `fonts-dejavu-core`, `fonts-noto-cjk`, Node.js, and MoonBit (`moon`):

```sh
# Build native C++ libnode_shim (stub mode) & run smoke test
cmake -S native/libnode_shim -B native/libnode_shim/build -G Ninja
cmake --build native/libnode_shim/build
./native/libnode_shim/build/emoon_node_smoke

# Build & test native C++ packed-distribution extractor (libemoon_unpack.a)
make -C native/packed all test

# Bootstrap locked 4-repo MoonBit workspace (emoon/, gpui.mbt/, nodecute/, node.mbt/)
bash scripts/bootstrap_workspace.sh --mode locked

# Type-check & test all 13 MoonBit packages (including cmd/emoon whitebox tests)
moon update
moon check --target native
moon test --target native \
  -p f4ah6o/emoon/assets \
  -p f4ah6o/emoon/css_prepare \
  -p f4ah6o/emoon/paint_bridge \
  -p f4ah6o/emoon/libnode_ffi \
  -p f4ah6o/emoon/display_list \
  -p f4ah6o/emoon/display_list_gpui \
  -p f4ah6o/emoon/electron_v2 \
  -p f4ah6o/emoon/nodecute_libnode \
  -p f4ah6o/emoon/packed/format \
  -p f4ah6o/emoon/packed/compression \
  -p f4ah6o/emoon/packed/builder \
  -p f4ah6o/emoon/packed/platform \
  -p f4ah6o/emoon/cmd/emoon

# Run D05 model/child-exit (Config A & B), runtime staging, and 4-repo integration-evidence unit tests
node --test scripts/vrt/d05.test.mjs targets/deepseek-harness/stage_runtime.test.mjs scripts/integration_evidence.test.mjs scripts/adoption_artifact_bindings.test.mjs scripts/unpacked_parity.test.mjs

# Validate or evaluate 4-repo integration-evidence.json against a pinned adoption manifest
node scripts/integration_evidence.mjs validate path/to/emoon-integration-evidence.json
node scripts/integration_evidence.mjs evaluate --manifest path/to/manifest.json --evidence node.json --evidence gpui.json --evidence nodecute.json --evidence emoon.json --require-files

# Build release cmd/emoon & run headless self-test / acceptance suite
moon build --target native --release cmd/emoon
_build/native/release/build/cmd/emoon/emoon.exe --self-test
node tests/acceptance/run_suite.mjs

# Build & verify the Pure MoonBit emoon-pack v2 builder
moon build --target native --release cmd/emoon_pack
node tests/acceptance/emoon_pack_v2.mjs \
  _build/native/release/build/cmd/emoon_pack/emoon_pack.exe
node tests/acceptance/emoon_pack_v2_linux.mjs
```

### 2. Selective Static `libnode.a` via `nodecute` (`cute-emoon`)

`emoon` integrates [`f4ah6o/nodecute`](https://github.com/f4ah6o/nodecute) (`cute-emoon` profile, Node.js `v26.15.0`, `mode = "libnode-static"`, `--with-intl=small-icu`) to physically eliminate unused Node.js subsystems (`wasi`/`uvwasi`, `sqlite`, `inspector`, `ffi`, `amaro`, `lief`, `sea`, `npm`, `snapshot`, `code_cache`, `brotli`, `zstd`, and excluded JS builtins) while keeping all capabilities required by `emoon` and DeepSeek Harness Desktop. See [`docs/nodecute-selective-libnode.md`](docs/nodecute-selective-libnode.md).

```sh
# Preview the static build plan without compiling Node.js
moon run scripts/build_libnode.mbtx --target native -- \
  --nodecute-dir /path/to/nodecute --profile cute-emoon --plan-only

# Build & stage selective static libnode.a
moon run scripts/build_libnode.mbtx --target native -- \
  --nodecute-dir /path/to/nodecute --profile cute-emoon

# Link emoon_node_shim + cmd/emoon and run process-isolated real-libnode whitebox verification (rejects stub, version mismatch & 0-match)
moon run scripts/link_with_libnode.mbtx --target native -- \
  third_party/libnode-v26.15.0-nodecute-cute-emoon-linux-x64
node scripts/verify_real_libnode_wbtest.mjs \
  --smoke native/libnode_shim/build/emoon_node_smoke \
  --libnode-dir third_party/libnode-v26.15.0-nodecute-cute-emoon-linux-x64 \
  --emoon _build/native/release/build/cmd/emoon/emoon.exe \
  --report-out /tmp/real-libnode-wbtest-report.json
```

### 3. Linux Single-File Packed Runtime (Config A / Opt-In Config B)

Package an unpacked Electron application directory together with a statically linked `cmd/emoon` runtime into a single self-extracting executable using `native/packed/build/emoon-pack` (**v1 zstd**; Pure MoonBit `cmd/emoon_pack` v2 is verified separately). See [`docs/linux-packed-runtime.md`](docs/linux-packed-runtime.md) and [`native/packed/README.md`](native/packed/README.md).

- **Config A (baseline / rollback)**: Main, Preload, Renderer, and `ELECTRON_RUN_AS_NODE=1` child processes run on `emoon` with selective static `libnode` (`cute-emoon`).
- **Config B (opt-in)**: Same Main / Preload / Renderer as Config A, with only selected child entries (e.g. Desktop Host) handed off in-place via `resources/emoon-child-runtime.json` to a SHA-256 verified `f4ah6o/node.mbt` helper (fails closed with exit `127` on mismatch; never silently falls back to `libnode`). To roll back to Config A, omit `stage_child_runtime.mjs` / `resources/emoon-child-runtime.json` and repack or run with `host_runtime=libnode`.

```sh
BUILD=$(mktemp -d)/runtime
bash scripts/build_linux_runtime.sh "$BUILD"
EMOON="$BUILD/moon/native/release/build/cmd/emoon/emoon.exe"

make -C native/packed all
native/packed/build/emoon-pack --runtime "$EMOON" --dir "$DIST" --out "$OUT"
```

### 4. Adoption Gate and Config R Diagnostic

- The mandatory delivery workflow (`.github/workflows/dsh-delivery-verify.yml`) gates Config A and Config B independently with packed `dist/dsh` D05 runs. Both configurations consume the selective static libnode SDK from `f4ah6o/nodecute`; the evaluator rejects a manifest that tries to drop nodecute, or pins an artifact without both `sha256` and `bytes`.
- Every `expectedArtifacts` pin is `{ "sha256": "<sha256>", "bytes": <n> }`. Deliverables must be present at the pinned relative path. Only a missing **producer** path can fall back to a byte-identical renamed upload (`scripts/adoption_artifact_bindings.mjs`). A mismatching file cannot be rescued by a backup. The gate verifies the bytes on disk and compares producer and consumer pins for the SDK and Config B helper.
- Producer evidence is selected by the manifest's pinned revision and profile (and `buildPlanSha256` when pinned) via `scripts/select_producer_evidence.mjs`; a run that uploads several profiles cannot be matched by filesystem order. On PR runs, `sourceSha` may be GitHub's temporary merge commit while `prHeadSha` is the real head: the manifest must pin the PR head, and the evaluation reports `sourceSha`, `prHeadSha`, and `adoptedSha` separately.
- Adopted Config A/B builds consume the producer-owned SDK bytes: set `nodecute_evidence_run_id` (and optionally `nodecute_evidence_artifact`, default `moonbit-runtime-verify-<base profile>-dsh`) on `workflow_dispatch`. The pack job downloads that artifact, authenticates `lib/libnode.a`, every `link_order`/`archives` entry, headers (`include/node_version.h` accepted without `nodecute-manifest.json`), `sdk-manifest.json`, `build-plan.json`, the export list, and the embedded evidence against the pinned nodecute PR head/profile/plan via `scripts/stage_producer_sdk.mjs`, then stages the exact tree as `LIBNODE_STAGE_DIR` without rebuilding. A self-built SDK is never accepted as adoption evidence; differing bytes are rejected.
- Config B adoption similarly consumes the producer-owned node.mbt helper: set `node_mbt_evidence_run_id` (the node.mbt CI run carrying `node-mbt-binary/node-mbt` and its integration evidence). `scripts/stage_producer_node_mbt.mjs` selects the evidence matching the pinned node.mbt revision/profile and the helper file matching its `sha256` + `bytes`, then pins those values into `stage_child_runtime` and the packed-runtime verifier. A helper rebuilt from source in emoon CI is marked `metrics.classification="diagnostic-only"` / `adoptionAllowed=false` and is never adoption evidence.
- `integration.lock.json` can pin `producers.nodeMbt.runId` / `producers.nodecute.runId` (with `headSha`/`artifact` for documentation). When the corresponding workflow input and ref override are absent, the pack and adoption jobs consume those pinned producer artifacts instead of rebuilding from source; explicit inputs/overrides always take precedence.
- The strict adoption gate runs only on `workflow_dispatch` (`verify_adoption=true`, per-config manifests, and producer evidence/artifact run IDs). `scripts/resolve_delivery_plan.mjs` aligns the build (`host_runtime`: `both`, `libnode`, or `node-mbt`) and adoption (`adoption_config`: `both`, `A`, or `B`) matrices and rejects contradictory inputs fail-fast. To break the circular commit-SHA / manifest-SHA dependency, pass `delivery_run_id` (an existing immutable candidate run) together with an optional `adoption_manifest_ref` holding independently reviewed manifests so `evaluate-adoption` re-verifies without rebuilding. PR runs only emit a diagnostic-only audit with `adoptionAllowed=false`.
- `scripts/integration_evidence.mjs evaluate` and `scripts/replay_adoption.mjs` share `evaluateAdoptionFromDisk`: both verify raw evidence bytes against `expectedEvidenceSha256`, read the real on-disk `build-plan.json` (so `moonbit_replacements` requires `nodecute.modules.diff` even if a manifest overrides `buildPlan`), verify each required check's on-disk proof file(s) (non-empty, non-symlink, no path traversal) under issuer `--evidence-root` directories, distinguish `node.verify` clean `rc=0` from known-diff-tolerated passes, and report `gpui.text.ime` scope caveats so deterministic adapter/protocol/X11 direct-text checks are never conflated with real physical/OS Japanese IME verification.
- Artifact uploads in `dsh-delivery-verify.yml` prioritize small essential JSON/log reports first (`retention-days: 7`, duplicate `dsh-d05-diagnostics-*` removed), gate large `dsh-deliverable-*` uploads (`retention-days: 2`) on the small report upload succeeding, and make failed-run `dsh-failed-dist-*` uploads strictly opt-in (`upload_failed_dist=true`, `retention-days: 1`) so storage quota failures do not cascade.
- Config R (unpacked upstream Electron comparison) is an opt-in diagnostic (`workflow_dispatch` input `run_config_r=true`). It is never part of the PR/mandatory gate and can never approve adoption, but when it runs its result is written to `unpacked-parity.json` (`classification: diagnostic-only`, `parityStatus`/`diagnosticStatus`) and the job stays red on Electron or emoon failures instead of hiding them.

Adoption manifest notes (`workflow_dispatch` `adoption_manifest_a_path` / `adoption_manifest_b_path` are repository-relative paths available on the runner):

- `expectedRevisions` must pin the real heads (PR head, not a temporary merge commit); `expectedProfiles['f4ah6o/nodecute']` is `cute-emoon-dsh`, `f4ah6o/emoon` is `config-a`/`config-b`, `gpui-mbt/gpui.mbt` is `x11-egl-xvfb-mesa-software`, and Config B `f4ah6o/node.mbt` is `desktop-host-dsh-compat`.
- Required pins (`{ "sha256": "...", "bytes": N }`): `f4ah6o/emoon` → `dist/dsh`, `lib/libnode.a`, `sdk-manifest.json` (Config B also `node-mbt`); `f4ah6o/nodecute` → `lib/libnode.a`, `sdk-manifest.json`; Config B `f4ah6o/node.mbt` → `dist/node-mbt` (or `node-mbt`) plus `expectedHelperSha256`/`expectedHelperBytes`.
- `expectedBuildPlanSha256` should be the sha256 of the producer's `build-plan.json`. Producer-only report/evidence files belong under `f4ah6o/nodecute`; SDK-root files consumed by emoon are recorded under both `f4ah6o/nodecute` and `f4ah6o/emoon` (the evaluator cross-checks their sha256/bytes).
- Scoped PASS evidence is reported with caveats: when `gpui.text.ime` passes deterministic adapter/Ubuntu protocol/X11 direct-text tests while the real physical/OS IME is `NOT_RUN`, the adoption result includes `caveats[].realPhysicalIme="NOT_RUN"` and never presents that as a real physical IME pass.

## Verified Baselines

- **CI (`emoon CI` on `ubuntu-24.04` & `macos-15`)**: Builds and verifies native C++ `libnode_shim` + smoke test (reporting real `NODE_VERSION_STRING` when linked), `libemoon_unpack.a`, all 13 MoonBit packages on `f4ah6o/gpui` (including `cmd/emoon` whitebox tests), release `cmd/emoon` RGBA capture, Pure MoonBit `emoon-pack` v2 acceptance and real-runtime v1 differential, acceptance & isolation suites, DeepSeek Harness Host IPC / API audits, `vlmkit_diff.mbtx`, VRT / `integration_evidence.test.mjs` unit tests, and the macOS `native/macos_dialog/` open-dialog helper.
- **Delivery & Cross-Repo Verification Status**:
  - **Existing verified**: `emoon CI`, `nodecute` selective static `libnode` (`cute-emoon`) build & link, `emoon-pack` v2 builder (Linux x86_64), and Chromium visual comparison baselines below.
  - **Release Candidate `main` (4-repo pinned, Linux x86_64)**: `f4ah6o/emoon@7f8e2af4`, `f4ah6o/nodecute@2f4c22cf` (`cute-emoon-dsh`, run `51617262890`), `f4ah6o/node.mbt@f81a5bf3` (`desktop-host-dsh-compat`, run `51617491903`, `19,461,088 B`), and `gpui-mbt/gpui.mbt@3c06956f` (run `51540048911`). Packed delivery run [`51622193615`](https://github.com/f4ah6o/emoon/actions/runs/51622193615) passed both Config A (`347,944,617 B`) and Config B (`355,999,670 B`) D05 and child-exit verification; manifests live in [`adoption/rc-main/`](adoption/rc-main/README.md). Caveats: physical/OS IME remains `NOT_RUN`, `node.mbt` is `known-diff-tolerated` (13 registered exceptions, 0 unregistered), Config R (upstream Electron) is diagnostic-only, and native `libnode`/Linux shared libraries remain required.
  - **Historical Config A/B adoption**: [Replay H10 offline](adoption/h10/README.md) with the original pinned artifacts, including the Config B helper from `f4ah6o/node.mbt@bffcad98`. This does not approve a new head, a rebuild or H11. Physical IME remains `NOT_RUN`.
- **emoon-pack v2 builder (Linux x86_64, local verification)**: 86 MoonBit unit tests and 32 acceptance cases passed with 0 skips; a real 164,359,658-byte Intel Linux `cmd/emoon` + five-file app image passed independent parsing and matched v1 manifest entries. See [`docs/emoon-pack-linux-x64-verification.md`](docs/emoon-pack-linux-x64-verification.md).
- **Visual Comparison vs. Chromium 156**: Stretchly v1.22.1 `5.98%` diff (`5.99/255` MAE, exact `#478484` BG, all controls + `<progress>` bar in-viewport); Gitify v8.3.0 compat `7.34%` diff (`3.07/255` MAE, exact `#0d1117` BG, 1–4 px alignment); Gitify real ESM `9.70%` diff (`4.76/255` MAE). See [`docs/visual-comparison.md`](docs/visual-comparison.md).

> **Upstream `f4ah6o/gpui` notes**:
> 1. Use `bash scripts/bootstrap_workspace.sh --mode locked` to assemble the 4-repo MoonBit workspace (`emoon/`, `gpui.mbt/`, `nodecute/`, `node.mbt/`) without patching `.mooncakes/`.
> 2. Building `cmd/emoon` or `display_list_gpui` links `f4ah6o/gpui` (`platform/linux_text`, `headless_egl`, `x11`), which expects `pangoft2 >= 1.50`, `fontconfig`, `x11`, `EGL`/`GLESv2`/`xkbcommon` dev libraries, and uses the repository's `script/linux_text_cc.sh` and `script/ar` wrappers.

## Documentation

- [`env/dsh-sandbox/README.md`](env/dsh-sandbox/README.md) — Lightweight isolated DSH verification environments (Intel Linux, arm64 macOS, Intel Windows) with loopback dummy API proxy.
- [`docs/nodecute-selective-libnode.md`](docs/nodecute-selective-libnode.md) — Selective static `libnode.a` build pipeline with `f4ah6o/nodecute` (`cute-emoon`).
- [`docs/linux-packed-runtime.md`](docs/linux-packed-runtime.md) — Linux x86-64 static runtime rebuild and single-file packed distribution guide.
- [`docs/ipc-transport.md`](docs/ipc-transport.md) & [`docs/linux-renderer-port.md`](docs/linux-renderer-port.md) — IPC transport and Linux renderer architecture notes.
- [`docs/dsh-desktop-baseline.md`](docs/dsh-desktop-baseline.md) & [`docs/dsh-desktop-vlmkit-verification.md`](docs/dsh-desktop-vlmkit-verification.md) — DeepSeek Harness Desktop API baseline and `mizchi/vlmkit` visual verification workflow.
- [`scripts/vrt/README.md`](scripts/vrt/README.md) — Linux x64 visual regression and repeatability runner.
- [`docs/target-app-audit.md`](docs/target-app-audit.md), [`docs/benchmark-vs-electron.md`](docs/benchmark-vs-electron.md), & [`docs/visual-comparison.md`](docs/visual-comparison.md) — Target app API audits, benchmarks vs. Electron, and Chromium visual comparisons.

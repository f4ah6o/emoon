# PR 0 Baseline Lock & Workspace Consistency Audit

This document records the exact pre-change baseline for the `emoon` standalone `f4ah6o/heme` milestone series (PR 0 through Final Audit).

## 1. Pinned Repository SHAs (Baseline)

| Repository | Role | Baseline SHA | Notes |
| --- | --- | --- | --- |
| `f4ah6o/emoon` | Runtime & host | `19490c7f02a74d3ede215a5366fd9599c0d02e0d` | Post-PR #45 (`main` HEAD at start) |
| `f4ah6o/heme` | Standalone JS engine | `3eb6d71c209ac5b61f1ae6e5dd8d6cf382ca66ec` | Pinned in `integration.lock.json` (`main` HEAD) |
| `gpui-mbt/gpui.mbt` | GPU/windowing (locked baseline) | `3c06956ffdc714300be562906684ab9f14138740` | `v0.10.11`, pinned in `integration.lock.json` & `moon.mod` |
| `gpui-mbt/gpui.mbt` | GPU/windowing (PR 4 target) | `5dce36a68482a7169e4a2e858ec647219db03013` | `v0.11.0` (#325 merged upstream; synced in PR 4) |
| `electron/minimal-repro` | Unmodified 3rd-party fixture | `3a4fa9365b6278a7a4165295b1e667ddf479b53a` | Pinned in `integration.lock.json` |

## 2. Config & Toolchain Consistency Matrix

Verified automatically by `scripts/verify_baseline_consistency.mjs` in CI:

- `integration.lock.json`: `schemaVersion: 1`, declares `workspaceMembers: ["./emoon", "./heme", "./gpui.mbt"]` and 40-char SHA pins for `heme` and `gpui`.
- `moon.work`: Declares `[".", "../heme"]` so `emoon` resolves sibling `../heme` locally while `f4ah6o/gpui@0.10.11` resolves from `moon.mod` until PR 4 switches to `gpui.mbt` `v0.11.0`.
- `moon.mod`: `preferred_target = "native"`, imports `f4ah6o/heme@0.1.0` and `f4ah6o/gpui@0.10.11`.
- `flake.nix`: Aligned with CI native dependencies by adding `pkgs.zstd`, `pkgs.openssl`, and `pkgs.xorg.xorgserver` (`Xvfb`) alongside Wayland/X11/Pango/Fontconfig/Node 22.
- `scripts/bootstrap_workspace.sh`: Executable, supports `--mode dev|locked`, verifies remote URLs, clean trees, and locked SHAs in `--mode locked`.
- `.github/workflows/*.yml`: All workflows invoke `scripts/bootstrap_workspace.sh --mode locked`; stale `patch_gpui_mbtx.mbtx` guard removed from `bump-gpui.yml`.

## 3. Baseline CI Runs & Measured Metrics (`19490c7f`)

All baseline workflows on `main` @ `19490c7f02a74d3ede215a5366fd9599c0d02e0d` passed:

- `emoon CI`: Run `52897298816` (`test-and-verify` + `macos-appkit`: PASS)
- `Heme Standalone Verification (X11/Xvfb & macOS arm64)`: Run `52897298822` (4/4 jobs PASS)
- `Electron Fiddle Linux amd64 Verification`: Run `52897298872` (PASS)

Baseline artifact highlights (runner: `ubuntu-24.04`, 4 vCPU Intel Xeon Platinum 8573C, 15,983 MiB RAM):

- Linux standalone `emoon.exe`: `11,920,208` bytes (`11.37 MiB`), `neededLibsCount = 16` (includes `libstdc++.so.6` / `libgcc_s.so.1` from `native/packed/build/libemoon_unpack.a`, targeted for removal in PR 6), `prohibitedFindingCategories = 0`.
- macOS arm64 `emoon`: `10,244,136` bytes (`9.77 MiB`), 11 Apple system libs/frameworks, `prohibitedFindingCategories = 0`.
- `app-dir-e0-vertical` packed cold cache (n=5): `launchToWindowMs` p50 `101.92 ms`, `launchToFirstFrameMs` p50 `222.01 ms`, `clickToIpcRenderMs` p50 `123.32 ms`, `peakRssKb` p50 `148,572 KiB`.
- `electron/minimal-repro` packed cold cache (n=5): `launchToWindowMs` p50 `102.07 ms`, `launchToFirstFrameMs` p50 `239.00 ms`, `peakRssKb` p50 `149,668 KiB`.

## 4. Measurement Harness Overhead Capture

`scripts/measure_baseline_overhead.mjs` runs in `ci.yml` on the release `emoon.exe` binary and uploads `_work/pr0-baseline/baseline-overhead.json` (`pr0-baseline-overhead` artifact) containing:

1. Monotonic clock (`process.hrtime.bigint()`) probe overhead (n=200, ns)
2. Out-of-process `/proc/<pid>/status` `VmRSS` read overhead (n=200, us)
3. No-op subprocess spawn floor (`/bin/true`, n=30, ms)
4. `emoon.exe --self-test` baseline latency (n=10, ms)
5. `ELECTRON_RUN_AS_NODE=1 emoon.exe -e 'process.exit(0)'` baseline latency (n=10, ms)

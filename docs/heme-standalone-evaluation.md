# Phase E4: `libnode` (Default) vs. Standalone Pure MoonBit `heme` Evaluation Report

> Status: Awaiting first CI run of `e4-abba-eval-x11` to populate exact measured numbers.

## 1. Scope & Pinned Revisions

- Upstream JS engine: `context-dot-dev/blood-browser` @ `b19ecb0e0e1c3501ef0f910569a9e6e826faf8fb` (unmodified)
- Transpiler: `f4ah6o/bmoon` @ `806e4e41d780fa4eeac73982cd0793aa14d61a6f`
- Pure MoonBit JS library: `f4ah6o/heme` @ `60a41a3aba7606600891551072043d66bf5c4265`
  - Differential 240/240 (100.00%, `cross_target_diffs=0`, `wasm_diffs=0`)
  - Upstream blood-browser suite: 391/391 (100.00%)
  - Test262 (`3bdf15a6e251c469fea90cc613486b84272785a7`): 46,059 / 47,163 executed (97.66%), `transpiler_shim=0`
- Unmodified third-party Electron app: `electron/minimal-repro` @ `3a4fa9365b6278a7a4165295b1e667ddf479b53a` (CC0-1.0)

## 2. Methodology (`scripts/e4_abba_eval.mjs`)

Paired ABBA evaluation on a single `ubuntu-24.04` x86_64 runner under `xvfb-run`:
- **Backend A (`libnode` default)**: `_build/native/release/build/cmd/emoon/emoon.exe`
- **Backend B (`heme` standalone)**: `/tmp/emoon-heme-standalone/emoon-heme-standalone.exe` (zero `libnode`, zero V8, zero QuickJS)
- **Paired ABBA**: 10 blocks × `(A, B, B, A)` = 20 samples per backend (40 total runs)
- **Functional lifecycle**: 5 consecutive runs each on `app-dir-e0-vertical` and unmodified `electron/minimal-repro`
- **100x stability & RSS leak check**: 100 consecutive reload + IPC round-trip cycles (`app-dir-e4-leak`) sampling `/proc/<pid>/status` `VmRSS` & `VmHWM` at cycles 1, 10, 25, 50, 75, 100.

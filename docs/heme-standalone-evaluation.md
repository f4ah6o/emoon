# Phase E4: `libnode` (Default) vs. Standalone Pure MoonBit `heme` Evaluation Report

**Adoption Verdict**: `conditional-opt-in` — Keep `libnode`/V8 as the default `emoon` backend; ship `scripts/build_emoon_heme.mjs --standalone` as an opt-in, zero-`libnode`/V8/QuickJS build for lightweight and single-session Linux x86_64 Electron apps that prioritize binary footprint (−86.35%) and initial RSS (−21.65%).

## 1. Pinned Revisions & Provenance

| Component | Repository | Pinned Commit | Notes |
| --- | --- | --- | --- |
| Upstream JS engine | `context-dot-dev/blood-browser` | `b19ecb0e0e1c3501ef0f910569a9e6e826faf8fb` | Unmodified upstream source |
| Transpiler | `f4ah6o/bmoon` | `806e4e41d780fa4eeac73982cd0793aa14d61a6f` | Deterministic Blood-to-MoonBit emitter |
| Pure MoonBit JS library | `f4ah6o/heme` | `60a41a3aba7606600891551072043d66bf5c4265` | Differential 240/240 (100%), upstream 391/391 (100%), Test262 46,059/47,163 executed (97.66%, `transpiler_shim=0`) |
| Unmodified third-party app | `electron/minimal-repro` | `3a4fa9365b6278a7a4165295b1e667ddf479b53a` | Official Electron quick-start template (CC0-1.0) |

## 2. Measurement Environment

- **CI Run**: `52714103965` (`e4-abba-eval-x11`, artifact `e4-abba-eval-evidence` #`18226056144`)
- **Runner**: GitHub-hosted `ubuntu-24.04` (`linux/x64`), 4 vCPU (`AMD EPYC 9V74 80-Core Processor`), 15,984 MiB RAM, `xvfb-run -a -s "-screen 0 1024x768x24 -nolisten tcp"` (`DISPLAY=:99`), Node `v24.22.3` (harness only; never in app `PATH`)
- **Backend A (`libnode` default)**: `_build/native/release/build/cmd/emoon/emoon.exe` (`libnode:26.15.0`, `nodecute_profile=cute-emoon-dsh`, SHA-256 `2f7a3131f887c71d7a58fadc249ec9c4b0d2104ed8a017df84971e7fbc234034`)
- **Backend B (`heme` standalone)**: `/tmp/emoon-heme-standalone/emoon-heme-standalone.exe` (Main + Preload + Renderer in 3 isolated Pure MoonBit `f4ah6o/heme` contexts; `0` prohibited `ldd`/`readelf`/`nm`/`strings` findings; SHA-256 `cfec392c2d4e47d99866d604e9fa5cfa34320371c547b892d60df53c57cb7d02`)

## 3. Binary Footprint

| Metric | Backend A (`libnode` default) | Backend B (`heme` standalone) | Delta (B vs. A) |
| --- | ---: | ---: | ---: |
| Binary size (bytes) | 84,546,560 | 11,537,528 | −73,009,032 |
| Binary size (MiB) | 80.63 MiB | 11.00 MiB | **−86.35%** |
| Dynamic `NEEDED` libs | 16 | 16 | 0 (OS/X11/OpenSSL only) |
| `libnode`/V8/QuickJS findings | Positive control PASS | **0** | Zero JS/V8 runtime linkage |

## 4. Paired ABBA Performance & Peak RSS (20 Samples / Backend)

Executed via `scripts/e4_abba_eval.mjs` in 10 interleaved `ABBA` blocks (`ABBAABBA...`, 40 total runs on `tests/fixtures/app-dir-e0-vertical`) to eliminate runner drift and cache-order bias.

| Metric | Backend A (`libnode`) p50 | Backend A p95 (min–max) | Backend B (`heme`) p50 | Backend B p95 (min–max) | Ratio (B / A p50) |
| --- | ---: | --- | ---: | --- | ---: |
| Launch → X11 window | 211.31 ms | 217.72 ms (206.51–239.28) | 617.86 ms | 640.57 ms (594.52–647.36) | 2.92x |
| Launch → first frame | 318.44 ms | 370.82 ms (297.56–523.59) | 738.75 ms | 749.47 ms (713.74–751.21) | 2.32x |
| Click → IPC → render | 148.81 ms | 152.60 ms (147.42–154.15) | 151.25 ms | 154.24 ms (149.08–154.95) | **1.02x** |
| Quit click → exit `0` | 141.38 ms | 142.45 ms (140.16–143.42) | 142.09 ms | 143.89 ms (140.85–144.42) | **1.01x** |
| Total lifecycle | 608.33 ms | 660.78 ms (592.64–814.64) | 1,032.14 ms | 1,042.84 ms (1,013.11–1,043.33) | 1.70x |
| Peak RSS (`VmHWM`) | 190,988 kB (186.51 MiB) | 191,336 kB (190,200–191,420) | **149,640 kB (146.13 MiB)** | 150,336 kB (149,200–150,388) | **0.78x (−21.65%)** |

Key observations:
- **Automated X11 end-to-end interaction & shutdown are within 2% of parity** (`1.02x` click-to-IPC-render, `1.01x` quit-to-exit; note that both timed intervals include `xdotool` focus/click dispatch and `25 ms` `xwd` polling overhead, forming a ~130–140 ms harness floor on both backends).
- **Single-session peak RSS is 21.65% lower on `heme`** (`146.13 MiB` vs. `186.51 MiB`) because no V8 isolate/snapshot heap is mapped.
- **Cold startup is 2.32x slower (`+420 ms` to first frame)** because `heme` initializes 3 separate Pure MoonBit JS contexts (Main, Preload, Renderer) by interpreting their JS bootstrap/globals without a pre-serialized heap snapshot.

## 5. Consecutive Functional Lifecycle Verification

| Suite | Backend A (`libnode`) | Backend B (`heme` standalone) |
| --- | --- | --- |
| `app-dir-e0-vertical` (click → IPC → DOM → render → `app.quit()`) | **5/5 PASS** | **5/5 PASS** (`v8*Contexts=0`) |
| Unmodified `electron/minimal-repro` (`3a4fa936`) + X11 `WM_DELETE_WINDOW` | **5/5 PASS** | **5/5 PASS** (`v8*Contexts=0`) |
| `e2_heme_bridge_isolation_x11` (explicit-only `contextBridge` + `send`/`on`/`removeListener`) | PASS (existing CI) | **PASS** (`e3-heme-standalone-x11`) |
| `app_dir_ipc` (2-window concurrent/out-of-order/reject/reload/destroy) | PASS (existing CI) | **PASS** (`e3-heme-standalone-x11`) |
| `app_dir_notify` (2-window `on`/`once`/`off`/overflow/stale-drop) | PASS (existing CI) | **PASS** (`e3-heme-standalone-x11`) |

## 6. 100x Reload + IPC Stability & RSS Leak Check (`app-dir-e4-leak`)

100 consecutive `win.loadFile('index.html')` + `ipcRenderer.invoke` + `ipcMain.handle` round-trips inside a single process:

| Metric | Backend A (`libnode`) | Backend B (`heme` standalone) |
| --- | ---: | ---: |
| Completed cycles | 100 / 100 (exit `0`) | 100 / 100 (exit `0`) |
| Total duration | 2,059.79 ms (20.6 ms/cycle) | 7,683.09 ms (76.8 ms/cycle) |
| `VmRSS` at cycle 1 | 190,016 kB (185.56 MiB) | 146,624 kB (143.19 MiB) |
| `VmRSS` at cycle 10 | 192,268 kB (187.76 MiB) | 191,236 kB (186.75 MiB) |
| `VmRSS` at cycle 25 | 192,356 kB (187.85 MiB) | 265,444 kB (259.22 MiB) |
| `VmRSS` at cycle 50 | 192,392 kB (187.88 MiB) | 388,024 kB (378.93 MiB) |
| `VmRSS` at cycle 75 | 192,568 kB (188.05 MiB) | 511,144 kB (499.16 MiB) |
| `VmRSS` at cycle 100 | 192,964 kB (188.44 MiB) | 634,548 kB (619.68 MiB) |
| Peak `VmHWM` | 192,964 kB (188.44 MiB) | 634,548 kB (619.68 MiB) |
| Net RSS growth (`c10 → c100`) | **+696 kB (+7.73 kB/cycle)** | **+443,312 kB (+4,925.69 kB / +4.81 MiB per reload)** |

### Root Cause of `heme` Reload RSS Growth

All 100 cycles succeeded without crashes or protocol errors, but `heme` exhibits linear RSS growth of **~4.81 MiB per reload** (~2.4 MiB per retired `@engine.Context` across Preload + Renderer). MoonBit's native C runtime uses reference counting (`moonbit_incref`/`moonbit_decref`) without a cycle-collecting GC, whereas JS runtime heaps inherently contain reference cycles (e.g., `globalThis.globalThis === globalThis`, `Object.prototype.constructor.prototype === Object.prototype`, and closure environments referencing functions that capture those environments). Dropping an `@engine.Context` therefore leaves cyclic JS object graphs uncollected until process exit.

## 7. Adoption Recommendation & Follow-Up Gates

**Verdict: `conditional-opt-in`**

1. **Adopt now (opt-in `--standalone`)** for lightweight, single-session, or low-navigation Linux x86_64 Electron apps where an **11.00 MiB (−86.35%)** standalone binary with **zero `libnode`/V8/QuickJS linkage** and **21.65% lower initial peak RSS** is the primary goal.
2. **Keep `libnode` as the default backend** for general-purpose and long-lived/multi-reload Electron apps (including DeepSeek Harness Desktop and Electron Fiddle).
3. **Prerequisites before considering default-backend promotion**:
   - Add an explicit cycle-breaking `Context::dispose()` (clearing global/prototype/closure back-references or using an arena/index-based heap in `heme`) so 100x reload RSS growth drops from `+4.81 MiB/cycle` to `< 50 kB/cycle`.
   - Reduce 3-context cold initialization overhead (`738.75 ms` → `< 400 ms` first frame) via pre-built prototype/builtin templates.
   - Expand Node.js builtin coverage (`crypto`, `http`/`https`, `child_process`, streams) for heavier third-party apps.

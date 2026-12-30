# Phase E4: `libnode` (Default) vs. Standalone Pure MoonBit `heme` Evaluation Report

**Adoption Verdict**: `conditional-opt-in` — Keep `libnode`/V8 as the default `emoon` backend; ship `scripts/build_emoon_heme.mjs --standalone` as an opt-in, zero-`libnode`/V8/QuickJS build for lightweight Linux x86_64 Electron apps that prioritize binary footprint (−86.35%) and lower memory footprint (−21.65% initial peak RSS, and −16.22% lower RSS than `libnode` even after 100 reloads following `f4ah6o/heme#5`).

## 1. Pinned Revisions & Provenance

| Component | Repository | Pinned Commit | Notes |
| --- | --- | --- | --- |
| Upstream JS engine | `context-dot-dev/blood-browser` | `b19ecb0e0e1c3501ef0f910569a9e6e826faf8fb` | Unmodified upstream source |
| Transpiler | `f4ah6o/bmoon` | `806e4e41d780fa4eeac73982cd0793aa14d61a6f` | Deterministic Blood-to-MoonBit emitter |
| Pure MoonBit JS library | `f4ah6o/heme` | `3eb6d71c209ac5b61f1ae6e5dd8d6cf382ca66ec` | Includes PR #5 (`host_fn_mod` RC-cycle fix) and PR #6 (Phase E5 `@js.copy_window` bootstrap snapshot + `CompiledScript` AST reuse); differential 240/240 (100%), upstream 391/391 (100%), Test262 46,059/47,163 executed (97.66%, `transpiler_shim=0`) |
| Unmodified third-party app | `electron/minimal-repro` | `3a4fa9365b6278a7a4165295b1e667ddf479b53a` | Official Electron quick-start template (CC0-1.0) |

## 2. Measurement Environment

- **E4 Baseline CI Run (`heme@60a41a3a`, pre-fix)**: `52714103965` (`e4-abba-eval-x11`, artifact `e4-abba-eval-evidence` #`18226056144`, `ubuntu-24.04`, 4 vCPU `AMD EPYC 9V74 80-Core Processor`, 15,984 MiB RAM)
- **E4 Post-Fix CI Run (`heme@5bed16c4`, PR #5)**: `52722329308` (`e4-abba-eval-x11`, artifact `e4-abba-eval-evidence` #`18229700991`, `ubuntu-24.04`, 4 vCPU `AMD EPYC 7763 64-Core Processor`, 15,984 MiB RAM)
- **Display & Harness**: `xvfb-run -a -s "-screen 0 1024x768x24 -nolisten tcp"` (`DISPLAY=:99`), Node `v24.22.3` (harness only; never in app `PATH`)
- **Backend A (`libnode` default)**: `_build/native/release/build/cmd/emoon/emoon.exe` (`libnode:26.15.0`, `nodecute_profile=cute-emoon-dsh`, SHA-256 `2f7a3131f887c71d7a58fadc249ec9c4b0d2104ed8a017df84971e7fbc234034`)
- **Backend B (`heme` standalone)**: `/tmp/emoon-heme-standalone/emoon-heme-standalone.exe` (Main + Preload + Renderer in 3 isolated Pure MoonBit `f4ah6o/heme` contexts; `0` prohibited `ldd`/`readelf`/`nm`/`strings` findings; SHA-256 `3129826bf5aa683280b660a79c6c611a6a2198fd4d6d959dd5f4ea69e1fce8ab` at `heme@5bed16c4`)

## 3. Binary Footprint

| Metric | Backend A (`libnode` default) | Backend B (`heme` standalone @ `5bed16c4`) | Delta (B vs. A) |
| --- | ---: | ---: | ---: |
| Binary size (bytes) | 84,546,560 | 11,537,840 | −73,008,720 |
| Binary size (MiB) | 80.63 MiB | 11.00 MiB | **−86.35%** |
| Dynamic `NEEDED` libs | 16 | 16 | 0 (OS/X11/OpenSSL only) |
| `libnode`/V8/QuickJS findings | Positive control PASS | **0** | Zero JS/V8 runtime linkage |

## 4. Paired ABBA Performance & Peak RSS (20 Samples / Backend)

Executed via `scripts/e4_abba_eval.mjs` in 10 interleaved `ABBA` blocks (`ABBAABBA...`, 40 total runs on `tests/fixtures/app-dir-e0-vertical`) to eliminate runner drift and cache-order bias.

### Run `52714103965` (`AMD EPYC 9V74`, `heme@60a41a3a`)

| Metric | Backend A (`libnode`) p50 | Backend A p95 (min–max) | Backend B (`heme`) p50 | Backend B p95 (min–max) | Ratio (B / A p50) |
| --- | ---: | --- | ---: | --- | ---: |
| Launch → X11 window | 211.31 ms | 217.72 ms (206.51–239.28) | 617.86 ms | 640.57 ms (594.52–647.36) | 2.92x |
| Launch → first frame | 318.44 ms | 370.82 ms (297.56–523.59) | 738.75 ms | 749.47 ms (713.74–751.21) | 2.32x |
| Click → IPC → render | 148.81 ms | 152.60 ms (147.42–154.15) | 151.25 ms | 154.24 ms (149.08–154.95) | **1.02x** |
| Quit click → exit `0` | 141.38 ms | 142.45 ms (140.16–143.42) | 142.09 ms | 143.89 ms (140.85–144.42) | **1.01x** |
| Total lifecycle | 608.33 ms | 660.78 ms (592.64–814.64) | 1,032.14 ms | 1,042.84 ms (1,013.11–1,043.33) | 1.70x |
| Peak RSS (`VmHWM`) | 190,988 kB (186.51 MiB) | 191,336 kB (190,200–191,420) | **149,640 kB (146.13 MiB)** | 150,336 kB (149,200–150,388) | **0.78x (−21.65%)** |

### Run `52722329308` (`AMD EPYC 7763`, `heme@5bed16c4` post-fix)

| Metric | Backend A (`libnode`) p50 | Backend A p95 (min–max) | Backend B (`heme`) p50 | Backend B p95 (min–max) | Ratio (B / A p50) |
| --- | ---: | --- | ---: | --- | ---: |
| Launch → X11 window | 237.80 ms | 258.27 ms (235.09–286.23) | 1,051.70 ms | 1,076.35 ms (1,045.99–1,077.38) | 4.42x |
| Launch → first frame | 366.77 ms | 395.63 ms (362.14–414.70) | 1,210.14 ms | 1,234.74 ms (1,201.92–1,238.22) | 3.30x |
| Click → IPC → render | 135.45 ms | 137.00 ms (133.37–141.41) | 136.14 ms | 138.43 ms (135.20–139.55) | **1.01x** |
| Quit click → exit `0` | 128.95 ms | 130.44 ms (127.70–133.02) | 130.56 ms | 131.51 ms (129.02–131.58) | **1.01x** |
| Total lifecycle | 631.48 ms | 658.49 ms (626.40–689.42) | 1,477.93 ms | 1,500.83 ms (1,468.74–1,507.21) | 2.34x |
| Peak RSS (`VmHWM`) | 190,802 kB (186.33 MiB) | 191,224 kB (190,340–191,396) | **148,678 kB (145.19 MiB)** | 149,128 kB (148,228–149,160) | **0.78x (−22.08%)** |

Key observations:
- **Automated X11 end-to-end interaction & shutdown are within 1–2% of parity** across both runner SKUs (`1.01x–1.02x` click-to-IPC-render, `1.01x` quit-to-exit; both intervals include `xdotool` focus/click dispatch and `25 ms` `xwd` polling overhead, forming a ~125–140 ms harness floor on both backends).
- **Single-session peak RSS is ~22% lower on `heme`** (`145.19–146.13 MiB` vs. `186.33–186.51 MiB`) because no V8 isolate/snapshot heap is mapped.
- **Cold startup is 2.32x–3.30x slower** depending on single-core CPU generation (`EPYC 9V74` vs. `EPYC 7763`) because `heme` initializes 3 separate Pure MoonBit JS contexts (Main, Preload, Renderer) by interpreting their JS bootstrap/globals without a pre-serialized heap snapshot.

## 5. Consecutive Functional Lifecycle Verification

| Suite | Backend A (`libnode`) | Backend B (`heme` standalone @ `5bed16c4`) |
| --- | --- | --- |
| `app-dir-e0-vertical` (click → IPC → DOM → render → `app.quit()`) | **5/5 PASS** | **5/5 PASS** (`v8*Contexts=0`) |
| Unmodified `electron/minimal-repro` (`3a4fa936`) + X11 `WM_DELETE_WINDOW` | **5/5 PASS** | **5/5 PASS** (`v8*Contexts=0`) |
| `e2_heme_bridge_isolation_x11` (explicit-only `contextBridge` + `send`/`on`/`removeListener`) | PASS (existing CI) | **PASS** (`e3-heme-standalone-x11`) |
| `app_dir_ipc` (2-window concurrent/out-of-order/reject/reload/destroy) | PASS (existing CI) | **PASS** (`e3-heme-standalone-x11`) |
| `app_dir_notify` (2-window `on`/`once`/`off`/overflow/stale-drop) | PASS (existing CI) | **PASS** (`e3-heme-standalone-x11`) |

## 6. 100x Reload + IPC Stability & RSS Leak Check (`app-dir-e4-leak`)

100 consecutive `win.loadFile('index.html')` + `ipcRenderer.invoke` + `ipcMain.handle` round-trips inside a single process:

| Metric | Backend A (`libnode`, Run `52722329308`) | Backend B BEFORE (`heme@60a41a3a`, Run `52714103965`) | Backend B AFTER (`heme@5bed16c4`, Run `52722329308`) | Delta (After vs. Before) |
| --- | ---: | ---: | ---: | ---: |
| Completed cycles | 100 / 100 (exit `0`) | 100 / 100 (exit `0`) | 100 / 100 (exit `0`) | Maintained |
| Total duration | 2,665.81 ms (26.7 ms/cycle) | 7,683.09 ms (76.8 ms/cycle) | 9,949.55 ms (99.5 ms/cycle, EPYC 7763) | CPU-SKU dependent |
| `VmRSS` at cycle 1 | 188,840 kB (184.41 MiB) | 146,624 kB (143.19 MiB) | 146,568 kB (143.13 MiB) | −56 kB |
| `VmRSS` at cycle 10 | 192,004 kB (187.50 MiB) | 191,236 kB (186.75 MiB) | 153,700 kB (150.10 MiB) | **−37,536 kB** |
| `VmRSS` at cycle 25 | 192,096 kB (187.59 MiB) | 265,444 kB (259.22 MiB) | 151,428 kB (147.88 MiB) | **−114,016 kB** |
| `VmRSS` at cycle 50 | 192,124 kB (187.62 MiB) | 388,024 kB (378.93 MiB) | 153,764 kB (150.16 MiB) | **−234,260 kB** |
| `VmRSS` at cycle 75 | 192,280 kB (187.77 MiB) | 511,144 kB (499.16 MiB) | 157,888 kB (154.19 MiB) | **−353,256 kB** |
| `VmRSS` at cycle 100 | 192,652 kB (188.14 MiB) | 634,548 kB (619.68 MiB) | **161,404 kB (157.62 MiB)** | **−473,144 kB (−74.56%)** |
| Peak `VmHWM` | 192,652 kB (188.14 MiB) | 634,548 kB (619.68 MiB) | **161,404 kB (157.62 MiB)** | **−473,144 kB (−74.56%)** |
| Net RSS growth (`c10 → c100`) | **+648 kB (+7.20 kB/cycle)** | +443,312 kB (+4,925.69 kB / +4.81 MiB/cycle) | **+7,704 kB (+85.60 kB/cycle)** | **−98.26% (−57.5x)** |

### Root Cause & Verified Fix (`f4ah6o/heme#5`)

- **Verified Root Cause**: `f4ah6o/heme`'s `@js.Runtime` already stores JS objects in an index-based arena (`rt.heap : Array[UInt64]`), so JS object cycles inside the arena do **not** create MoonBit native RC cycles. The actual leak was a single MoonBit native reference-counting cycle in `engine/host_api.mbt` (`Context::ensure_host_mod`), which registered a closure capturing `self : Context` inside `self.rt.mods`: `Context -> Runtime -> mods -> closure -> Context`. Because `Runtime::close()` does not clear `rt.mods`, every disposed host-enabled `Context` leaked its entire ~2.4 MiB `@js.Runtime` arena (`× 2` for Preload + Renderer = `+4.81 MiB/reload`).
- **Fix (`f4ah6o/heme#5`, `5bed16c4`)**: Replaced the capturing closure with a top-level non-capturing `host_fn_mod` dispatch shim and a recycled `host_ctx_slots : Array[Context?]` registry cleared in `Context::finalize_dispose()`, storing `(slot_id, self.id)` in native function hidden state via `Runtime::new_native_with` and validating `ctx.id` on dispatch.
- **Result & Regression Gate**: 100x reload RSS growth dropped by **98.26%** (`+443,312 kB` → `+7,704 kB`), and peak `VmHWM` after 100 reloads is now **`157.62 MiB`**, remaining **30.52 MiB (−16.22%) lower than `libnode` (`188.14 MiB`)**. `scripts/e4_abba_eval.mjs` now enforces `--max-heme-rss-growth-per-cycle-kb` (default `250 kB/cycle`) so any RC-cycle regression fails CI immediately.

## 7. Phase E5: Cold Startup Optimization (`< 400 ms`) & 1,000x Reload Convergence

### Implemented Optimizations (`f4ah6o/heme#6` + `f4ah6o/emoon#36`)

1. **Pre-initialized builtins / Runtime bootstrap template (`@engine.warm_bootstrap_template()` + `@engine.Context::new()`)**: Deep-clones a lazily warmed `@js.Runtime` template via `@js.copy_window` (preserving strict realm isolation with fresh mutable state and unique odd object serials) instead of re-running `init_atoms` and all 13 builtin installers per realm.
2. **Pre-compiled bootstrap AST sharing (`@engine.compile_script` + `eval_compiled`)**: Shares immutable `CompiledScript` ASTs in a bounded process-wide cache (max 64 entries, 1 KiB–512 KiB) across Main/Preload/Renderer realms and document reloads, with aligned `<dom-bootstrap>` payloads so Renderer gets a `parse_ms=0` cache hit from Preload.
3. **Eliminating redundant initialization**: Replaced the Main-process `electron_virtual_module_js()` double-JSON/regex/`new Function` round-trip with direct static evaluation (`prepare_electron_factory_js`), separated dynamic preload/renderer variables from static cacheable scripts, and switched `JSON.stringify` lookup to lazy zero-parse `get_global`/`get_property`.

### Decomposed Startup Profile (`EMOON_STARTUP_PROFILE=1`, `Intel(R) Xeon(R) 6975P-C`, 5 runs p50)

| Stage | Sub-phase | p50 | Notes |
| --- | --- | ---: | --- |
| Runtime & builtins | Cold template (`warm_bootstrap_template`) | 1 ms | Once per process; Main/Preload/Renderer clone p50 = `0 ms` each |
| Main | `host_register` / `bootstrap_eval` / `electron_factory_eval` / `entry_eval` | 0 / 3 / 12 / 3 ms | `<electron-virtual-module>` 137 KiB: parse `9 ms` + eval `1 ms` |
| Window | `window.create` (X11/EGL/GPUI) | 50 ms | Native window & surface setup |
| Preload | `dom_bootstrap` / `setup_eval` / `user_eval` / `bridge_expose` | 20 / 1 / 0 / 1 ms | `<dom-bootstrap>` 215 KiB: parse `16 ms` + eval `3 ms` |
| Document | `html_css_init` / `pre_script_render` | 0 / 52 ms | Initial GPUI paint |
| Renderer | `host_register` / `dom_bootstrap` / `dom_init` / `user_scripts` / `first_frame_sync` | 0 / 4 / 6 / 2 / 2 ms | `<dom-bootstrap>` `cache_hit=true` (`parse_ms=0`, `eval_ms=3`) |

### Same-Runner ABBA Results by CPU SKU (20 Samples / Variant)

#### `Intel(R) Xeon(R) 6975P-C` — Same-Runner Before vs. After (`e5-startup-eval-x11`, Run `52737844221`, artifact #`18235317950`)

| Metric | Baseline `heme@5bed16c4` p50 (p95) | Optimized `heme@3eb6d71c` p50 (p95) | Delta (p50) |
| --- | ---: | ---: | ---: |
| Launch → X11 window | 460.43 ms (469.75) | **76.36 ms (78.14)** | **−83.42% (6.03x)** |
| Launch → first frame | 570.39 ms (583.67) | **172.78 ms (195.76)** | **−69.71% (3.30x)** |
| Total lifecycle | 808.70 ms (823.08) | **413.50 ms (435.64)** | **−48.87%** |
| Peak RSS (`VmHWM`) | 149,108 kB (149,400) | **148,346 kB (148,864)** | **−0.51%** |
| Binary size | 11,537,832 B (11.00 MiB) | 11,679,088 B (11.14 MiB) | +141 kB (+1.22%) |

#### `AMD EPYC 7763 64-Core Processor` — `libnode` vs. Optimized `heme` (`e4-abba-eval-x11`, Run `52737844221`, artifact #`18235013523`)

| Metric | Backend A (`libnode`) p50 (p95) | Backend B (`heme@3eb6d71c`) p50 (p95) | Ratio (B / A p50) |
| --- | ---: | ---: | ---: |
| Launch → X11 window | 245.12 ms (273.18) | **118.35 ms (122.53)** | **0.48x (2.07x faster)** |
| Launch → first frame | 403.29 ms (410.91) | **280.52 ms (286.69)** | **0.70x (−30.4% faster)** |
| Click → IPC → render | 137.47 ms (139.18) | 138.45 ms (140.42) | 1.01x |
| Quit click → exit `0` | 132.87 ms (134.09) | 132.16 ms (133.33) | 0.99x |
| Total lifecycle | 673.53 ms (680.64) | **551.66 ms (557.56)** | **0.82x** |
| Peak RSS (`VmHWM`) | 190,620 kB (191,012) | **148,192 kB (148,604)** | **0.78x (−22.26%)** |

### 1,000x Reload RSS Convergence (`e5-startup-eval-x11`, Run `52737844221`)

- Completed **1,000 / 1,000** consecutive reloads + IPC round-trips in `19,093.39 ms` (**`19.09 ms/cycle`**, exit `0`).
- `VmRSS` milestones: `c1=144,504`, `c10=147,892`, `c25=150,636`, `c50=153,072`, `c75=156,404`, `c100=160,464`, `c250=178,336`, `c500=206,032`, `c750=238,104`, `c1000=266,896 kB`.
- Net slope (`c10 → c1000`): **`+120.21 kB/cycle`** (`c10→c100`: `139.69`, `c100→c500`: `113.92`, `c500→c1000`: `121.73 kB/cycle`) — stable linear residual (97.6% below the pre-E4-fix `4,926 kB/cycle`), though not yet zero-slope plateau at 1,000x.

## 8. Adoption Recommendation & Follow-Up Gates

**Verdict: `conditional-opt-in`**

1. **Adopt now (opt-in `--standalone`)** for lightweight and multi-reload Linux x86_64 Electron apps where an **11.14 MiB (−86.20%)** standalone binary with **zero `libnode`/V8/QuickJS linkage**, **faster-than-`libnode` cold first frame (`172.78–280.52 ms` p50)**, **−22% initial peak RSS**, and **−16% lower RSS even after 100 reloads** is the primary goal.
2. **Keep `libnode` as the default backend** for general-purpose Electron apps requiring broad Node.js builtin APIs (including DeepSeek Harness Desktop and Electron Fiddle).
3. **Follow-up gates before considering default-backend promotion**:
   - ~~Eliminate the 100x reload RSS leak (`+4.81 MiB/cycle`)~~ — **RESOLVED** in `f4ah6o/heme#5` (`5bed16c4`): dropped 98.26% to `+85.60–140.09 kB/cycle`, guarded by `scripts/e4_abba_eval.mjs` (`<= 250 kB/cycle`).
   - ~~Reduce 3-context cold initialization overhead (`738.75–1,210.14 ms` → `< 400 ms` first frame)~~ — **RESOLVED** in Phase E5 (`f4ah6o/heme#6` + `f4ah6o/emoon#36`): `172.78 ms` p50 on `Intel Xeon 6975P-C` (−69.71%) and `280.52 ms` p50 on `AMD EPYC 7763` (−76.82%, `0.70x` vs `libnode`).
   - Investigate the remaining `~120 kB/cycle` residual RSS growth across 1,000x reloads toward a zero-slope plateau.
   - Expand Node.js builtin coverage (`crypto`, `http`/`https`, `child_process`, streams) for heavier third-party apps.

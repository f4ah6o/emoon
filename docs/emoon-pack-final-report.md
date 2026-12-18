# emoon packed macOS arm64 port — Phase 9 final report

Status: final regression, artifact rebuild, isolated real-layout smoke, and
performance measurements completed on macOS 27.3 (build 26C62), Apple M2
(arm64, 8 CPUs, 8 GiB RAM), Node v26.15.1, MoonBit `0.1.20261207`. Working
tree: `codex/moonbit-pack-macos-arm64`, HEAD
`2d0bf058f4bd5f5832267ae603f5eccb46d31148`.

This report records the final state after Phases 0–9. It does not treat
unverified behavior as passed. In particular, interactive DSH UI operations
(NSOpenPanel, chat send/streaming) were not executed, and no real Linux
execution or real C++ v1 differential was run.

## 1. Final result at a glance

| Item | Final value |
| --- | --- |
| Final artifact | `/Users/obara/Documents/ChatGPT/emoon/dist/dsh` |
| Size / mode | **487,922,992 bytes** (465.32 MiB), `0755` |
| SHA-256 | `da9435b65726eda60c445ef622af92742e1cc855238ab6f7eaa73d6ece2233e5` |
| Built from | HEAD `2d0bf05` (includes Phase 5 native zstd + read-only v1 changes) with the Phase 9 runtime `_build/check/phase9-macos-dsh-runtime` |
| Determinism | Two independent builds with the same inputs produced byte-identical output (`cmp` equal, same SHA-256); second build output kept at `_build/check/phase9-final/rebuild/dsh` |
| Format / carrier | thin arm64 `MH_EXECUTE`, one `__EMOON,__packed` section, 382,758,875 bytes at file offset 69,746,688; ad-hoc signature; strict probe `valid` |
| Compression | deflate level 6; image 382,758,875 bytes = **36.08 %** of 1,060,827,974 plaintext bytes; payload 375,450,871 bytes (35.39 %); cache key `9e8f9fa8454de4f17118a615dbb01862a5729525fb218260bf9705bea4592b5a` (unchanged from Phase 7) |
| Build time | 81 s total each run (whole-second counters): staging 7 s, relink+pack+sign+verify+probe 71 s, with `--verify-input-hashes` |
| Regression | **9/9 suites PASS**, **298 passed / 0 failed / 2 explicit host-filesystem skips** in the counted suites; 3 additional assertion-based suites passed |
| Real isolated smoke | **22/22 checks PASS** on the final binary, one disposable HOME for sequential cold and warm launches; both reached an on-screen layer-0 main window and captured screenshots |
| Cold launch timing | cache `resources/app/package.json` at 24,921 ms; render marker 25,254 ms; first on-screen layer-0 window 27,307 ms; stopped 38,017 ms after launch |
| Warm launch timing | render marker 11,785 ms; first on-screen layer-0 window 13,921 ms; stopped 24,481 ms after launch; cache tree digest, root/helper inode+mtime, and parent entries unchanged (no re-extraction) |
| Extracted cache | 29,746 files, 5,118 directories, 1,060,827,974 logical bytes, 1,170,374,656 allocated bytes (`du`), root mode `0700`; helper `resources/helpers/emoon-open-dialog` 54,912 bytes, mode `0700`, SHA-256 `4e003a209e2d7fc15de0ce9d22286022048d920b2f19fbfbe4917903e071abe6` |

The previous Phase 7 artifact was 487,904,560 bytes (SHA-256
`bb9a43f563f8099e90d122b38d206995b672937bcd8c123d478fc7b61d857ac1`). The
Phase 9 rebuild grew by 18,432 bytes; the v2 image and cache key did not
change, while the `__EMOON,__packed` file offset moved from 69,730,304 to
69,746,688. The old artifact was atomically replaced only after the new build
succeeded; `dist/dsh` was verified again after publication.

Artifact checks (`_build/check/phase9-final/dsh-artifact-inspect.txt`):

- `codesign --verify --strict --verbose=2`: valid on disk, satisfies its
  Designated Requirement; `codesign -dv`: `Signature=adhoc`,
  `TeamIdentifier=not set`, `Info.plist=not bound`.
- `lipo -info` / `-verify_arch arm64`: thin arm64; PASS.
- `emoon-unpack-probe.exe --probe dist/dsh`: `valid`.
- `otool -l`: `__EMOON,__packed`, size `0x16d06fdb` =
  382,758,875 bytes, offset 69,746,688, align `2^0`, flags 0.
- `build_macos_dsh.sh` published with no `.emoon-relink-*` siblings left in
  `dist/`; the DSH checkout tracked status stayed clean.

Exact artifact commands (from the worktree root):

```sh
export MOON_HOME="$HOME/src/emoon-macos-arm64/_build/darwin-moon-home"
export EMOON_LIBNODE_DIR="$HOME/src/emoon-macos-arm64/_build/darwin-node24-stage"
export EMOON_NODE="$HOME/.local/share/vite-plus/js_runtime/node/26.15.1/bin/node"
bash scripts/stage_moonbit_zstd.sh
moon build --frozen --target native --release cmd/emoon_pack cmd/emoon_unpack_probe
# MoonBit reported "no work to do": the HEAD packer/probe artifacts were current
bash scripts/build_macos_runtime.sh _build/check/phase9-macos-dsh-runtime
bash scripts/build_macos_dsh.sh \
  --dsh-dir /Users/obara/Documents/ChatGPT/emoon/_build/check/dsh \
  --out /Users/obara/Documents/ChatGPT/emoon/dist/dsh \
  --runtime-build "$PWD/_build/check/phase9-macos-dsh-runtime" \
  --asar-module /Users/obara/Documents/ChatGPT/emoon/_build/check/dsh/node_modules/.pnpm/@electron+asar@3.4.1/node_modules/@electron/asar/lib/asar.js \
  --verify-input-hashes --metadata "$EVID/phase9-dsh-build.json"
```

The second, determinism run used the same command with `--out
$EVID/rebuild/dsh` and `--metadata $EVID/phase9-dsh-rebuild.json`. Runtime
build evidence: 51.61 s wall, 1,198,260,224 bytes maximum RSS, runtime
105,022,840 bytes SHA-256
`881387b258a9aae979cb31f0476b633d4cd3ac86f5dd6f377a7ad14d962c7251`, helper
54,912 bytes SHA-256 `4e003a...7e071abe6`, relink plan 41,122 bytes. The
packer SHA-256 is
`baf9208775bbb42b29c83fde155735f2c7609464f09686a4f0be47df61442cdc`
(1,372,608 bytes); probe SHA-256 is
`b1907f441d1b69eed3f7b774d5f3e226631203891a27c7d8f47de25ecc180b2b`
(1,550,712 bytes).

Input/packaging facts recorded in the build metadata: DSH checkout
`_build/check/dsh` revision
`35e5b3bb2f124ce10d4a353426c49afcacb374b0`, `0.3.0-rc.3`; packaged input
reused (`packaged_during_this_run: false`); staged distribution 29,746 files,
5,118 directories, 1,060,827,974 bytes (asar 247,687,200 bytes / 27,699
entries, 845 license files, 27 native-module entries of which 21 active and 6
foreign-platform prebuilds inactive). No DSH source was modified.

## 2. Phase history (commits already on origin branch)

| Phase / commit | Implementation and primary tests / docs |
| --- | --- |
| Phase 0 `8562f91` | v2 format design, source-only v1 baseline and independent v1 fixture ledger (`tests/fixtures/packed-v1`). Historical baseline is preserved with a superseded note. |
| Phase 1 `6eac36d` | Pure MoonBit v2 format validation (footer, manifest, paths, metadata, Unicode casefold, golden vectors) in `packed/format`. |
| Phase 2 `db73e4d` | Streaming SHA-256 and chunk codecs (store/deflate with zstd seam) in `packed/compression`; pure native/wasm-gc tests and Python golden vectors. |
| Phase 3 `938522f` | Secure macOS builder `emoon-pack` (`cmd/emoon_pack`, `packed/builder`, `packed/platform` FFI) and `emoon_pack_v2.mjs`. |
| Phase 4 `447b39e` | Verified v2 extractor/cache (`packed/extractor`), `emoon-unpack-probe`, secure cache publication/validation, `emoon_unpack_v2.mjs`. |
| Phase 5 carrier `e592133` | Strict ELF64 and thin arm64 Mach-O carrier probing (`packed/executable`) and extractor integration; no permissive fallback to bare. |
| Phase 6 `d140c1e` | Mach-O relink plan capture, `scripts/pack_macos_relink.mjs`, `--image-only`/relink, runtime self-extraction (`cmd/emoon`), ad-hoc signing/strict verify, `emoon_macho_relink_v2.mjs` (18 checks), `docs/macos-arm64-packed.md`. |
| Phase 7 `c8f2c86` | DSH staging (`scripts/stage_electron_dist.mjs`), single-file build (`scripts/build_macos_dsh.sh`), packaged helper resolution (`electron_v2/electron_module_js.mbt`), `macos_dsh_build.mjs`, helper/staging acceptance, `docs/macos-arm64-dsh.md`, first real DSH cold smoke. |
| Phase 5 zstd/v1 `2d0bf05` | Native zstd backend in `packed/zstd` wired through `@compression`/builder/CLI; read-only v1 reader in `packed/legacy`; v1 probe/extract and `emoon/packed-v1` cache in `packed/extractor/legacy.mbt`; `docs/emoon-pack-v1-compat.md`. |
| Phase 8 / Task 1 | Interactive DSH UI operations were **not completed or verified**; see blockers in §7. No Phase 8 commit is claimed. |
| Phase 9 (this work) | Final HEAD rebuild (zstd/v1 included), deterministic rerun, comprehensive `scripts/test_macos_port.sh` regression, cold+warm real DSH smoke on one HOME, `scripts/bench_macos_packed.mjs` microbenchmark, final report and README/doc consistency updates. No product code changed. |

## 3. Regression results (final run)

Runner: `scripts/test_macos_port.sh` (Bash, run from the worktree root). It
resolves Node/MoonBit/packer/probe/runtime/@electron/asar from the
environment, runs every suite even after a failure, distinguishes PASS, FAIL
and SKIP, refuses to count a suite that exits 0 without its expected PASS
summary, and exits non-zero if any suite FAILs. Logs and machine-readable
summary: `_build/check/phase9-final/regression/summary.json`.

Command:

```sh
export MOON_HOME="$HOME/src/emoon-macos-arm64/_build/darwin-moon-home"
export EMOON_LIBNODE_DIR="$HOME/src/emoon-macos-arm64/_build/darwin-node24-stage"
export EMOON_NODE="$HOME/.local/share/vite-plus/js_runtime/node/26.15.1/bin/node"
scripts/test_macos_port.sh \
  --runtime-build _build/check/phase9-macos-dsh-runtime \
  --log-dir /Users/obara/Documents/ChatGPT/emoon/_build/check/phase9-final/regression
```

Final result:

| Suite | Result | Passed / failed / skipped |
| --- | --- | --- |
| `moon-native` — MoonBit native tests for `packed/{format,compression,builder,platform,extractor,executable,legacy,zstd}` | PASS | **117 / 0 / 0** |
| `moon-wasm` — MoonBit wasm-gc tests for `packed/{format,compression,builder,executable,legacy,zstd}` | PASS | **106 / 0 / 0** |
| `emoon-pack-v2` — `tests/acceptance/emoon_pack_v2.mjs` | PASS | **29 / 0 / 2** |
| `emoon-unpack-v2` — `tests/acceptance/emoon_unpack_v2.mjs` | PASS | **18 / 0 / 0** |
| `emoon-legacy-v1` — `tests/acceptance/emoon_legacy_v1.mjs` | PASS | **10 / 0 / 0** |
| `electron-virtual-module` — helper resolution / Electron module | PASS | 4 PASS lines (assertion script; no numeric summary) |
| `stage-electron-dist` — `tests/acceptance/stage_electron_dist.mjs` (Linux + macOS `.app` fixtures) | PASS | assertion script |
| `macos-dsh-build` — synthetic packaged `.app`, real runtime/relinker, cold+warm launch, deterministic rerun, failure cleanup | PASS | assertion script; output 104,428,816 bytes, SHA-256 `3e372c2c0067e26bd824d060994fdcb635ea42daa8a209c789817b5c626c4a33`, cold 916 ms / warm 909 ms, helper mode `0700` |
| `macho-relink-v2` — `tests/acceptance/emoon_macho_relink_v2.mjs` on the Phase 9 runtime | PASS | **18 / 0 / 0** checks |

Totals reported by the runner: **9 suites total, 9 PASS, 0 FAIL, 0 SKIP**.
Across the six suites that print numeric counts: **298 passed, 0 failed, 2
skipped**. The two skips are the known host-filesystem cases in
`emoon_pack_v2.mjs`, not passes and not product failures:

- invalid UTF-8 filename e2e — APFS rejects creation of invalid UTF-8 filename
  bytes (`EILSEQ`); covered by the pure builder unit tests.
- caseless collision filename e2e — APFS folds `Readme.txt`/`readme.txt` to
  one name; covered by builder wasm-gc and native unit tests.

Built-in runner dependency handling was not bypassed: if the runtime build or
@electron/asar is absent, `macos-dsh-build` / relink / stage suites are reported
as SKIP with the missing dependency rather than a pass; missing
`_build/zstd-stage/lib/libzstd.a` without `EMOON_LIBNODE_DIR` skips the native
MoonBit suite with instructions. On this run every dependency was present.
`electron_v2` native MoonBit tests remain a pre-existing Linux-linked build
limitation (missing `native/libnode_shim/build/libnode.rsp` on Darwin) and are
not part of this runner; the JS helper acceptance above did run and pass.

### Test-only fix found during final regression

The first Phase 9 runner attempt passed 8/9 suites and failed `macho-relink-v2`
at its check after the bare `--app-dir` run:
`AssertionError: bare --app-dir left emoon processes behind`. The listed
process was the Node test runner's own command line, because the runner passed
the absolute runtime path and the test's `residualProcesses(needle)` matched
any `ps` line containing that substring. No emoon process was actually left
behind, and the fixture had exited cleanly.

Minimal test-only fix in `tests/acceptance/emoon_macho_relink_v2.mjs` (10 lines
changed, product code untouched): match the executable at the start of the
`ps` command line (`command === needle || command.startsWith(needle + " ")`)
instead of arbitrary substring containment. Rerunning the complete suite
then passed 9/9 and 18/18 relink checks. First-attempt logs are preserved under
`_build/check/phase9-final/regression-attempt1-harness-false-positive/`.

## 4. Real isolated cold + warm DSH smoke

Harness: `_build/check/phase9-final/smoke/run-phase9-smoke.sh` (uncommitted
evidence helper) launching **only** `/Users/obara/Documents/ChatGPT/emoon/dist/dsh`.
It uses `env -i` with `HOME`, `TMPDIR`, XDG directories, `DSH_HOME`,
`EMOON_USER_DATA_DIR` inside one disposable canonical
`/private/var/.../emoon-dsh-phase9-smoke.*` root, `PATH=/usr/bin:/bin:/usr/sbin:/sbin`
(no Node/pnpm/MoonBit), no `DSH_APP_DIR`, `EMOON_BIN`,
`DSH_DESKTOP_PRIMARY_RUNTIME_DIR`, `ELECTRON_RUN_AS_NODE`, or `NODE_OPTIONS`;
dummy `DEEPSEEK_API_KEY=dsh-sandbox-dummy-key`. It runs under
`_build/check/isolation/macos/dsh-sandbox.sb` (Seatbelt: deny external
network, allow loopback and writes only inside the disposable root) with the
loopback dummy API/egress proxy (`_build/check/isolation/dummy-proxy.mjs`,
marker `dsh-sandbox-ok`).

One disposable HOME/TMPDIR was kept for two sequential launches of the same
binary:

1. **cold** — cache absent before launch; launch extracts and publishes it.
2. **warm** — same HOME, same binary, cache already present; launch must
   reuse it without rewriting files or creating staging entries.

Evidence: `_build/check/phase9-final/smoke/evidence/evidence.json` (plus
`cold/`, `warm/`, `proxy-trace.ndjson`, logs and cache snapshots). The old
Phase 7 evidence at `_build/check/phase7-smoke/evidence/` was not overwritten.

### Checks and observations

- Preflight: `curl https://example.com` inside Seatbelt exited 7
  (`Failed to connect ... after 4 ms`); loopback `/healthz` returned
  `{"ok":true,...,"marker":"dsh-sandbox-ok"}`.
- Mock trace across both launches: 4 events — 2 blocked external `CONNECT
  harness.deepseek.com:443` events and 2 loopback OTLP sink `POST /v1/logs`
  events; no external request succeeded. `dummy-proxy-stopped`, no residual binary/cache process
  after each SIGTERM, and the disposable root was removed before exit.
- Cold cache snapshot before launch had no cache. After cold: cache key
  `9e8f9fa8...2b5a`, 29,746 files, 5,118 directories, 1,060,827,974 logical
  bytes, 1,170,374,656 allocated bytes, root mode `0700`, helper mode `0700`
  with SHA-256 `4e003a...7e071abe6` matching build metadata. Parent entries:
  the key directory and its persistent hardened `<key>.lock` file only.
- Cold stdout contained the managed-window/render lines, document submitted,
  renderer executed and `dsh web: http://127.0.0.1:<port>/?token=<redacted>`
  marker; stderr had 28 `emoon: ipcMain.handle registered` lines and no
  application error lines. Warm stdout/stderr had the same shape (5 stdout
  lines, 28 stderr lines).
- Both launches: WindowServer reported an on-screen `layer=0` window
  1280x852 at (358,80), `owner=dsh`, `name=emoon`; capture produced two
  non-empty PNGs per launch with no screencapture error.
- Warm cache before/after snapshots: tree digest
  `9d3290b24a3194151b6ceb9e1d163971c5e1e90bb7372126944e46bc883a599b`
  identical for cold-after, warm-before and warm-after; root inode/mtime,
  helper inode/mtime, and parent entry list unchanged; no `.tmp-*` staging
  entries. This is positive evidence that warm launch performed no
  re-extraction.
- Screenshot SHA-256 values (identical between cold and warm):
  `screenshot-1.png` 25,483 bytes,
  `915c24fcc5b0c8deb9c2f4073c7c8b2bd6b9bad61e0536ade845e8c187902c43`;
  `screenshot-2.png` 40,013 bytes,
  `74c0684e1eeaa660e2a4eadf44f99fcb40c493d677f1ab7af8627ddcb75de70b`.
  Visual inspection of both `screenshot-2.png` images confirms the DSH main
  workspace/sidebar, “New Session”, workspace row and prompt composer are
  rendered. The images also visibly show the known text truncation/clipping
  (e.g. sidebar labels cut off) and the window title `emoon`; this is not
  fixed by Phase 9.

### Timing table (single run, ms relative to launch before spawn)

Times are measured by a Bash poll loop (200 ms sleep; each `CGWindowList`
probe is a separate process), so they are observation times including polling
granularity, not instrumented in-process timestamps.

| Event | Cold | Warm |
| --- | ---: | ---: |
| `resources/app/package.json` visible in cache | 24,921 | n/a (cache pre-existing) |
| render/preload/dsh web marker observed | 25,254 | 11,785 |
| first on-screen layer-0 main window observed | 27,307 | 13,921 |
| capture 1 | 31,528 | 18,004 |
| capture 2 | 37,801 | 24,220 |
| process stopped (after capture sleeps) | 38,017 | 24,481 |

All 22 evidence checks passed (`passed: 22, failed: 0, ok: true`). The warm
timing is the measurement of a second launch on the same HOME; it is not a
claim about cold-start performance with a primed OS page cache beyond what was
observed.

## 5. Performance and size measurements

### 5.1 Final artifact build and launch

| Measurement | Value | Definition / caveat |
| --- | ---: | --- |
| Runtime build | 51.61 s | `/usr/bin/time -l` wall for `build_macos_runtime.sh` in a new directory, warm toolchain caches; max RSS 1,198,260,224 bytes |
| Final build total | 81 s (both builds) | `build_macos_dsh.sh --verify-input-hashes`; whole-second counter; metadata `stage_seconds: 7`, `relink_seconds: 71` |
| Staging | 7 s | stage packaged `.app` Resources with @electron/asar; 29,746 files, 1,060,827,974 bytes |
| Relink/compress/sign/verify | 71 s | includes emoon-pack deflate-6 image, Mach-O relink, ad-hoc sign, strict codesign/lipo/probe and input hash re-verification |
| Staging size (logical) | 1,060,827,974 bytes (1,011.68 MiB) | regular-file bytes in distribution |
| Final artifact | 487,922,992 bytes (465.32 MiB) | includes ~69.75 MB runtime/code/signature plus 382.76 MB image |
| v2 image / payload | 382,758,875 / 375,450,871 bytes | 36.08 % / 35.39 % of staging bytes; 63.92 % / 64.61 % smaller than plaintext |
| Extracted cache | 1,170,374,656 allocated bytes (1,116.16 MiB) | `du -sk`; 29,746 files, 5,118 dirs |
| Cold launch to cache ready | 24.9 s | first polling observation of cache `resources/app/package.json` |
| Cold launch to first main window | 27.3 s | WindowServer on-screen layer-0 window >= 200x200 |
| Warm launch to first main window | 13.9 s | same HOME; no re-extraction |

These are one-run reference values on the host above; no statistical spread
was measured for the DSH build/launch. The cold/warm smoke ran without other
Phase 9 test/benchmark jobs active.

### 5.2 Synthetic packed-tool microbenchmark

Script: `scripts/bench_macos_packed.mjs` (Node ESM, executable). Evidence:
`_build/check/phase9-final/bench/bench-macos-packed.json` and
`_build/check/phase9-final/logs/bench-macos-packed.log`.

Host: Apple M2, 8 CPUs, 8,589,934,592 bytes RAM, macOS 27.3 (build 26C62),
arm64, Node v26.15.1. Measured binaries: packer SHA-256
`baf9208775bbb42b29c83fde155735f2c7609464f09686a4f0be47df61442cdc`,
probe SHA-256
`b1907f441d1b69eed3f7b774d5f3e226631203891a27c7d8f47de25ecc180b2b`.

Method:

- Two deterministic synthetic distributions are generated in a fresh
  canonical temporary directory:
  - **small-files**: 3,000 files x 4,096 bytes = 12,288,000 bytes (11.72 MiB),
    mixed compressible text, random binary and zero-filled files in nested
    directories (662 extracted directories including root).
  - **large-files**: 3 files x 8,388,608 bytes = 25,165,824 bytes (24.00 MiB)
    — cyclic compressible text, incompressible random and half/half mixed
    content; each file exceeds the 4 MiB chunk limit (6 chunks total, 2
    extracted directories).
- Carrier is a synthetic structurally valid 128-byte ELF64 prefix with a v2
  tail image. It is used only so the pure MoonBit probe can verify, and the
  extractor can extract, the image on macOS. It is **not** a runnable Linux
  ELF and nothing here is Linux execution or a C++ differential.
- Pack is one `emoon-pack --runtime <synthetic> --dir <dist> --out <packed>
  --compression <store|deflate|zstd> [--level N]` run per point (deflate level
  6, zstd level 3, store ignores level). Wall time is Node `performance.now()`
  around the spawn (includes process startup); maximum RSS is the
  `/usr/bin/time -l` `maximum resident set size` value for the measured child,
  in bytes.
- Probe verify: `emoon-unpack-probe --probe <packed>` three times; median of
  wall times reported (first and last runs stay within ~1 ms).
- Cold extraction: first `emoon-unpack-probe <packed> <absolute disposable
  cache base>`; warm extraction: second call on the same cache base. File
  count and total bytes of the extracted tree are checked against the source
  and every warm run checks same root, root/helper inode and mtime unchanged,
  and no rewritten sample file. Wall times include process startup and
  `/usr/bin/time` wrapper overhead.

| Scenario | Codec | Files | Plain MiB | Image bytes | Image MiB | Image / plain | Pack ms | Pack max RSS bytes (MiB) | Verify median ms | Cold extract ms | Warm extract ms |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| small-files | store | 3,000 | 11.72 | 12,876,888 | 12.28 | 104.79 % | 645.8 | 11,796,480 (11.25) | 97.3 | 924.8 | 251.8 |
| small-files | deflate 6 | 3,000 | 11.72 | 4,503,457 | 4.29 | 36.65 % | 708.2 | 12,091,392 (11.53) | 71.5 | 871.5 | 225.4 |
| small-files | zstd 3 | 3,000 | 11.72 | 4,583,078 | 4.37 | 37.30 % | 698.7 | 12,124,160 (11.56) | 71.7 | 866.2 | 224.8 |
| large-files | store | 3 | 24.00 | 25,166,927 | 24.00 | 100.00 % | 321.1 | 6,651,904 (6.34) | 82.4 | 402.4 | 166.6 |
| large-files | deflate 6 | 3 | 24.00 | 14,162,190 | 13.51 | 56.28 % | 454.3 | 27,344,896 (26.08) | 48.1 | 342.4 | 131.7 |
| large-files | zstd 3 | 3 | 24.00 | 14,391,546 | 13.72 | 57.19 % | 318.5 | 16,285,696 (15.53) | 48.9 | 344.6 | 132.8 |

All six extracted trees matched source file count/bytes, and all warm checks
were true. Additional probe/extraction RSS values are in the JSON. On this
synthetic workload zstd 3 and pure MoonBit deflate 6 gave similar ratios;
zstd 3 used less pack RSS on large-files (15.53 MiB vs 26.08 MiB) and packed
in 318.5 ms vs 454.3 ms, while deflate was slightly smaller on both
scenarios. Small absolute times are dominated by process startup and
per-file overhead; no claim is made that these synthetic figures represent
DSH-scale data, and a full real-DSH zstd repack was not performed.

`packed/zstd` links the native arm64 libzstd archive staged by
`scripts/stage_moonbit_zstd.sh`; the wasm-gc build has no C stub and fails
closed with `ZstdBackendUnavailable`. The final `dist/dsh` image uses deflate
6, while its runtime and the packer/probe build link the native zstd backend:
the runtime can decode v2 zstd chunks, the packer can create zstd images
(`--compression zstd`), and the probe can read/extract legacy v1 zstd frames.

## 6. Verified / unverified matrix

| Area | Status | Evidence / limit |
| --- | --- | --- |
| v2 format parsing, golden vectors, Unicode path policy, chunk codecs | Verified | Native 117 + wasm-gc 106 MoonBit tests; `emoon_pack_v2` / `emoon_unpack_v2` |
| v2 builder (store/deflate/zstd), safe output publication, error paths | Verified on macOS arm64 | `emoon_pack_v2` 29 passed (2 explicit host FS skips), zstd interop with Node builtin zstd 1.6.0 |
| v2 extractor/cache integrity, symlink/hardlink/RLIMIT_FSIZE/concurrency/cleanup | Verified on macOS arm64 | `emoon_unpack_v2` 18 passed; extraction e2e + warm reuse + corrupt carriers |
| ELF64 and thin arm64 Mach-O carrier strictness | Verified on macOS arm64 (synthetic/relinked carriers) | `packed/executable` tests; `macho-relink-v2` 18 checks; corrupt carriers rejected without bare fallback |
| Legacy v1 read-only probe/extraction, native zstd v1 frames, `emoon/packed-v1` cache | Verified on macOS arm64 against independent Node fixtures | `emoon_legacy_v1` 10 passed; v1 golden bytes via Node zlib zstd 1.6.0, not C++ output |
| Native zstd backend (pack/probe/extract) | Verified on macOS arm64 | MoonBit `zstd_backend_test`, pack/unpack/legacy acceptance, synthetic bench; linked libzstd 1.5.7 |
| Mach-O relink, ad-hoc sign/verify, self-extraction, `--app-dir` regression, corruption rejection | Verified on macOS arm64 | `emoon_macho_relink_v2.mjs` 18/18 checks with Phase 9 runtime |
| DSH staging + single-file build script, helper resolution/packaging, auto-package/failure cleanup | Verified (real build + synthetic acceptance) | `stage_electron_dist`, `electron_virtual_module`, `macos_dsh_build` PASS; final build metadata; DSH input reused already-packaged unsigned `.app` (no repackaging in Phase 9) |
| Real final `dist/dsh`: self-extract, launch, render marker, WindowServer main window, screenshots, SIGTERM/residual cleanup, same-HOME warm reuse | Verified on macOS 27.3 arm64 | Phase 9 smoke 22/22; final artifact SHA-256 above |
| Interactive DSH UI: real NSOpenPanel workspace pick, workspace selection, chat input/send/streaming, mock `[dsh-sandbox-ok]` display | **Not verified / blocked** | CUA session locked / Accessibility permission false; no click/type/UI automation attempted. Only launch/render/helper protocol unit checks. |
| Real Linux execution: MoonBit runtime/packer/extractor ELF execution, `openat2`/Linux cache, real Linux emoon ELF payload | **Not verified** | No Linux host/container in this environment; synthetic ELF64 carrier on macOS is not a Linux run |
| Real C++ v1 `emoon-pack` vs MoonBit v1 reader differential, real DSH v1 container/large v1 scale | **Not verified** | C++ implementation not built on this macOS host; v1 compatibility checked against written contract and independently generated fixtures |
| v1 cache edge cases (RLIMIT_FSIZE/disk full/real crash), formatted dictionary classification variant, invalid-UTF-8 extraction on Linux filesystems | **Not executed** | v1 reuses v2 staging/lock primitives; noted as residual coverage gaps in `emoon-pack-v1-compat.md`; the APFS invalid-name case fails closed by design |
| >4 GiB offsets/payloads, other architectures, fat/universal Mach-O, x86_64/32-bit/dylibs | **Not verified / rejected by design** | Strict parser accepts only thin little-endian 64-bit arm64 MH_EXECUTE on this path |
| Developer ID signing, notarization, hardened runtime, Gatekeeper/quarantine, app-bundle distribution | **Not implemented / not verified** | Final artifact is ad-hoc signed; `codesign -dv` `TeamIdentifier=not set` |
| Known visual limitations | Observed, not fixed | DSH main screen renders but text is clipped/truncated as visible in both final screenshots; window title bar shows `emoon`; no product-title/branding work |
| Full DSH-scale zstd repack / performance | **Not measured** | Only synthetic zstd benchmark and Phase 5 zstd e2e; final real artifact uses deflate 6 |

## 7. Remaining blockers and follow-up

1. **Phase 8 / Task 1 interactive verification (main remaining blocker).**
   The current desktop session reports `sessionLocked` / Accessibility
   permission false, so CUA/UI automation was not used. Actual
   `NSOpenPanel` choose-workspace through the real helper, selecting a
   workspace, typing/sending a chat message, streaming a response, and
   observing the mock `[dsh-sandbox-ok]` marker in the UI remain unverified.
   Unblocking requires an unlocked interactive session with Accessibility
   permission granted (or a dedicated UI-test host), then drive the packaged
   single binary and extend the smoke evidence with the resulting state.
2. **Linux and legacy-C++ differential.** Run the MoonBit v2 packer/probe/
   runtime on a real Linux x86_64 host, build and run the existing C++
   `native/packed` tests, compare real C++ v1 container bytes with the MoonBit
   reader, and test a real Linux/DSH v1 container and Linux cache paths. Only
   after these pass should `native/packed` be deprecated/removed in a separate
   reviewed change.
3. **Distribution hardening.** Developer ID signing, notarization, hardened
   runtime, Gatekeeper/quarantine validation and an `.app` distribution form
   are not implemented; `dist/dsh` is for local/ad-hoc use.
4. **Visual fidelity.** Text clipping/truncation in the DSH main UI and the
   `emoon` title remain known limitations; fixing them is separate product
   work.
5. **Residual test-coverage gaps.** v1 cache failure modes (RLIMIT/disk-full/
   crash timing), formatted dictionary error classification, invalid UTF-8
   extraction on non-APFS filesystems, >4 GiB payloads, and DSH-scale zstd
   performance remain unmeasured.

## 8. Legacy `native/packed` C++ implementation: retention decision

`native/packed` was **not modified, disabled, or deleted** in Phase 9.
Reasons:

- No real Linux host was available, so the C++ implementation and the new
  MoonBit implementation have not both been executed on Linux against real
  Linux ELF/DSH payloads.
- No real C++ v1 `emoon-pack` output was compared byte-for-byte with the
  MoonBit reader; v1 compatibility is verified against the written contract
  and independent Node golden fixtures only.
- The old source is the reference implementation for those remaining
  differential checks and a rollback point; deleting it now would remove the
  only concrete C++ v1 artifact without proving equivalence.
- The macOS build wrapper already excludes the legacy archive/flags
  (`native/packed/build/libemoon_unpack.a`, `-lzstd`, `-lcrypto`) from the
  runtime link, so retaining the sources does not add it to `dist/dsh`.
  `cmd/emoon` continues to use the pure MoonBit v2 extractor on Darwin.

Removal/migration conditions (future separate change): real Linux builds and
runs the MoonBit runtime/packer/extractor (v2 plus read-only v1) and the C++
tests; C++ v1 vs MoonBit v1 differential passes on golden and real containers;
real Linux/DSH v1 extraction and cache behavior are verified; CI/docs/README
move the Linux path to the MoonBit implementation; then mark `native/packed`
deprecated and remove it after review. Until then it stays in tree.

## 9. zstd linking, provenance, and license

- `packed/zstd` is a thin C FFI over libzstd. Vendored public headers
  `zstd.h`, `zstd_errors.h` and `LICENSE` are from Node 24.22.3
  `deps/zstd/lib` (Zstandard **1.5.7**); provenance and hashes are in
  `packed/zstd/vendor/README.md`. The upstream headers are dual-licensed
  BSD-style / GPLv2; emoon selects the BSD-style option and ships the license
  text alongside the headers.
- The arm64 static archive is not copied into the repository. It is staged by
  `scripts/stage_moonbit_zstd.sh` from
  `$EMOON_LIBNODE_DIR/lib/libzstd.a` (in this environment the Node 24.22.3
  `out/Release/libzstd.a` symlink, SHA-256
  `3d5e0e41318594b383483c1264530ffffe6bcfb8a2be3d5665ee4db703640e35`) into
  the ignored `_build/zstd-stage/lib/libzstd.a`. Native consumer packages
  declare that relative archive; no absolute host path is embedded in product
  files.
- `build_macos_runtime.sh` and `build_macos_dsh.sh` invoke the staging script
  automatically. `moon clean` removes the staging link; rerun staging before
  direct `moon test`/`moon build`. On wasm-gc there is no C stub and zstd
  reports unavailable and fails closed.
- Runtime, packer and probe all link the zstd backend; interop is checked
  against Node builtin zlib zstd 1.6.0 in acceptance tests. The final `dist/dsh`
  payload itself is deflate-6, not zstd.

## 10. DSH packaging workaround (Phase 7 context, unchanged in Phase 9)

The DSH checkout is used only as packaging input and remained tracked-clean.
Phase 7 found that the official unsigned-dir command hit an ambient-certificate
electron-builder signing issue; running the direct electron-builder command
with an empty keychain completed the `.app` (see `docs/macos-arm64-dsh.md`
§3 and `_build/check/phase7-packaging-attempts.json`). Phase 9 did not
repackage DSH: it reused the already packaged
`apps/desktop/.desktop-build/targets/mac-arm64/unsigned-artifacts/mac-arm64/DeepSeek Harness.app`
(`packaged_during_this_run: false`). `scripts/stage_electron_dist.mjs` reads
only its `Contents/Resources`, adds the Phase 9 helper, and excludes
Electron/Chromium runtime artifacts, foreign prebuilds and inactive pieces as
recorded in the build metadata. `build_macos_dsh.sh`'s missing-app packaging
branch remains covered by the synthetic fake-pnpm acceptance test. The final
binary is ad-hoc signed independently of the input `.app` signature.

## 11. Tracked changes in Phase 9 and evidence index

Tracked changes in the feature worktree (uncommitted; parent reviews and
commits):

- Added `docs/emoon-pack-final-report.md` (this report).
- Added `scripts/test_macos_port.sh` and `scripts/bench_macos_packed.mjs`.
- Modified `tests/acceptance/emoon_macho_relink_v2.mjs` (test-only residual
  process matcher fix described in §3).
- Updated `README.md` with final artifact, build/test/bench commands, final
  baseline and docs link.
- Added minimal superseded/later-phase notes to
  `docs/macos-arm64-dsh.md`, `docs/macos-arm64-packed.md`,
  `docs/emoon-pack-baseline.md`, and `docs/emoon-pack-v1-compat.md`.
- No product code (`packed/**`, `cmd/**`, `electron_v2/**`,
  `native/packed/**`) was changed. No commit/push/PR/merge/reset was done by
  Phase 9.

Ignored evidence under `/Users/obara/Documents/ChatGPT/emoon/_build/check/phase9-final/`:

- `phase9-dsh-build.json`, `phase9-dsh-rebuild.json`,
  `determinism-check.json`, `rebuild/dsh`, `dsh-artifact-inspect.txt`.
- `logs/`: runtime build, packer/probe rebuild, final build A/B, regression
  runner console, Phase 9 smoke, benchmark logs.
- `regression/`: `summary.json`, `results.tsv`, `01`–`09` suite logs,
  `macho-relink-v2.evidence.json`, `relink-out/emoon`.
  `regression-attempt1-harness-false-positive/` preserves the first attempt
  with the test-runner self-match failure.
- `smoke/`: `run-phase9-smoke.sh`, `window_probe(.m)`, `evidence/evidence.json`,
  `evidence/cold/*`, `evidence/warm/*`, screenshots and cache snapshots.
- `bench/bench-macos-packed.json` (plus benchmark stdout log in `logs/`).

Ignored build assets used: `_build/check/phase9-macos-dsh-runtime` (fresh
Phase 9 runtime), `_build/native/release/build/cmd/emoon_pack/emoon_pack.exe`,
`_build/native/release/build/cmd/emoon_unpack_probe/emoon_unpack_probe.exe`,
`_build/zstd-stage/lib/libzstd.a`. Old Phase 7 evidence under
`_build/check/phase7-smoke/evidence` and `_build/check/phase7-dsh-evidence.json`
were left untouched. The final deliverable `/Users/obara/Documents/ChatGPT/emoon/dist/dsh`
has the size, SHA-256 and verification recorded in §1.

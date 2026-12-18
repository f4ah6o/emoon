# macOS arm64 single-file DeepSeek Harness Desktop (Phase 7)

This document covers building a **single-file, self-extracting macOS arm64
`dist/dsh`** from an unmodified packaged DeepSeek Harness Desktop (DSH)
`0.3.0-rc.3` application. The result is one ad-hoc-signed Mach-O executable
that extracts its own distribution on first launch and runs without Electron,
Chromium, a developer checkout, Node, pnpm, MoonBit or a configured
`DSH_APP_DIR`. The Phase 6 carrier, relink, signing and extraction contracts
are documented in [`macos-arm64-packed.md`](macos-arm64-packed.md).

> **Phase 9 status (supersedes the Phase 7 artifact numbers below).** The final
> `dist/dsh` was rebuilt from repository HEAD `2d0bf05` (including the Phase 5
> zstd/v1 compatibility changes) and is **487,922,992 bytes**, SHA-256
> `da9435b65726eda60c445ef622af92742e1cc855238ab6f7eaa73d6ece2233e5`, mode
> `0755`. Cold and warm isolated launches were measured with the same disposable
> HOME. Section 1 and §7 below preserve the historical Phase 7 measurements
> (artifact 487,904,560 bytes, SHA-256 `bb9a43f5...`). See
> [`emoon-pack-final-report.md`](emoon-pack-final-report.md) for the final
> artifact, regression results, cold/warm evidence, performance, and the current
> verified/unverified matrix. Phase 7's statement that zstd and v1 images are
> out of scope is superseded by Phase 5's native zstd backend and read-only v1
> compatibility on macOS; real Linux execution and a real C++ v1 differential
> remain unverified.

## 1. Result

Measured on this host (Apple Silicon arm64, macOS 27.3):

| Item | Value |
| --- | --- |
| DSH checkout | `_build/check/dsh`, branch `shiguredo`, revision `35e5b3bb2f124ce10d4a353426c49afcacb374b0`, `0.3.0-rc.3`, tracked status clean |
| Packaged input | `apps/desktop/.desktop-build/targets/mac-arm64/unsigned-artifacts/mac-arm64/DeepSeek Harness.app` (1.1 GiB app bundle; `Contents/Resources` 817 MiB on disk) |
| Staged distribution | 29,746 files, 5,118 directories, **1,060,827,974 bytes** (1,011.68 MiB) |
| Final output | `/Users/obara/Documents/ChatGPT/emoon/dist/dsh` |
| Final size / mode | **487,904,560 bytes** (465.30 MiB), `0755` |
| Final SHA-256 | `bb9a43f563f8099e90d122b38d206995b672937bcd8c123d478fc7b61d857ac1` |
| Carrier | thin `MH_EXECUTE` arm64; one `__EMOON,__packed` section, **382,758,875 bytes** at file offset **69,730,304** (`__EMOON` segment filesize 382,763,008 including page padding) |
| v2 image | payload 375,450,871 bytes; image 382,758,875 bytes; cache key `9e8f9fa8454de4f17118a615dbb01862a5729525fb218260bf9705bea4592b5a` |
| Compression | default `deflate` level 6; image/uncompressed **36.08 %**, payload/uncompressed 35.39 % (63.92 % smaller) |
| Signature | ad-hoc (`codesign --sign -`); `codesign --verify --strict --verbose=2` **PASS** (`Signature=adhoc`, `TeamIdentifier=not set`) |
| Architecture / probe | `lipo -verify_arch arm64` PASS; `emoon-unpack-probe --probe` prints **valid** |
| Build time | **82 s** total with `--verify-input-hashes`: staging 7 s, relink+input hashes+sign+verify 72 s (`--compression deflate --level 6`, warm caches; includes ~30 s input SHA-256 re-hashing) |
| Cold launch under isolation | cache `resources/app/package.json` present at **28.2 s**, render marker at **28.9 s**, first on-screen layer-0 window at **31.0 s**, main screen captured at **41.5 s** after launch |
| Extracted cache | **1,170,374,656 bytes** allocated (`du`), 29,746 files, 5,118 directories, root mode `0700`; helper `0700`, 54,912 bytes, SHA-256 `4e003a209e2d7fc15de0ce9d22286022048d920b2f19fbfbe4917903e071abe6` |

The real smoke evidence is under `_build/check/phase7-smoke/evidence/`:
`evidence.json`, `screenshot-1.png` (`Loading settings…`, 25,483 bytes),
`screenshot-2.png` (rendered DSH main workspace, 40,013 bytes, SHA-256
`74c0684e1eeaa660e2a4eadf44f99fcb40c493d677f1ab7af8627ddcb75de70b`),
`stdout.log`, `stderr.log`, `proxy-trace.ndjson` and the window snapshots.
The screenshots were captured with
`/usr/sbin/screencapture -x -o -l 759` for the 1280x852 on-screen window of the
launched PID; `screenshot-2.png` shows the DSH workspace/sidebar, default
workspace, “New Session”, prompt composer and model controls rendered. With the
dummy key configured through the environment DSH went directly to the main
workspace rather than showing the first-run Welcome key form.

Build evidence: `_build/check/phase7-dsh-evidence.json`.
Packaging attempts: `_build/check/phase7-packaging-attempts.json`.
Logs: `_build/check/phase7-logs/`.

## 2. What is staged, what is excluded, and why

`scripts/stage_electron_dist.mjs` reads only the macOS `.app`’s
`Contents/Resources` directory (or its `Contents/Resources` argument
directly). It never copies `Contents/MacOS`, `Contents/Frameworks`,
`Contents/_CodeSignature`, `Info.plist` or `PkgInfo`. In the real DSH bundle
`Contents/Frameworks` contains `Electron Framework.framework` and the Electron
Helper apps; `Contents/MacOS/DeepSeek Harness` is the Electron executable.

`Contents/Resources` inventory for this build:

| Resource entry | Size (on disk) | Disposition |
| --- | ---: | --- |
| `app.asar` | 248 MB (247,687,200 bytes; 27,699 archive entries, 23,425 files, 1,689 unpacked files) | **Not copied as an archive.** Extracted into `resources/app` so `app.getAppPath()` is the materialized app directory (`app/main` = `lib/main.js`). Archive entry executable flags are restored. |
| `app.asar.unpacked` | 227 MB | **Copied** to `resources/app.asar.unpacked`. DSH main resolves native code such as `lib/native/darwin-arm64/frame-forwarding.node`, native addons and unpacked resources through `process.resourcesPath/app.asar.unpacked`. The materialized `resources/app` also contains the unpacked entries, so those paths exist under both roots (intentional Electron-compatible materialization; reflected in the 29,746-file count). |
| `runtime` | 340 MB | **Copied** to `resources/runtime`. Contains `primary-runtime` with arm64 Node.js **24.22.3**, pnpm **11.28.5**, Python 3.12 and packages, `cli`, `runtime/bin/node` launcher and `versions.json`. DSH main uses `process.resourcesPath/runtime/primary-runtime`, the pnpm entry and `runtime/bin/node`; no host Node/pnpm is needed. |
| `icon.icns`, `icon.png` | 516 KB, 128 KB | **Copied** as DSH application assets (branding icon, and `icon.png` consumed by DSH main). They are not Electron runtime binaries. |
| `default_app.asar` | 110,862 bytes | **Excluded** by the staging script as Electron’s fallback/default application archive. |
| `app.asar` (as archive) | — | Materialized instead; recorded in `asar` metadata, never left as `resources/app.asar`. |
| `Contents/Resources` helper | — | `emoon-open-dialog` is added at `resources/helpers/emoon-open-dialog` from the Phase 7 runtime build (see §4). |

Native modules (`.node`) found in the materialized distribution:

- **21 active entries**, all Mach-O **arm64** and all exporting the Node-API
  entry `napi_register_module_v1` (no active legacy `node_module_register`
  modules): DSH `lib/native/darwin-arm64/{frame-forwarding,shared-texture-hop,shared-texture-ingress}`,
  `@deepseek-ai/libreoffice-kit` `prebuilds/darwin-arm64/frame-forwarding`,
  `@deepseek-ai/node-addon-system-darwin-arm64`, `@img/sharp-darwin-arm64`,
  `@koromix/koffi-darwin-arm64`, `node-addon-require-builtin-darwin-arm64`
  (`napi-v9`), `node-pty` `prebuilds/darwin-arm64/pty`, `sherpa-onnx-darwin-arm64`,
  and pnpm’s `@reflink/reflink-darwin-arm64`. The count includes the copies
  under both `resources/app` and `resources/app.asar.unpacked`.
- **6 inactive entries** are other-platform prebuilds shipped inside
  `@deepseek-ai/libreoffice-kit/frame-forwarding/prebuilds/`: `darwin-x64`
  (Mach-O x86_64) and `win32-arm64` / `win32-x64` (PE), each present under the
  materialized app and `app.asar.unpacked`. They are inert package data, never
  loaded on arm64; the stage report marks them `active:false` with a
  `foreign-platform prebuild` reason. They are retained to preserve the
  upstream package contents, not counted as active native modules.
- The bundled runtime’s Node binary (`resources/runtime/primary-runtime/dependencies/node/bin/node`)
  is a thin Mach-O **arm64** executable reporting `v24.22.3`, matching emoon’s
  statically linked libnode. `runtime/bin/node` is a 100-byte POSIX shell
  launcher that execs `$DSH_DESKTOP_NODE_EXECUTABLE` with
  `ELECTRON_RUN_AS_NODE=1 --expose-internals`; in the packaged app DSH supplies
  `process.execPath`, which on this distribution is the single-file `dsh`
  executable itself.

License notices are retained: the staged tree contains **845** files matching
license/notice/copying names, including DSH dependency `LICENSE`/`NOTICE`
files, LibreOfficeKit/WebGPU/abseil/dawn licenses under
`resources/app.asar.unpacked/dsh/node_modules/@deepseek-ai/.../licenses/`, and
the Python runtime’s `*.dist-info/licenses/*` files. The complete list of
staged license paths is counted in the stage report, which also stores the
first 40 paths as a sample, inside `_build/check/phase7-dsh-evidence.json`;
nothing under
`Contents/Resources` that is not an Electron/Chromium runtime artifact is
dropped.

`icon.icns` is the DSH-converted icon (not Electron’s `electron.icns`); the
staging script rejects/removes known Electron/Chromium runtime artifacts by
name/pattern and verifies none are present in the staged output
(`electronChromiumArtifactsAbsent: true`).

## 3. Packaging the DSH input (unmodified DSH checkout)

The actual DSH `apps/desktop/package.json` scripts are
`package:mac:arm64:dir`, `package:mac:arm64:unsigned` and
`package:mac:arm64` (there is no `package:desktop:mac:arm64:dir` script in
this revision). The unsigned directory command is:

```sh
cd _build/check/dsh/apps/desktop
PATH="$NODE_BIN_DIR:$PWD/node_modules/.bin:/path/to/cargo/bin:$PATH" \
  pnpm run package:mac:arm64:unsigned -- --dir
```

This runs the repository build, native addons, package packing,
`prepare:runtime` (downloads Electron 44.11.5 and the primary runtime; runs the
packaged runtime smoke and Office round trips), `prepare:dsh`, then
electron-builder with `DSH_DESKTOP_UNSIGNED=1` and output under the ignored
`apps/desktop/.desktop-build/targets/mac-arm64/`. The packaging run log is
`_build/check/phase7-logs/package-dir.log`.

On this host the official command completed **all preparation and assembled
the complete app/resources**, then exited 1 after 6m47s in electron-builder’s
signing stage. DSH’s unsigned config sets `mac.identity: "-"`; electron-builder
26.17 treats `"-"` as a substring identity qualifier, matched an ambient
keychain certificate (whose UUID contains hyphens) and invoked `codesign` with
that certificate, which failed (`unknown exception`) on
`Contents/Frameworks/.../app_shim_loader`. This is an environment-specific
DSH/electron-builder issue; no DSH source was changed and `git -C
_build/check/dsh status --short` stayed empty.

To finish the unsigned artifact without touching DSH sources, electron-builder
was rerun directly against the already prepared target with an empty keychain
(created under `_build/check/phase7-logs/empty.keychain-db`; `security
find-identity` reports 0 identities), so its built-in ad-hoc branch signs with
`identityName=-`:

```sh
cd _build/check/dsh/apps/desktop
env DSH_DESKTOP_UNSIGNED=1 DSH_DESKTOP_TARGET_PLATFORM=darwin \
  DSH_DESKTOP_TARGET_ARCH=arm64 DSH_DESKTOP_APP_ID=com.deepseek.harness \
  DSH_DESKTOP_MACOS_SKIP_NOTARIZATION=0 \
  CSC_IDENTITY_AUTO_DISCOVERY=false CSC_KEYCHAIN=/path/to/empty.keychain-db \
  PATH="$NODE_BIN_DIR:$PWD/node_modules/.bin:$PATH" \
  node_modules/.bin/electron-builder --config electron-builder.config.mjs \
  --mac --arm64 --publish never --dir
```

That completed in 35.5 s with exit 0 (`package-dir-unsigned-adhoc.log`, ad-hoc
signed, notarization skipped). The app bundle is only packaging input; Phase 7
never ships its Electron runtime. On a clean machine without an ambient code
signing identity the official command’s configured ad-hoc path can succeed
directly. `scripts/build_macos_dsh.sh` invokes the official command only when
the unsigned-artifacts app is absent; `--app PATH` lets a caller point at
either an assembled `.app` or its `Contents/Resources`.

## 4. Helper resolution and packaging

Phase 6 left `emoon-open-dialog` only as a sibling of `process.execPath`. A
single-file executable has no such sibling, so Phase 7 generalized helper
resolution in `electron_v2/electron_module_js.mbt` (`resolveOpenDialogHelper`)
and stages the helper inside the distribution:

1. `process.env.EMOON_OPEN_DIALOG_HELPER` if set to a normalized **absolute**
   path (a relative override is ignored);
2. `dirname(process.execPath)/emoon-open-dialog` (bare runtime and previous
   adjacent layout);
3. `process.resourcesPath/helpers/emoon-open-dialog` (packaged layout: the
   extracted cache root exposes `resourcesPath = <cache>/resources`, so this
   is `<cache>/resources/helpers/emoon-open-dialog`);
4. `dirname(process.resourcesPath)/helpers/emoon-open-dialog`.

The first candidate that `statSync`s as a regular file is executed; otherwise
the adjacent path is attempted and the usual `EMOON_OPEN_DIALOG_FAILED` error
is reported. No PATH or current-directory lookup is used. The helper remains
generic (no DSH-specific code in emoon).

`scripts/stage_electron_dist.mjs --helper PATH` requires an executable regular
file, copies it to `<distribution>/resources/helpers/<basename>` with mode
`0755`, verifies arm64 Mach-O on macOS layouts, and records size/SHA-256/mode
in the stage metadata. `emoon-pack` records the executable bit in the v2
manifest; the strict extractor materializes executable files as mode `0700`
(owner-only cache is `0700`). Real smoke: the extracted
`resources/helpers/emoon-open-dialog` was mode `0700`, size 54,912, and its
SHA-256 matched the built helper
`4e003a209e2d7fc15de0ce9d22286022048d920b2f19fbfbe4917903e071abe6`.
Phase 7 acceptance additionally has a fake helper invoked through the
`resources/helpers` fallback and through the absolute env override, plus a
relative-override fail-closed case (`tests/acceptance/electron_virtual_module.mjs`).

Because this code is embedded into `cmd/emoon`, any runtime build reused for
packaging must be newer than `electron_v2/electron_module_js.mbt`;
`build_macos_dsh.sh` rejects a stale runtime executable. Build the Phase 7
runtime with the existing Phase 6 script (it also builds the helper and relink
plan):

```sh
EMOON_LIBNODE_DIR=/path/to/darwin-node24-stage \
MOON_HOME=/path/to/moon-home EMOON_NODE=/path/to/node \
  bash scripts/build_macos_runtime.sh _build/check/phase7-macos-dsh-runtime
EMOON_LIBNODE_DIR=/path/to/darwin-node24-stage \
  bash scripts/stage_moonbit_zstd.sh
moon build --target native --release cmd/emoon_pack cmd/emoon_unpack_probe
```

`build_macos_runtime.sh` stages libzstd automatically. The explicit staging
line above is only for the manual `moon build`; `build_macos_dsh.sh` also
stages automatically before it builds the runtime or the missing
packer/probe binaries.

The runtime build used here is `_build/check/phase7-macos-dsh-runtime`
(`emoon.exe` 105,004,296 bytes, helper 54,912 bytes, `relink/plan.json`).
Bare runtime `ELECTRON_RUN_AS_NODE=1` Node mode is unchanged.

## 5. Staging script (`scripts/stage_electron_dist.mjs`)

```text
node scripts/stage_electron_dist.mjs --dir INPUT --out FRESH_OUTPUT \
  --asar /abs/path/to/@electron/asar/lib/asar.js \
  [--platform auto|linux|macos] [--helper /path/to/executable] \
  [--dry-run] [--metadata /path/to/report.json]
```

- Existing Linux behavior is preserved: `--dir linux-unpacked --out OUT
  --asar MODULE` stages a Linux unpacked tree, excludes the Electron
  executable and `resources/app.asar`, materializes `resources/app`, restores
  executable modes, and rejects unsafe links/archives. The Linux fixture tests
  now also run on macOS.
- macOS input can be the `.app` bundle, its `Contents`, or its
  `Contents/Resources`; layout is auto-detected (override with
  `--platform macos`). Output follows the emoon contract
  `<out>/resources/app` plus sibling `resources/app.asar.unpacked`,
  `resources/runtime`, icons and `resources/helpers`.
- `--dry-run` performs validation and inventory without creating `--out`; it
  prints a JSON report and can write it with `--metadata`.
- `--metadata` writes the full JSON report atomically: layout, archive
  stats/entries, excluded bundle/Resources entries with reasons, counts,
  package name/version/main, helper details, native modules (path, size,
  Mach-O/PE/other format, architectures, Node-API/legacy registration,
  active/inactive foreign prebuild), license count/sample, and verification
  flags. `resources/app/package.json` must exist, have a non-empty `main`, and
  its entry must exist inside the materialized app.
- macOS validation rejects non-arm64 active `.node` modules, non-Mach-O active
  addons, a non-executable/not-arm64 helper, and any Electron/Chromium runtime
  artifact left in staged output. Foreign-platform prebuilds under
  `prebuilds/`/`prebuilt/` are recorded as inactive data instead of being
  loaded or rejected.
- On any failure the fresh output is removed; an existing `--out` is always
  rejected (`--out already exists`).

Real-app dry-run used during development:

```sh
node scripts/stage_electron_dist.mjs \
  --dir "$DSH/apps/desktop/.desktop-build/targets/mac-arm64/unsigned-artifacts/mac-arm64/DeepSeek Harness.app" \
  --out _build/check/phase7-dsh-real-stage --asar "$ASAR" \
  --helper _build/check/phase7-macos-dsh-runtime/moon/native/release/build/cmd/emoon/emoon-open-dialog \
  --dry-run --metadata _build/check/phase7-stage-real-dry.json
```

It reported 6,318 copied resource files (549,540,663 bytes) plus 23,425
archive files, `Contents/Resources/default_app.asar` excluded, and bundle
entries `Contents/{Frameworks,Info.plist,MacOS,PkgInfo,_CodeSignature}`
excluded.

## 6. Build script (`scripts/build_macos_dsh.sh`)

```sh
bash scripts/build_macos_dsh.sh \
  --dsh-dir /path/to/deepseek-harness \
  --out ./dist/dsh \
  [--runtime-build DIR] [--app PATH] \
  [--compression deflate|store] [--level 0-9] \
  [--asar-module FILE] [--verify-input-hashes] [--metadata FILE]
```

Required: `--dsh-dir` and `--out`. Missing arguments, unknown flags, invalid
compression/level and missing option values exit 2 with usage. Defaults:
runtime build `_build/check/phase7-macos-dsh-runtime`; compression `deflate`
level `6`; output is a single executable file.

The script:

1. resolves the Phase 7 runtime (`emoon.exe`, adjacent helper,
   `relink/plan.json`); if absent and `EMOON_LIBNODE_DIR` is set it invokes
   `scripts/build_macos_runtime.sh`; a runtime older than the helper source is
   rejected;
2. locates `emoon-pack`/`emoon-unpack-probe` under `_build/native/release/...`
   (builds them with MoonBit if missing);
3. reuses DSH’s unsigned-artifacts app or invokes
   `pnpm run package:mac:arm64:unsigned -- --dir` in `apps/desktop` when it is
   missing (the packaging log is kept next to `--metadata`); `--app` bypasses
   this and accepts either a packaged `.app` or `Contents/Resources`;
4. discovers `@electron/asar` under the DSH checkout (or `--asar-module`)
   and stages into a private `mktemp` directory (under `$TMPDIR` or `/tmp`)
   with the runtime helper passed as `--helper`;
5. runs `scripts/pack_macos_relink.mjs`: `emoon-pack --image-only`, Mach-O
   relink with `-sectcreate __EMOON __packed`, byte-exact section/image check,
   ad-hoc codesign, strict codesign verify, lipo arm64, strict MoonBit probe;
6. independently re-runs codesign/lipo/probe, writes `--metadata` evidence,
   and removes staging on every exit via a trap. The final `--out` is
   replaced only by the relink script’s atomic rename; a failing rebuild
   leaves an existing output untouched and removes temporary siblings.

Default completion uses `deflate` level 6 for the 1.06 GB staged tree; it was
measured at 82 s total (7 s staging, 72 s relink including input hash
verification, deflate, link, sign, verify). No automatic fallback to `store`
is performed. `store`/other levels are explicit CLI choices only.

`--verify-input-hashes` adds a streaming SHA-256 re-check of all 52 relink
plan inputs before linking. Example evidence (`_build/check/phase7-dsh-evidence.json`)
records schema `emoon.macos-arm64.dsh-build`, DSH revision/version/packaged
status, runtime/helper/plan, full stage metadata, relink compression/message,
timing, output size/mode/SHA-256, and `temp_siblings_remaining: []`.

## 7. Real isolated smoke launch

Harness: `_build/check/phase7-smoke/run-real-smoke.sh` (uncommitted evidence
helper; the binary under test is `/Users/obara/Documents/ChatGPT/emoon/dist/dsh`).
It launches **only the final file**, with a fresh canonical `/private/var/...`
disposable `HOME`/`TMPDIR` and `env -i` minimal environment (no
`DSH_APP_DIR`, `EMOON_BIN`, `DSH_DESKTOP_PRIMARY_RUNTIME_DIR`,
`ELECTRON_RUN_AS_NODE`, `NODE_OPTIONS`, and `PATH=/usr/bin:/bin:/usr/sbin:/sbin`
with no Node/pnpm/MoonBit). It runs under
`_build/check/isolation/macos/dsh-sandbox.sb` (Seatbelt: deny all network
except localhost, deny file writes outside the disposable root). The mock is
`_build/check/isolation/dummy-proxy.mjs` on `127.0.0.1` ephemeral port with
dummy key `dsh-sandbox-dummy-key`, marker `dsh-sandbox-ok`, and egress blocking.

Observed:

- Sandbox preflight: `curl https://example.com` inside Seatbelt failed with
  exit 7 (`Failed to connect ... after 21 ms`); loopback mock `/healthz`
  returned `{"ok":true,...,"marker":"dsh-sandbox-ok"}`.
- Cold launch of the final file alone created
  `$HOME/Library/Caches/emoon/packed-v2/9e8f9fa8...2b5a` with 29,746 files,
  5,118 directories, 1,170,374,656 allocated bytes, `0700` root; extracted
  helper mode `0700` (hash matches §4).
- stdout (token redacted): managed window id=1 1280x820, preload exposed=7,
  document submitted, renderer `dsh-app://app/assets/index-BYZ_Xdaa.js`
  executed, `dsh web: http://127.0.0.1:<port>/?token=<redacted>` (DesktopHost
  child self-spawned via emoon Node mode from the extracted tree). stderr had
  only 28 `emoon: ipcMain.handle registered` lines, no application errors.
- CGWindowList: pid 15337, window 759, `layer=0 onscreen=1 x=358 y=80
  width=1280 height=852 owner=dsh name=emoon` on all snapshots.
- `screencapture -l 759` produced `screenshot-1.png` (“Loading settings…”)
  and `screenshot-2.png` (fully rendered main DSH workspace).
- Mock trace: one blocked external `CONNECT harness.deepseek.com:443` and one
  OTLP sink POST; no external request succeeded. SIGTERM stopped the app
  cleanly; no residual process from the final binary path; the dummy proxy was
  stopped; the disposable root/HOME was removed (`sandbox_root_exists_after_cleanup: false`).

Timing from `evidence.json` (ms after launch): cache
`resources/app/package.json` present 28,229; render marker 28,886; first
layer-0 on-screen window 31,017; capture 1 35,137; capture 2 41,522; process
stopped 42,678. These timings are single cold-run measurements under the
sandbox and include extracting 1.06 GB / 29,746 files.

## 8. Tests run

| Suite | Result |
| --- | --- |
| MoonBit native packed tests (`packed/{format,compression,builder,platform,extractor,executable}`) | **108 / 108 passed** |
| MoonBit wasm-gc packed tests (`packed/{format,compression,builder,executable}`) | **97 / 97 passed** |
| `tests/acceptance/emoon_pack_v2.mjs` | **28 passed, 0 failed, 2 skipped** (same host filesystem skips as Phase 6) |
| `tests/acceptance/emoon_unpack_v2.mjs` | **17 / 17 passed** |
| `tests/acceptance/stage_electron_dist.mjs` (Linux fixture + macOS `.app` fixtures) | **PASS** |
| `tests/acceptance/macos_dsh_build.mjs` (usage, real relink + isolated launch, helper bit, deterministic rerun, auto-package branch, failure cleanup) | **PASS** |
| `tests/acceptance/electron_virtual_module.mjs` (helper adjacent/resources/env override/relative fail-closed) | **PASS** |
| `tests/acceptance/emoon_macho_relink_v2.mjs` with the Phase 7 runtime | **18 / 18 checks PASS** |

Commands (from the feature worktree; `ASAR` is the DSH `@electron/asar`
`lib/asar.js`, Node 26.15.1):

```sh
moon test --target native -p packed/format -p packed/compression -p packed/builder \
  -p packed/platform -p packed/extractor -p packed/executable
moon test --target wasm-gc -p packed/format -p packed/compression -p packed/builder -p packed/executable
node tests/acceptance/emoon_pack_v2.mjs
node tests/acceptance/emoon_unpack_v2.mjs
node tests/acceptance/stage_electron_dist.mjs "$ASAR"
node tests/acceptance/macos_dsh_build.mjs "$ASAR"
node tests/acceptance/electron_virtual_module.mjs
node tests/acceptance/emoon_macho_relink_v2.mjs \
  --runtime _build/check/phase7-macos-dsh-runtime/moon/native/release/build/cmd/emoon/emoon.exe \
  --plan _build/check/phase7-macos-dsh-runtime/relink/plan.json \
  --packer _build/native/release/build/cmd/emoon_pack/emoon_pack.exe \
  --probe _build/native/release/build/cmd/emoon_unpack_probe/emoon_unpack_probe.exe \
  --out _build/check/phase7-e2e-packed/emoon \
  --evidence _build/check/phase7-e2e-evidence.json
```

`macos_dsh_build.mjs` skips gracefully when the Phase 7 runtime build is
absent. It builds a tiny synthetic packaged `.app` with the real runtime and
real relinker twice: cold and warm isolated launches verify extracted
`resourcesPath`/`app.getAppPath()`, helper mode `0700`, runtime/unpacked/icon
presence, absence of `DSH_APP_DIR`/`EMOON_BIN`/`ELECTRON_RUN_AS_NODE`, and
deterministic output SHA-256; a bad-plan relink verifies staging cleanup and
that an existing output stays byte-identical; a fake pnpm verifies the
auto-packaging branch command and cwd.

Note: `moon test --target native -p electron_v2` was also attempted but its
inline-test link command references the Linux-only
`@./native/libnode_shim/build/libnode.rsp`, which is absent on this Darwin
worktree; this is unrelated to the TypeScript/JS helper change, whose JS
acceptance test passes. No C sources were modified in Phase 7.

## 9. Known limitations / not verified

- **Phase 8 UI operations are not verified**: actual `NSOpenPanel` choose-
  workspace interaction through the real helper, chat send/streaming and
  workspace editing were not driven (no UI automation; only launch, cache
  extraction, main-screen rendering and helper resolution unit/staging checks).
- Real DSH **warm** launch timing was not measured (Phase 6 fixture warm reuse
  is verified by the 18-check e2e and the new acceptance test); only cold real
  DSH launch was measured.
- Developer ID signing, notarization, hardened runtime, Gatekeeper/quarantine
  and app-bundle distribution are not implemented/verified; `dist/dsh` is
  ad-hoc signed. The DSH `.app` is only a build input.
- Linux, v1 images, zstd, other CPU architectures, universal/fat Mach-O and
  >4 GiB payloads are out of scope for this macOS arm64 path.
- The local official DSH unsigned-dir command hit the ambient-certificate
  electron-builder signing issue described in §3; the direct electron-builder
  command with an empty keychain completed the `.app`. This does not affect
  the final emoon binary, which is ad-hoc signed and verified independently.
- `--compression store` is supported by the scripts but was not used for the
  final artifact; the reported 82 s build uses default `deflate` 6 and the
  input-hash verification pass.
- macOS window chrome title currently shows `emoon` in the captured title bar
  (`owner=dsh name=emoon`) while the DSH main content rendered normally; no
  product-title/branding work was done in this phase.

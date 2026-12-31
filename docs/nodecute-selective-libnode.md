# Using `nodecute` Selective Static `libnode` in `emoon`

> **Historical Archive (Pre-`heme` Unification):** `libnode`, V8, and `native/libnode_shim` were completely removed from `emoon` in PR #44 when Main, Preload, Renderer, and `ELECTRON_RUN_AS_NODE=1` unified onto standalone `f4ah6o/heme`. This document is retained solely as a historical reference for the prior `nodecute` selective static `libnode` architecture and measurements.

`emoon` supports linking a selectively built static `libnode.a` produced by [`f4ah6o/nodecute`](https://github.com/f4ah6o/nodecute), physically eliminating unused Node.js subsystems (`wasi`/`uvwasi`, `sqlite`, `inspector`, `ffi`, `amaro`, `lief`, `sea`, `npm`, `snapshot`, `code_cache`, `brotli`, `zstd`, plus dead JS builtins via `js2c`) and optionally replacing individual Node.js core modules (`node:path`, `node:punycode`, `node:querystring`) with Pure MoonBit implementations via `cute-moonbit-libnode`, while retaining every capability required by `emoon` and DeepSeek Harness Desktop (`@deepseek-ai/dsh-desktop@0.3.0-rc.2`).

## Supported Profiles

- **`cute-emoon`**: `mode = "libnode-static"`, selective C++ and JS pruning (`0001`–`0003` patches).
- **`cute-moonbit-libnode`**: All `cute-emoon` pruning plus per-module Pure MoonBit replacement of `lib/path.js`, `lib/punycode.js`, and `lib/querystring.js` (`0001`–`0004` patches, `moonbit_replacements` in Lockfile v1).

## How It Works

1. **Plan Resolution, MoonBit Module Build & DeepSeek Harness Contract (`nodecute_libnode` + `scripts/build_libnode.mbtx`)**:
   - Invokes `cute plan <profile>` from a `f4ah6o/nodecute` checkout (pinned to Node.js `v26.15.0`, `mode = "libnode-static"`, `--with-intl=small-icu`).
   - Validates that all capabilities required by DeepSeek Harness Desktop (`docs/dsh-desktop-baseline.json` — `core`, `filesystem`, `networking`, `dns`, `http`, `crypto`, `tls`, `compression`, `subprocess`, `workers`) remain included, and that `moonbit_replacements` never collide with `js2c_excludes`.
   - Applies `nodecute`'s ordered patch stack (`0001-without-wasi.patch`, `0002-js2c-exclude-file.patch`, `0003-without-zstd-brotli.patch`, and `0004-js2c-override-file.patch` when `moonbit_replacements` is non-empty).
   - When `moonbit_replacements` is non-empty, runs `nodecute`'s `scripts/build_moonbit_modules.mbtx --target native -- --verify` to compile each MoonBit module to CJS JS, writes a filtered `nodecute-js2c-overrides.txt`, and passes `--js2c-override-file=...` alongside `--js2c-exclude-file=...` to `configure.py` (custom override maps can also be passed via `--js2c-override-file`).
   - Materializes GNU thin archives (`!<thin>`) into self-contained `.a` archives and writes `nodecute-manifest.json` (including `moonbit_replacements`) alongside `lib/libnode.a`.

2. **Native Shim Detection & Node.js v24/v26 V8 Compatibility (`native/libnode_shim`)**:
   - `CMakeLists.txt` and `scripts/build_linux_runtime.sh` inspect `NODE_MAJOR_VERSION` in `node_version.h` and automatically adapt `emoon_node_shim.cpp` for V8 15+ (`Node.js >= 26`, where `Context::GetIsolate()` and `Promise::GetIsolate()` were removed in favor of `v8::Isolate::GetCurrent()`), leaving Node.js v24 and stub builds untouched.
   - Both build paths read `nodecute-manifest.json` from `EMOON_LIBNODE_DIR` and define `EMOON_NODECUTE_PROFILE`.

3. **DeepSeek Harness Verification (`targets/deepseek-harness/verify_nodecute_libnode.mjs`)**:
   - Verifies `emoon_node_smoke` and `emoon.exe` have **0** `uvwasi_`, `node::wasi::`, `node::sqlite::`, `BrotliDecoder`, and `node::zlib::Zstd` symbols (`nm -C`).
   - When `moonbit_replacements` is non-empty, verifies each `nodecute:moonbit-module:<id>` provenance marker is embedded in the linked binary and runs runtime functional parity assertions (including `punycode.version === '2.3.1-nodecute-moonbit'`, `node:path`, and `node:querystring`).
   - Runs an `ELECTRON_RUN_AS_NODE=1` probe confirming all 14 DSH `node:*` builtins (plus `node:https`, `node:tls`, `node:zlib` gzip/deflate) work end-to-end while excluded APIs throw `ERR_UNKNOWN_BUILTIN_MODULE` / `ERR_BROTLI_DISABLED` / `ERR_ZSTD_DISABLED`.

## Usage

```sh
# 1. Preview effective static build plan (with MoonBit module replacements) without compiling Node.js
moon run scripts/build_libnode.mbtx --target native -- \
  --nodecute-dir /path/to/nodecute \
  --profile cute-moonbit-libnode \
  --plan-only

# 2. Build & stage selective static libnode.a with Pure MoonBit modules
moon run scripts/build_libnode.mbtx --target native -- \
  --nodecute-dir /path/to/nodecute \
  --profile cute-moonbit-libnode

# 3. Link emoon_node_shim + cmd/emoon and run full verification
moon run scripts/link_with_libnode.mbtx --target native -- \
  third_party/libnode-v26.15.0-nodecute-cute-moonbit-libnode-linux-x64
```

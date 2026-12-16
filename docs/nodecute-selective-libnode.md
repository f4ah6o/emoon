# Using `nodecute` Selective Static `libnode` in `emoon`

`emoon` supports linking a selectively built static `libnode.a` produced by [`f4ah6o/nodecute`](https://github.com/f4ah6o/nodecute), allowing unused Node.js subsystems (`wasi`/`uvwasi`, `sqlite`, `inspector`, `ffi`, `amaro`, `lief`, `sea`, `npm`) to be physically or compile-time eliminated while retaining every capability required by DeepSeek Harness Desktop (`@deepseek-ai/dsh-desktop@0.3.0-rc.2`).

## How It Works

1. **Plan Resolution & DeepSeek Harness Contract (`nodecute_libnode` + `scripts/build_libnode.mbtx`)**:
   - Invokes `cute plan <profile>` from a `f4ah6o/nodecute` checkout (default profile: `cute-desktop`, pinned to Node.js `v26.15.0`).
   - Validates that all capabilities required by DeepSeek Harness Desktop (`docs/dsh-desktop-baseline.json` — `core`, `filesystem`, `networking`, `dns`, `http`, `crypto`, `tls`, `compression`, `subprocess`, `workers`) remain included. Profiles such as `cute-minimal` (which strip `crypto`/`tls`) are rejected unless `--skip-dsh-check` is passed.
   - Adapts `nodecute`'s configure flags for static embedding in `emoon`: replaces `--shared` with `--enable-static`, disables `--enable-lto` by default for `ld -r --force-group-allocation` compatibility (pass `--enable-lto` to opt in), and ensures `--without-npm`, `--without-node-snapshot` (without `--without-corepack`, which was removed in Node.js v25+), and `--with-intl=small-icu` (unless `--without-intl` is explicitly set).
   - Applies `nodecute` patches (e.g. `patches/v26.15.0/0001-without-wasi.patch`) and writes `nodecute-manifest.json` alongside `lib/libnode.a`.

2. **Native Shim Detection (`native/libnode_shim/CMakeLists.txt`, `scripts/build_linux_runtime.sh`)**:
   - Automatically reads `nodecute-manifest.json` from `EMOON_LIBNODE_DIR` and defines `EMOON_NODECUTE_PROFILE`.
   - `emoon_node_smoke` reports `nodecute_profile=<profile>` (e.g. `nodecute_profile=cute-desktop`).

3. **DeepSeek Harness Verification (`targets/deepseek-harness/verify_nodecute_libnode.mjs`)**:
   - Verifies `emoon_node_smoke` and single-binary `emoon.exe` have **0** `uvwasi_` / `node::wasi::` / `node::sqlite::` symbols (`nm -C`).
   - Runs an `ELECTRON_RUN_AS_NODE=1` runtime probe confirming all 14 `node:*` builtins imported by DeepSeek Harness Desktop (plus `node:https`, `node:tls`, `node:zlib`) work end-to-end (including `worker_threads`, local `http`, `crypto`, and `child_process`), while excluded builtins (`node:wasi`, `node:sqlite`, `node:inspector`, `node:ffi`) and `process.versions.uvwasi` are absent.
   - Runs `targets/deepseek-harness/gate2_host_ipc.mjs` and `targets/deepseek-harness/audit_api_coverage.mjs` against both `emoon_node_smoke` and `emoon.exe`.

## Usage

```sh
# 1. Preview adapted static build plan without compiling Node.js
moon run scripts/build_libnode.mbtx --target native -- \
  --nodecute-dir /path/to/nodecute \
  --profile cute-desktop \
  --plan-only

# 2. Build & stage selective static libnode.a
moon run scripts/build_libnode.mbtx --target native -- \
  --nodecute-dir /path/to/nodecute \
  --profile cute-desktop

# 3. Link emoon_node_shim + cmd/emoon and run full DeepSeek Harness verification
moon run scripts/link_with_libnode.mbtx --target native -- \
  third_party/libnode-v26.15.0-nodecute-cute-desktop-linux-x64
```

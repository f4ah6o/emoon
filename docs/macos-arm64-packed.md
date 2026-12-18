# macOS arm64 Mach-O packed runtime (Phase 6)

This document covers the single-file Mach-O arm64 path only: build a runtime
with saved relink inputs, pack a distribution into a v2 image, relink the
image into `__EMOON,__packed`, ad-hoc sign and verify the result, then launch
it as a self-extracting app. ELF packing, v1 images, zstd, Developer ID
signing, notarization, and DeepSeek Harness Phase 7-8 integration are out of
scope here.

> **Later-phase status.** Phase 5 added the native zstd backend and read-only v1
> compatibility to the MoonBit implementation (`emoon-pack --compression zstd`,
> `emoon-unpack-probe --probe-v1` / `--extract-v1`; see
> [`emoon-pack-v1-compat.md`](emoon-pack-v1-compat.md)), and Phase 9 rebuilt the
> final `dist/dsh` from HEAD `2d0bf05` and measured cold and warm launches (see
> [`emoon-pack-final-report.md`](emoon-pack-final-report.md)). The statements
> below that zstd/v1 are out of scope describe the Phase 6 state. Real Linux
> execution and a real C++ v1 differential remain unverified, and the old
> `native/packed` implementation is retained.

The Phase 7 single-file DeepSeek Harness Desktop build, packaged helper
resolution (`resources/helpers/emoon-open-dialog`), staging tool and real
isolated launch evidence are documented separately in
[`macos-arm64-dsh.md`](macos-arm64-dsh.md).

## 1. Build the bare runtime and relink plan

Use the staged Darwin arm64 static libnode; do not re-download or rebuild it
for this phase. The MoonBit dependency cache may point at the local
`MOON_HOME` used for the earlier phases.

```sh
MOON_HOME=/path/to/moon-home \
EMOON_LIBNODE_DIR=/path/to/darwin-node24-stage \
bash scripts/build_macos_runtime.sh _build/check/phase6-final-runtime
```

The script keeps its existing behavior: it builds the Rust gpui FFI, the
static-libnode shim, the MoonBit `cmd/emoon` executable, and the adjacent
`emoon-open-dialog` helper, verifies arm64 with `lipo`, and runs the
`ELECTRON_RUN_AS_NODE=1` Node-mode smoke before printing the executable path:

- `$BUILD/moon/native/release/build/cmd/emoon/emoon.exe` — bare runtime
- `$BUILD/moon/native/release/build/cmd/emoon/emoon-open-dialog` — helper
- `$BUILD/relink/plan.json` — relink manifest
- `$BUILD/relink/link-argv.nul` — raw NUL-delimited final compiler invocation
- `$BUILD/relink/link-command.txt` — human-readable copy of that invocation
- `$BUILD/.relink-capture/` — internal raw capture used to generate the plan

Node is needed only to generate the relink plan and to run the relink
front-end. The script uses `node` from `PATH`, then the known local path
`$HOME/.local/share/vite-plus/js_runtime/node/26.15.1/bin/node`, or
`EMOON_NODE` when set.

### How the final link is captured

The `bin/cc` wrapper created by the build script still transforms the original
MoonBit link line without changing the produced executable:

- removes `-DMOONBIT_USE_SIMDUTF` and MoonBit's simdutf members from the
  scalar runtime copy while leaving Node's simdutf intact;
- rewrites `-L` paths to the build output and replaces `-lstdc++` with `-lc++`;
- drops Linux-only flags and the legacy `libemoon_unpack.a`;
- expands `@./native/libnode_shim/build/libnode.rsp` into the staged
  `libnode.a` dependency archives plus `-lc++ -lresolv -framework Security
  -framework CoreFoundation`;
- adds `-framework AppKit -framework Security -liconv` for the window link.

When the wrapper sees `-o` equal to the final `emoon.exe`, it saves the exact
post-transformation argv and the original libnode response token. The build
script then runs `scripts/write_macos_relink_plan.mjs` to write
`relink/plan.json`. The original bare binary is never relinked in place.

### Relink plan format (`schema` + `version: 1`)

```json
{
  "schema": "emoon.macos-arm64.relink-plan",
  "version": 1,
  "host": { "os": "Darwin", "os_version": "...", "os_build": "...", "arch": "arm64" },
  "toolchain": {
    "compiler": "/absolute/path/to/clang",
    "compiler_version": "Apple clang version ...",
    "sdk_root": "/absolute/path/to/MacOSX.sdk",
    "sdk_version": "26.5",
    "sdk_build": "...",
    "xcode_version": "Xcode ..."
  },
  "working_directory": "/absolute/worktree/root",
  "build_root": "/absolute/build/output",
  "source_executable": { "path": ".../emoon.exe", "size": 105004264, "mode": "0700", "sha256": "..." },
  "output_argument": ".../emoon.exe",
  "compiler_argv_prefix": ["/absolute/path/to/clang"],
  "link_arguments": ["-isysroot", "...", "-O2", "...objects/static archives...", "-framework", "AppKit", "..."],
  "payload_section": {
    "segment": "__EMOON",
    "section": "__packed",
    "inject_arguments": ["-sectcreate", "__EMOON", "__packed", "<image>"]
  },
  "linker_options": ["-isysroot", "...", "-O2", "-L...", "-lemoon_node_shim", "..."],
  "frameworks": ["Security", "CoreFoundation", "AppKit", "Security"],
  "libraries": ["-lemoon_node_shim", "-lemoon_gpui_ffi", "-lc++", "-lc++", "-lresolv", "-liconv"],
  "linker_search_paths": [".../shim", ".../gpui/release"],
  "inputs": [
    {
      "kind": "object | static_library | dynamic_library | link_input",
      "argument": "path exactly as passed to the linker",
      "path": "/absolute/path",
      "resolved_path": "/realpath/of/symlink/target",
      "size": 123,
      "mode": "0700",
      "sha256": "hex..."
    }
  ],
  "response_expansions": [
    {
      "token": "@./native/libnode_shim/build/libnode.rsp",
      "origin": "scripts/build_macos_runtime.sh cc wrapper expands libnode static archives",
      "expanded_arguments": ["/.../libabseil.a", "..."]
    }
  ],
  "notes": ["..."]
}
```

`link_arguments` is the authoritative ordered argument list after the compiler
path and after removing `-o <original output>`. It includes every object,
static archive, `-L`, `-l`, framework pair, and linker flag. `linker_options`,
frameworks, libraries, and search paths are categorized views of the same
list. `inputs` records every file argument with size/SHA-256; `frameworks`
and `libraries` cover the non-file inputs. `response_expansions` preserves
the response token and the exact ordered archives it expanded to. The raw
argv is also kept in `link-argv.nul`.

## 2. Pack a distribution into an image

The distribution root follows the existing contract: the application lives
under `<distribution>/resources/app` (with `package.json` and its entry), and
other files under `resources/` or elsewhere in the root are included.

```sh
PACKER=_build/native/release/build/cmd/emoon_pack/emoon_pack.exe
$PACKER --image-only \
  --dir /path/to/distribution \
  --out /path/to/output.image \
  [--compression deflate|store] [--level 0..9]
```

`--image-only` writes **only** the v2 image (`[payload][manifest][footer]`)
with mode `0600`; it has no runtime prefix. Output is deterministic for the
same inputs. `--image-only` cannot be combined with `--runtime` (usage exit
2).

The legacy form `emoon-pack --runtime <file> --dir <dir> --out <file>` remains
available for ELF/generic tail-append tests. It now recognises Mach-O/fat
magic at the start of the runtime and rejects it with exit 1 before writing
an output:

```text
emoon-pack: Mach-O runtimes cannot be tail-appended; use --image-only and
scripts/pack_macos_relink.mjs to relink with -sectcreate __EMOON __packed
```

Never append bytes to a Mach-O runtime; the only accepted carrier is the
section described below.

## 3. Relink, sign, verify, and publish one executable

```sh
BUILD=_build/check/phase6-final-runtime
PROBE=_build/native/release/build/cmd/emoon_unpack_probe/emoon_unpack_probe.exe
node scripts/pack_macos_relink.mjs \
  --plan "$BUILD/relink/plan.json" \
  --dir /path/to/distribution \
  --out /path/to/emoon-packed \
  --emoon-pack "$PACKER" \
  --emoon-unpack-probe "$PROBE" \
  [--compression deflate|store] [--level 0..9] \
  [--verify-input-hashes]
```

`scripts/pack_macos_relink.mjs` is the Phase 6 CLI front-end. In order it:

1. validates the plan schema/version and input sizes (and optionally every
   input SHA-256 with `--verify-input-hashes`);
2. rejects an output inside the distribution root, a symlink output, a
   non-regular output, or an alias of the plan's source executable;
3. creates a private temporary directory next to `--out`, runs
   `emoon-pack --image-only`, and checks the v2 footer/image size;
4. invokes `plan.toolchain.compiler` with exactly
   `plan.link_arguments + -sectcreate __EMOON __packed <image> -o <staged>`
   from `plan.working_directory`;
5. uses an independent Mach-O parser to require one `__EMOON` segment, one
   plain regular `__packed` section (flags 0, reserved fields 0), section
   offset equal to segment `fileoff`, section size equal to `footer.image_size`,
   and stream-compares every section byte with the generated image;
6. runs `/usr/bin/codesign --force --sign - <staged>`, then
   `/usr/bin/codesign --verify --strict --verbose=2 <staged>`;
7. verifies arm64 with `/usr/bin/lipo <staged> -verify_arch arm64`, checks the
   section bytes again after signing, and optionally runs
   `emoon-unpack-probe --probe <staged>` requiring `valid`;
8. `fsync`s the staged file, atomically `rename`s it to `--out` in the same
   directory, and `fsync`s the output directory. Temporary siblings are
   removed on every failure path; the existing output is untouched until the
   final rename.

`ld64` page-aligns the `__EMOON` segment `filesize` (for example 16384) even
when the `__packed` section is only 1933 bytes. That padding is outside the
section. The section payload itself must equal the image byte-for-byte, with
the v2 footer ending exactly at the section end.

The resulting file is a thin arm64 Mach-O `MH_EXECUTE` with an ad-hoc
signature. No Developer ID identity, notarization, hardened runtime, or
Gatekeeper/quarantine behavior is claimed.

## 4. Runtime self-extraction behavior

Startup resolves the actual executable with `_NSGetExecutablePath` followed
by `realpath` (symlink and `..` components are resolved; non-UTF-8/unresolved
paths fail closed rather than becoming bare). `cmd/emoon` and
`packed/extractor` are linked together through `cmd/emoon/moon.pkg`; the
existing `emoon-open-dialog` helper generation and the build script's Node
mode smoke are unchanged.

- `ELECTRON_RUN_AS_NODE=1` still runs Node mode before any extraction.
- If `--app-dir <dir>` is explicitly present, the runtime uses that directory
  exactly as before and **skips** self-extraction; no packed cache is required
  or touched. This works for both packed and bare runtimes.
- Without `--app-dir`, Darwin calls the strict extractor on the resolved
  executable:
  - valid packed carrier: extracts/validates through the v2 cache and uses
    `<cache-root>/resources/app` as the app directory with `isPackaged=true`;
  - valid bare Mach-O: no cache is created; existing embedded-VFS behavior
    (for example `--self-test`) is preserved;
  - corrupt packed carrier or cache/IO failure: prints an error beginning
    `emoon: invalid distribution or extraction failure` (or the cache/IO
    variant) and exits 1. It never degrades a corrupt packed carrier to bare
    and never launches the embedded app.

Cache base selection is the existing extractor contract:
`$XDG_CACHE_HOME/emoon/packed-v2/<manifest_sha256>` when a valid absolute
nonempty `XDG_CACHE_HOME` is set, otherwise
`$HOME/Library/Caches/emoon/packed-v2/<manifest_sha256>` on macOS. The key is
the lowercase hex manifest SHA-256. Cache directories are mode `0700`;
extracted files are `0600`, or `0700` when the manifest executable bit is
set. A warm launch validates the extracted tree and rehashes the carrier
payload, but does not re-extract or rewrite the cache tree.

The single-file requirement is strict for this path: place only the relinked
executable in a separate directory and run it without `--app-dir` and without
the distribution tree. The Phase 6 runtime looks for the adjacent
`emoon-open-dialog` helper and the minimal fixture does not use native
dialogs. Phase 7 generalizes this in the same embedded Electron module:
`EMOON_OPEN_DIALOG_HELPER` (absolute override), the adjacent helper, then
`process.resourcesPath/helpers/emoon-open-dialog` and
`dirname(process.resourcesPath)/helpers/emoon-open-dialog` are tried in that
order. The generic staging script copies a built helper to
`resources/helpers/<name>` with mode `0755`, the v2 manifest records its
executable bit, and the strict extractor materializes it as `0700`. See
[`macos-arm64-dsh.md`](macos-arm64-dsh.md) for the Phase 7 runtime rebuild,
staging and real DSH evidence; bare/Phase 6 adjacent-helper behavior is
unchanged.

## 5. Verification commands and observed results

Host for the measured run: Apple M2, macOS 27.3 (build 26C62), arm64, Xcode
26.5, Apple clang 21.0.0 (clang-2100.1.1.101), SDK 26.5 (25F70); exact
versions are also recorded in `relink/plan.json`.

```sh
# Native unit tests for the packed libraries
moon test --target native \
  -p packed/format -p packed/compression -p packed/builder \
  -p packed/platform -p packed/extractor -p packed/executable

# Pure wasm-gc tests for target-independent packages
moon test --target wasm-gc \
  -p packed/format -p packed/compression -p packed/builder -p packed/executable

# Existing packer/unpacker acceptance tests
node tests/acceptance/emoon_pack_v2.mjs
node tests/acceptance/emoon_unpack_v2.mjs

# Phase 6 end-to-end (minimal AppKit window fixture)
node tests/acceptance/emoon_macho_relink_v2.mjs \
  --runtime _build/check/phase6-final-runtime/moon/native/release/build/cmd/emoon/emoon.exe \
  --plan _build/check/phase6-final-runtime/relink/plan.json \
  --packer _build/native/release/build/cmd/emoon_pack/emoon_pack.exe \
  --probe _build/native/release/build/cmd/emoon_unpack_probe/emoon_unpack_probe.exe \
  --out _build/check/phase6-packed/emoon \
  --evidence _build/check/phase6-evidence.json
```

The Phase 6 acceptance script compiles
`tests/acceptance/macos_window_probe.m` to query
`CGWindowListCopyWindowInfo` and records on-screen window metadata for the
runtime PID. Every runtime launch uses a disposable `HOME`, `TMPDIR`, and
`EMOON_USER_DATA_DIR`, `PATH=/no-tools` (no developer tools or Node), and
`/usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network*)'`.
All temporary test roots are removed in `finally`.

Observed Phase 6 run (18/18 checks, see `_build/check/phase6-evidence.json`):

- relink plan: 52 inputs (2 objects, 50 static libraries; 43 expanded libnode
  archives), 4 framework entries, 71 exact link arguments;
- distribution: 6 files including the 3-file minimal window fixture, data
  binary, non-executable `0640` resource, executable `0755` script; v2 image
  1933 bytes, deterministic, mode `0600`, key
  `7a0b8239ed9d7f9b24b9ab082186944ace272e0bbc6b40c76090de70bd99a4d2`;
- relinked single Mach-O: 104,410,336 bytes, section `__EMOON,__packed`
  1933 bytes at file offset 69,730,304, `codesign --verify --strict` PASS,
  `Signature=adhoc`, `lipo -verify_arch arm64` PASS, `otool -l` reports the
  section, independent parser confirms byte-exact section/image equality;
  final artifact SHA-256
  `9a63cb450ba849e56e0a485beb7ca20c270f1ca8e57795c915d32568fba24d81`;
- isolated cold run: exit 0, cache created at
  `$HOME/Library/Caches/emoon/packed-v2/7a0b...a4d2`, 6 files verified
  content/mode/owner/nlink, WindowServer saw
  `layer=0 onscreen=1 width=320.0 height=232.0 owner=emoon name=emoon macOS smoke`;
- warm run: exit 0, same cache root inode/mtime/content snapshot unchanged,
  no new cache or staging entries (no re-extraction);
- copied executable in another directory: exit 0, same cache reused;
- symlink invocation: resolves the real executable, exit 0, same cache;
- packed and bare `--app-dir tests/fixtures/macos-arm64-window`: exit 0,
  WindowServer on-screen window observed, no extraction cache created
  (`--app-dir` skipped extraction);
- bare runtime without `--app-dir`: embedded VFS `--self-test` still exits 0
  with `emoon-minimal-electron-app`, `rect_ok=true`, `bg_pixel_ok=true`, no
  cache created;
- relink failure cleanup: an output inside the distribution is rejected and a
  failing linker invocation removes its temporary sibling without publishing
  output;
- corrupt-payload and corrupt-footer copies: after flipping bytes and
  re-signing ad hoc, `codesign --verify --strict` still PASSes (so the failure
  is in the runtime carrier check, not the kernel rejecting a signature), the
  strict probe reports invalid, and execution exits 1 with
  `emoon: invalid distribution or extraction failure...` without launching
  the fixture or publishing the cache key directory.

Final timing measurements on this host: runtime build plus relink-plan
generation completed in 50.92 s; relink+sign+verify for the 1.9 KiB image
took 1.32 s in the final run (1.2-1.4 s across runs); cold launch 8.4 s and
warm launch 6.7 s in the final run (the fixture itself holds its window for
6.5 s). The 1 GiB synthetic probe in
`_build/check/macho-probe/OBSERVATIONS.md` linked in 3.62 s and re-signed in
4.84 s; that probe is not a full emoon link and its source added incidental
section bytes, so only the actual Phase 6 measurements above are treated as
the emoon result. Real-emoon relinks for gigabyte payloads were not measured.

## 6. Constraints and unverified items

- Only thin little-endian 64-bit arm64 `MH_EXECUTE` Mac-O is supported. Fat/
  universal binaries, x86_64, 32-bit, dylibs, and bundles are rejected as
  invalid by the strict carrier parser.
- The strict carrier parser accepts full 16-byte Mach-O fixed names without a
  NUL terminator (ld64 emits names such as `__gcc_except_tab`), while still
  rejecting nonzero padding after a NUL. Carrier section checks require
  unique `__EMOON,__packed`, plain `S_REGULAR` flags 0, zero reserved fields,
  section offset equal to segment `fileoff`, section size equal to
  `footer.image_size`, and footer at section end with no section padding.
- Developer ID signing, notarization, hardened runtime, Gatekeeper/quarantine,
  and distribution through app bundles are **not implemented or verified**.
- The full Phase 6 run used the 3-file AppKit fixture, not DeepSeek Harness
  Desktop. The Phase 7 DeepSeek Harness single-file distribution (`dist/dsh`)
  and its real launch evidence are in [`macos-arm64-dsh.md`](macos-arm64-dsh.md).
- No screenshot or pixel-level capture was taken for the full relinked app;
  evidence is the AppKit/WindowServer on-screen window metadata plus the clean
  exit log. The fixture was already known not to support window capture.
- Interactive bare no-argument embedded launch was not asserted as a pass:
  in this environment both the original baseline binary and the new binary
  exited with `emoon: app execution or teardown failed`; the deterministic
  embedded VFS `--self-test` path and `--app-dir` paths are verified instead.
  No regression was introduced by Phase 6 in that observed behavior.
- Linux, v1 format compatibility, zstd backend, >4 GiB payloads, concurrency,
  interruption, disk-full, and other Phase 9 hardening matrix items are not
  part of this Phase 6 result. Existing extractor unit tests cover the
  earlier package contracts, and existing packer/unpacker acceptance tests
  remain the regression baseline.

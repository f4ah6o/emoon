# emoon packed v1 legacy compatibility and native zstd backend (Phase 5)

Status: implemented and verified on macOS arm64 (Darwin, APFS). Linux execution,
the real Linux C++ v1 packer/extractor, and a real emoon Linux ELF payload were
not run in this environment; see [Unverified items](#unverified-items).

> Phase 9 update: the final `dist/dsh` has since been rebuilt from HEAD
> `2d0bf05` and a real DSH cold/warm launch was measured; `stage_electron_dist`
> and the DSH build acceptance also ran in Phase 7/9. See
> [`emoon-pack-final-report.md`](emoon-pack-final-report.md). The "not re-run
> by Phase 5" notes below are historical.

## 1. What is implemented

- **Read-only Packed Format v1 metadata reader** in `packed/legacy` (pure
  MoonBit, builds and tests on both `native` and `wasm-gc`). It implements the
  v1 footer, geometry, manifest, path, ordering, extent, and hash rules from
  `native/packed/FORMAT.md`, `pack_format.cc`, and `docs/emoon-pack-baseline.md`.
  It intentionally uses its own `LegacyFooter`/`LegacyEntry`/`LegacyError`
  types rather than v2 `@format` types.
- **Strict ELF64 v1 carrier probe/extraction** in `packed/extractor/legacy.mbt`
  with new `--probe-v1` / `--extract-v1` modes of the existing
  `cmd/emoon_unpack_probe` binary. The ELF structure is parsed by the strict
  `packed/executable` ELF64 parser (the pure `elf64_logical_eof` core is now
  also exposed as `locate_elf64_runtime`); the v1 carrier requires
  `footer.payload_offset == ELF logical EOF`, exact footer geometry at physical
  EOF, and every trailing byte accounted for.
- **Native zstd backend** in `packed/zstd` (thin C FFI over libzstd) wired into
  `@compression` (`Codec::Zstd`), `packed/builder` (`--compression zstd`), and
  legacy v1 extraction. Native targets report `zstd_backend_available() == true`;
  `wasm-gc` uses `fallback_impl.mbt` and still fails closed with
  `ZstdBackendUnavailable`.
- **v1 extraction cache** under `<cache-base>/emoon/packed-v1/<manifest-sha256-hex>/`.
  Cold extraction, warm-cache reuse with carrier re-verification, corruption
  rejection, strict cache validation/rebuild, symlink/hardlink rejection, the
  per-key `flock` lock, stale staging cleanup, and atomic publication are
  implemented and tested. The v2 cache (`emoon/packed-v2`) is untouched and
  never used by v1.
- **Independent v1 fixtures**: `tests/fixtures/packed-v1/tools/generate_golden.mjs`
  builds v1 containers from the written byte contract using Node v26 builtin
  zlib zstd (bundled libzstd 1.6.0) and `node:crypto` SHA-256, independent of
  the MoonBit reader and of the libzstd 1.5.7 archive linked into the reader.
  The golden container hash is embedded in `packed/legacy/golden_data_test.mbt`.
  The Phase 0 ledger (`cases.json`/`schema.json`) is preserved; coverage
  additions are recorded in `tests/fixtures/packed-v1/PHASE5_EVIDENCE.md`.

No v1 writer is added. The Darwin runtime (`cmd/emoon`) remains v2-only; the
Linux C++ v1 runtime in `native/packed` is unchanged.

## 2. v1 read rules implemented

### Footer (exactly 160 bytes at physical EOF)

- magic `EMOONPCK`, format version exactly 1, footer length exactly 160, flags
  exactly 0, entry count <= 1,000,000.
- trailing checksum: SHA-256 of footer bytes `[0,128)` compared with bytes
  `[128,160)`; verified before trusting version/length/flags/fields.
- geometry: file size >= 160; `payload_offset != 0`; `manifest_length` in
  `1..=128 MiB`; 64-bit checked sums for `payload_offset + payload_length`,
  `manifest_offset + manifest_length`, `manifest_end + 160`;
  `manifest_offset == payload_offset + payload_length`; footer end exactly
  equals file size; the C++ `payload_offset >= manifest_offset && payload_length != 0`
  rejection is mirrored.
- `footer_checksum` covers geometry and embedded hashes. `manifest_sha256`
  covers the complete manifest bytes and is verified before decode.
  `payload_sha256` is verified by streaming the exact compressed payload range
  (cold extraction, probe, warm-cache return, and raced-publication adoption).

### Manifest (24-byte header + entries in sorted order)

- magic `EMOONMF1`, version 1, flags 0, header count exactly equal to footer
  count and <= 1,000,000; length `24..=128 MiB`; no trailing bytes.
- each entry: fixed 64 bytes (`u32 path_len`, `u32 executable`, `u64 size`,
  `u64 compressed_offset`, `u64 compressed_length`, 32-byte plaintext SHA-256)
  followed by exactly `path_len` raw path bytes. `path_len` 1..4096,
  `executable` exactly 0 or 1, truncated fixed/path records rejected.
- entries strictly sorted in unsigned bytewise lexicographic order; duplicates
  and unsorted entries rejected.
- extents (payload-relative): each `compressed_length >= 4`; first offset 0;
  contiguous, ordered, non-overlapping with 64-bit overflow checks; sum exactly
  equals footer `payload_length`. Empty files are represented by a nonempty frame
  and size 0; the golden fixture includes an empty file.

### Paths

Raw byte paths, matching `valid_relative_path`: nonempty, 1..=4096 bytes, not
absolute, no trailing `/`, no NUL, no empty component, component <= 255 bytes,
no `.` or `..` component, depth <= 128. As in v1, there is **no** UTF-8
validation, Unicode normalization, case-fold collision check, backslash
rejection, or ASCII-control rejection; non-UTF-8 paths and backslash/control
bytes are preserved and accepted by the parser. Darwin/APFS cannot create
filenames containing invalid UTF-8 bytes (the OS returns EILSEQ); extraction on
such a path fails closed before publication instead of applying a lossy
transformation. The parser and cache-tree code key entries by raw-byte hex so
non-UTF-8 names never collide with or masquerade as UTF-8 names.

### zstd

Every v1 extent is one independent regular zstd frame. The extractor rejects a
non-regular first magic (including skippable frames), dictionaries, frame
checksum corruption, truncated frames, bytes after the frame end (trailing or
concatenated frames), output beyond the declared plaintext size, output shorter
than the declared size, and plaintext SHA-256 mismatch. The frame must end
exactly at `compressed_offset + compressed_length` and consume every byte.
Streaming uses bounded 64 KiB input and libzstd-sized output buffers with a
fresh `ZSTD_DCtx` per entry; no whole-file, whole-payload, or whole-image buffer
is required. The writer path used to create the golden fixtures enables the zstd
frame checksum; like the C++ v1 extractor, the reader does not audit the frame
header for checksum presence and accepts a valid frame without one (tested).

## 3. Native zstd backend: linking, license, reproduction

### Assets and license

- Public headers vendored under `packed/zstd/vendor/`: `zstd.h`, `zstd_errors.h`
  and `LICENSE` from Node 24.22.3 `deps/zstd/lib` (Zstandard **1.5.7**). Hashes
  and provenance are in `packed/zstd/vendor/README.md`. The upstream header is
  dual-licensed BSD-style / GPLv2 ("You may select, at your option, one of the
  above-listed licenses"); emoon uses the BSD-style option and ships the
  license text alongside the headers.
- The arm64 static archive is **not copied into the repository**. It is
  `/Users/obara/src/emoon-macos-arm64/_build/darwin-node24-stage/lib/libzstd.a`
  (symlink to Node 24.22.3 `out/Release/libzstd.a`, SHA-256
  `3d5e0e41318594b383483c1264530ffffe6bcfb8a2be3d5665ee4db703640e35`).
- `native/libnode.rsp` is absent on disk in this worktree; the macOS runtime
  build wrapper in `scripts/build_macos_runtime.sh` treats
  `@./native/libnode_shim/build/libnode.rsp` as a marker and appends
  `"$EMOON_LIBNODE_DIR"/lib/*.a`, which already includes `libzstd.a`. Therefore
  the runtime build needs no new archive source; the new stub's `ZSTD_*`
  references resolve from the already-linked archive, and no duplicate ZSTD
  definitions were observed in `libnode.a`. `cmd/emoon/moon.pkg` was left
  unchanged.

### MoonBit/CLI build reproduction

`packed/zstd/moon.pkg` includes only the package-local vendored headers and
passes the staged archive path as a relative link input. Since MoonBit applies
`link.native.cc-link-flags` only to the package being linked, the relative path
`./_build/zstd-stage/lib/libzstd.a` is declared in the native consumer packages
that link tests/executables (`packed/compression`, `packed/builder`,
`packed/executable`, `packed/extractor`, `cmd/emoon_pack`,
`cmd/emoon_unpack_probe`). No absolute host path appears in any product or
package file.

```sh
export EMOON_LIBNODE_DIR=/Users/obara/src/emoon-macos-arm64/_build/darwin-node24-stage
bash scripts/stage_moonbit_zstd.sh        # creates ignored _build/zstd-stage/lib/libzstd.a symlink
moon test --target native packed/format packed/compression packed/executable \
  packed/builder packed/platform packed/extractor packed/legacy packed/zstd
moon test --target wasm-gc packed/format packed/compression packed/executable \
  packed/builder packed/legacy packed/zstd
moon build --target native --release cmd/emoon_pack cmd/emoon_unpack_probe
```

`moon clean` removes `_build/zstd-stage`; re-run the staging script afterwards.
On non-native targets the zstd package has no C stub and the fallback reports
unavailable. `scripts/stage_moonbit_zstd.sh` is idempotent and can also be run
without `EMOON_LIBNODE_DIR` when `_build/zstd-stage/lib/libzstd.a` is already a
valid arm64 archive (it is reused); if neither source exists it exits with a
clear error. `scripts/build_macos_runtime.sh` and the packer/probe/runtime
MoonBit builds in `scripts/build_macos_dsh.sh` invoke staging automatically
before `moon build`, so `EMOON_LIBNODE_DIR` is the only staging input those
builders need. The runtime build was regression-checked with
`bash scripts/build_macos_runtime.sh <newdir>` using the staged libnode
directory; see the Phase 5 report for the result.

### Backend boundary and size rules

- `@zstd.compress_exact(plaintext, level)`: 0..=4 MiB input, level 1..=19,
  fresh `ZSTD_CCtx`, single regular frame via `ZSTD_compress2` recording frame
  content size and checksum, no dictionary ID, output bounded to 8 MiB.
- `@zstd.decompress_exact(stored, expected_length)`: 1..=8 MiB stored (v2 chunk
  rules), expected plaintext 0..=4 MiB, requires regular magic, a present frame
  content size equal to the declared plaintext length (a reference frame that
  omits its content size is rejected as `ZstdFrameMalformed`; tested), exactly one complete
  frame with no trailing/concatenated bytes, no dictionary, valid checksum when
  present, and output exactly equal to declared size. It allocates one extra
  byte of output capacity to detect overflow before returning any plaintext.
  Errors are classified and propagated; failed decodes return no partial data.
- `@zstd.decode_fd_exact(src_fd, src_offset, src_len, dst_fd, expected_length)`:
  legacy v1 streaming decoder from the borrowed descriptor of the already-open
  `O_NOFOLLOW|O_CLOEXEC` regular image file, fresh `ZSTD_DCtx` without a
  dictionary, exact-extent consumption, output capped at the declared uint64
  plaintext size, arbitrary plaintext/file size streamed with bounded buffers.
  The caller verifies plaintext SHA-256 after writing; `packed/extractor`
  verifies the plaintext by bounded read-back and exact size before fsync and
  publication.
- `@compression` maps the backend into `Codec::Zstd` with new classified errors
  `ZstdCompressionFailed`, `ZstdDecompressionFailed`, `ZstdFrameMalformed`,
  `ZstdTruncated`, `ZstdTrailingData`, `ZstdDictionaryRequired`,
  `ZstdChecksumMismatch`; existing `OutputTooLarge`, `StoredChunkTooLarge`,
  `PlaintextTooLarge`, `InvalidCompressionLevel`, and
  `ZstdBackendUnavailable` remain. `compress_chunk_best` still selects only
  Deflate-or-Store; explicit `--compression zstd` emits every chunk as zstd.
- libzstd 1.5.7 is used by the production backend; Node v26.15.1 builtin zlib
  (bundled libzstd 1.6.0) is the independent reference for generated vectors
  and for decompressing emoon-pack's zstd output in acceptance tests.

## 4. v1 cache behavior and differences from the C++ v1 runtime

- Namespace and key: `<normalized-cache-base>/emoon/packed-v1/<key>/`, where
  `<key>` is lowercase hex of the verified footer `manifest_sha256`. Same lock
  name `<key>.lock` in `packed-v1`, opened `O_CREAT|O_RDWR|O_NOFOLLOW|O_CLOEXEC`
  mode 0600, flock exclusive, `fstat` regular/current-owner/nlink=1 checked.
- Cache base resolution reuses the v2 MoonBit resolver: a nonempty
  `XDG_CACHE_HOME` overrides; otherwise the Darwin platform default is
  `$HOME/Library/Caches`. Therefore on macOS the fallback base is
  `$HOME/Library/Caches/emoon/packed-v1/<key>`, **not** Linux v1's
  `$HOME/.cache/emoon/packed-v1/<key>`. `XDG_CACHE_HOME` behavior and the
  `emoon/packed-v1/<key>` suffix match. Relative/traversal bases and missing
  env are rejected.
- **Stricter managed-directory policy:** `emoon` and `packed-v1` existing
  directories must be current-user-owned with exact mode 0700; wrong modes,
  symlinks, or non-directories are rejected fail-closed. The historical Linux
  v1 `ensure_private_child_directory` could chmod-repair modes or replace
  wrong-type occupants. This is a deliberate strict-vs-repair divergence, not
  claimed byte-for-byte equivalence of cache repair behavior.
- Final per-key cache directories are validated exactly (no extras/missing,
  real directories 0700 owned by euid, regular files nlink=1, exact
  size/mode 0700 executable or 0600 regular, exact plaintext SHA-256, no
  symlinks/specials) and re-keyed by raw-path hex. Invalid final trees are
  removed under the lock and rebuilt; a fully valid cache is used only after
  re-verifying footer/manifest/ELF geometry and streaming the full payload
  SHA-256 from the carrier.
- Staging is `.tmp-<key>-<pid>-<random128>` with OS secure randomness (the C++
  v1 used a time/pid mt19937 token); stale cleanup matches only that exact
  grammar for the same key. Files are created `O_EXCL|O_NOFOLLOW`, implied
  directories are `O_NOFOLLOW`/0700, fsynced child-first, published by
  same-parent `renameat`, and staging is cleaned on failure. A raced final is
  adopted only after full cache and carrier validation.
- v1 extraction streams zstd plaintext from the original carrier fd, then
  verifies plaintext size/hash by reading back the staged file with bounded
  buffers before fsync. It requires no whole-file memory.
- Empty distributions: v1 accepts zero entries, zero payload bytes, and a
  24-byte header-only manifest in metadata validation. The cache validation
  builds an empty expected tree; this should behave like an empty cache root
  (not separately covered by the macOS acceptance fixture matrix).

## 5. Verification performed on this host

All commands were run in the Phase 5 worktree with the staged archive above.

| Check | Result |
| --- | --- |
| `moon test --target native` all packed packages (format, compression, executable, builder, platform, extractor, legacy, zstd) | **117 passed, 0 failed** |
| `moon test --target wasm-gc` (format, compression, executable, builder, legacy, zstd) | **106 passed, 0 failed** |
| `node tests/acceptance/emoon_pack_v2.mjs <emoon_pack>` | **29 passed, 0 failed, 2 pre-existing host-filesystem skips**; includes `--compression zstd` default/1/19, Node zlib `zstdDecompressSync` interop on every chunk, determinism, >4 MiB two-chunk split |
| `node tests/acceptance/emoon_unpack_v2.mjs <emoon_pack> <probe>` | **18 passed, 0 failed**; includes a native zstd v2 extraction/warm/corrupt-payload case |
| `node tests/acceptance/emoon_legacy_v1.mjs <probe>` | **10 passed, 0 failed**; see below |
| `node tests/acceptance/electron_virtual_module.mjs` | passed (pure Node; unaffected by zstd link) |
| `EMOON_LIBNODE_DIR=<stage> bash scripts/build_macos_runtime.sh _build/p5-runtime-check` | **exit 0**; built arm64 `emoon.exe` and relink plan; the script's `ELECTRON_RUN_AS_NODE=1 emoon.exe -e 'assert process.arch=="arm64"'` check passed with the zstd stub linked into the runtime |
| `node tests/acceptance/emoon_macho_relink_v2.mjs --runtime <built emoon.exe> --plan <build>/relink/plan.json --packer <emoon_pack> --probe <emoon_unpack_probe>` | **PASS, 17 checks**; Mach-O relink, ad-hoc codesign, cold/warm self-extraction with WindowServer evidence, `--app-dir` regression, corrupt-carrier rejection all passed with the zstd stub linked into the runtime |

`emoon_legacy_v1.mjs` covers: independent 7-file v1 fixture (empty, hidden,
executable, nested/space/Unicode, >4 MiB single zstd frame), valid/bare/invalid
probe classification and v2/v1 format isolation, 16 footer/manifest/payload/
geometry/ELF corruption variants rejected by probe and extraction with no
published cache or staging leak, cold/warm extraction with exact modes/tree,
damaged carrier with warm cache rejected, XDG/HOME cache-base resolution and
traversal rejection, 10 planted cache tamper variants detected/rebuilt with
external symlink/hardlink targets untouched, strict managed dir/lock/cache-base
symlink and wrong-mode fail-closed behavior, 9 zstd strictness variants
(truncated, trailing byte, concatenated frame, skippable prefix, bad checksum,
dictionary-assisted frame, output beyond/under declared size, wrong plaintext
hash) plus a valid no-checksum positive control, and 6 concurrent cold
extractions serialized to one intact cache.

Golden/provenance:
`tests/fixtures/packed-v1/tools/generate_golden.mjs` output container SHA-256
`8aadebde7e0a6c1c01bfea9e22acc8fbc3797637875480c5b3339fae6794194f`
(688 bytes: 128 runtime + 86 payload + 314 manifest + 160 footer; 4 entries).
The same generator builds the acceptance fixtures; it uses Node zlib zstd
1.6.0 + node:crypto only, never the MoonBit/C backend under test.

## 6. Unverified items

- **No Linux execution:** the Linux C++ harness/runtime, real x86-64/aarch64
  Linux emoon ELF, and Linux `openat2`/cache environment were not run. No
  claim is made about `docs/emoon-pack-baseline.md`'s C++ tests beyond source
  inspection.
- **No real C++ v1 packer output comparison:** the existing C++ packer cannot
  be built on this macOS host and was not executed. Compatibility is checked
  against the written format contract, the reference C++ functions reviewed in
  source, and independently generated Node golden bytes; no byte-for-byte
  comparison against a binary produced by the real C++ `emoon-pack` was run.
- **Real emoon/DSH v1 payloads and scale:** no real Linux emoon distribution or
  large DSH v1 container was extracted; performance and >4 GiB offsets are not
  tested. The >4 MiB single-file v1 frame is tested. The v1 golden manifest has
  4 entries; metadata unit tests cover boundaries (4096-byte path, 255-byte
  component, depth 128/129, 1,000,000 count limits, 128 MiB manifest length)
  without allocating a 1,000,000-entry image in the acceptance run.
- **Non-UTF-8 path extraction on Darwin:** parsing is verified; APFS rejects
  creating invalid UTF-8 filenames, so extraction fails closed on this host.
  Behavior on a Linux filesystem accepting raw names is not executed here.
- **Dictionary error classification nuance:** a reference frame compressed by
  `ZSTD_compress_usingDict` with a raw-content dictionary is rejected (tested,
  reported as `ZstdDecompressionFailed` because raw dictionaries carry no frame
  ID). A formatted dictionary frame carrying a dictionary ID should map to
  `ZstdDictionaryRequired`; that specific variant was not generated/run.
- **Cache edge cases:** empty-distribution extraction, RLIMIT_FSIZE/disk-full,
  real crash timing, fsync/rename failures, and stale-staging cleanup
  interference are tested for v2 but not repeated for v1 acceptance. v1 code
  reuses the same staging/lock/fsync primitives.
- **Developer ID signing, DSH single-file relink/dist regeneration:** not
  changed or re-run by Phase 5; existing deflate `dist/dsh` remains valid.
- **Runtime e2e depth:** the runtime build and Phase 6 Mach-O relink acceptance
  passed as shown above. A DSH-scale runtime launch was not repeated in
  Phase 5 and `dist/dsh` was not regenerated. `stage_electron_dist.mjs` was not
  run because no `@electron/asar` module was found on this host path.

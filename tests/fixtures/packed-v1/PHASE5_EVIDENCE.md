# Phase 5 legacy-v1 reader / zstd evidence (appendix to the Phase 0 ledger)

This file is an **appendix**. It does not rewrite the Phase 0 ledger
(`cases.json`, `schema.json`, `README.md`) or its provenance. The original
ledger at version `1.0.0` remains 45 concrete cases (28 `existing-test`,
17 `spec-only`) plus 9 `planned-unverified` boundaries, all prepared by source
inspection on macOS with no C++ build/test or golden bytes at that time.

Phase 5 added MoonBit-native tests and an independent Node golden generator.
The real Linux C++ suite was still not built or executed here; therefore no
ledger case is promoted from `spec-only` or planned to `existing-test`, and the
`verification_status.cpp_built_here/cpp_tests_run_here` fields remain false.
Coverage added by Phase 5 is recorded below instead.

## Added files

- `tools/generate_golden.mjs`: independent v1 container generator using Node
  v26.15.1 builtin `zlib.zstdCompressSync` (bundled libzstd 1.6.0) and
  `node:crypto` SHA-256, with manual v1 little-endian layout from
  `native/packed/FORMAT.md`. No MoonBit or C++ v1 code is imported.
- Golden bytes embedded in `packed/legacy/golden_data_test.mbt`: 688-byte
  container (SHA-256 `8aadebde7e0a6c1c01bfea9e22acc8fbc3797637875480c5b3339fae6794194f`),
  160-byte footer, 314-byte manifest, 86-byte payload; 4 entries including an
  empty file, executable, and raw non-UTF-8 path bytes `raw-\x80.bin`.
- `packed/legacy/legacy_test.mbt`, `golden_data_test.mbt`: native + wasm-gc
  parser/path/geometry/extent/footer/manifest tests.
- `packed/compression/zstd_backend_test.mbt`, `packed/compression/zstd.mbt`,
  `packed/zstd/**`: native zstd backend, fail-closed wasm-gc fallback, and
  independent Node/libzstd vectors.
- `packed/extractor/legacy.mbt`, `cmd/emoon_unpack_probe` `--probe-v1` /
  `--extract-v1`, `tests/acceptance/emoon_legacy_v1.mjs`: probe, extraction,
  cache, corruption, symlink/tamper, zstd-strictness, concurrency acceptance.

## Phase 5 MoonBit coverage mapped to existing ledger IDs

The Phase 5 tests are MoonBit/acceptance tests, not the existing C++ test names;
they are listed as additional coverage, not as execution of the C++ assertions.

| Ledger ID(s) | Added MoonBit/acceptance test(s) | Result on this host |
| --- | --- | --- |
| `format-manifest.valid-sorted-accepted`, `format-footer.encode-decode-roundtrip`, `container-valid.packed-footer-and-payload-bounds-decodable` | `packed/legacy`: `legacy golden footer, manifest, and metadata decode strictly` | pass native + wasm-gc |
| `format-manifest.traversal-path-rejected`, `duplicate-paths-rejected`, `unsorted-entries-rejected`, `noncontiguous-compressed-bounds-rejected`, `unsorted-paths-with-contiguous-extents-rejected`, `nonboolean-executable-bits-rejected`, `header-flags-nonzero-rejected`, `header-version-nonzero-rejected`, `header-count-mismatch-rejected`, `trailing-bytes-rejected` | `packed/legacy`: `legacy manifest decode rejects header, count, entry, boolean, truncation, and trailing failures`; `legacy manifest extents must be ordered, contiguous, non-overlapping, >=4, and cover payload` | pass native + wasm-gc |
| `format-footer.corrupt-checksum-rejected`, `version-nonzero-rejected`, `length-non160-rejected`, `flags-nonzero-rejected`, `count-over-maximum-rejected`, `geometry-payload-offset-zero-rejected`, `geometry-manifest-length-out-of-bounds-rejected`, `geometry-manifest-gap-rejected`, `geometry-footer-not-at-eof-rejected`, `geometry-overflow-rejected` | `packed/legacy`: `legacy footer decode rejects size, magic, checksum, version, length, flags, and count`; `legacy footer geometry enforces exact EOF, nonzero offsets, bounds, and overflow` | pass native + wasm-gc |
| `container-bare-invalid.bare-runtime-absent`, `corrupt-footer-last-byte-rejected`, `damaged-footer-magic-no-bare-fallback`, `truncated-by-one-byte-invalid-with-warm-cache` | `tests/acceptance/emoon_legacy_v1.mjs`: v1 probe bare/valid/isolation; corrupt footer-magic/checksum/truncated variants; warm-cache damaged carrier | pass native acceptance (10/10) |
| `payload-integrity.first-frame-magic-byte-flip-rejected-fresh-cache`, `warm-cache-does-not-mask-damaged-payload`, `interior-frame-checksum-byte-flip-rejected` | `emoon_legacy_v1.mjs`: payload-byte corruption, warm-cache carrier damage, zstd bad-checksum/truncated/trailing/concatenated/skippable/dictionary/size variants | pass |
| `container-valid.verified-cache-reuse`, `cache-integrity.planted-file-symlink-never-followed-cache-rebuilt`, `cached-file-content-tamper-detected-and-rebuilt`, `concurrency.six-first-extractions-same-atomic-root` | `emoon_legacy_v1.mjs`: cold/warm, 10 tamper variants, six concurrent first extractions | pass |
| `packed-v1.planned.zstd-frame-edge-matrix` | native `packed/compression` zstd interop/strictness tests plus v1 acceptance frame matrix (checksum absence positive control included) | partially covered; formatted-dictionary ID variant not generated |
| `packed-v1.planned.unicode-case-normalization-and-non-utf8-paths` | golden raw non-UTF-8 parse/path policy; Darwin APFS extraction of raw non-UTF-8 fails closed (documented, Linux unverified) | parser pass; Linux extraction unverified |
| `packed-v1.planned.manifest-path-and-size-limit-boundaries` | path 4096/4097 bytes, component 255/256, depth 128/129, manifest length 128 MiB exact/above, footer count 1,000,000/1,000,001 tests | pass native + wasm-gc (no million-entry allocation) |

## Still unverified / not promoted

- Linux execution, real Linux ELF, and real C++ v1 packer golden differential:
  not run (see `docs/emoon-pack-v1-compat.md` §6).
- >4 GiB offsets, million-entry full container, real ENOSPC/fsync/rename/crash
  v1 recovery, non-UTF-8 extraction on Linux, Developer ID signing: unverified.
- The existing 28 `existing-test` C++ assertions remain unexecuted on this host.

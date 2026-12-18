# emoon packed distribution baseline

> Historical Phase 0 source-only baseline, preserved as the v1 contract record.
> Implementation and verification status after Phases 1–9 is summarized in
> [`emoon-pack-final-report.md`](emoon-pack-final-report.md); statements below
> such as "macOS currently has no packed self-extractor link path" describe the
> Phase 0 tree, not the final state.

## 1. Scope and status

This is a source-only baseline for the Linux ELF64 Packed Format v1 implementation in `native/packed`. It is not a macOS port design, build report, or test report. No C++ build, test executable, packed binary, or runtime command was run on this macOS host while preparing it.

The current self-extractor link path is Linux-only. In `cmd/emoon/distribution.c`, the `__APPLE__` branch of `emoon_distribution_root` returns empty bytes; the comment says Darwin starts with `--app-dir` and the Linux ELF self-extractor is not linked. `scripts/build_macos_runtime.sh` also drops `./native/packed/build/libemoon_unpack.a`, `-lzstd`, and `-lcrypto` when translating the Linux link. Therefore macOS currently has no packed self-extractor link path.

`native/packed/FORMAT.md` is the authoritative format document. This baseline is grounded in `pack_format.cc`, `pack_builder.cc`, `emoon_unpack.cc`, `hash_util.cc`, `packer.cc`, `test_pack_format.cc`, the packed Makefile/README, `cmd/emoon/distribution.c`, and `docs/linux-packed-runtime.md`.

## 2. Packed v1 byte contract

### 2.1 Container and footer geometry

All integer fields are unsigned little-endian values. Byte strings are not NUL-terminated unless stated. The container layout is:

```text
runtime executable bytes (nonzero)
payload: concatenated zstd frames        payload_offset == runtime length
manifest: uncompressed binary data       manifest_offset == payload_offset + payload_length
footer: exactly 160 bytes                ends exactly at file_size
```

There is no cleartext packed header after the runtime. `validate_footer_geometry` requires `payload_offset != 0`; nonzero `manifest_length` at most 128 MiB; `manifest_offset == payload_offset + payload_length`; `manifest_offset + manifest_length + 160 == file_size`; and all extent arithmetic to fit in unsigned 64 bits. An empty distribution is valid: zero entries, zero payload bytes, and a 24-byte header-only manifest.

The 160-byte footer is:

| Offset | Size | Meaning |
| ---: | ---: | --- |
| 0 | 8 | ASCII magic `EMOONPCK` |
| 8 | 4 | format version, exactly `1` |
| 12 | 4 | footer length, exactly `160` |
| 16 | 8 | absolute payload offset |
| 24 | 8 | payload length |
| 32 | 8 | absolute manifest offset |
| 40 | 8 | manifest length |
| 48 | 32 | SHA-256 of compressed payload bytes |
| 80 | 32 | SHA-256 of complete manifest bytes |
| 112 | 8 | entry count, at most 1,000,000 |
| 120 | 8 | flags, exactly zero |
| 128 | 32 | SHA-256 of footer bytes 0 through 127 |

`decode_footer` rejects bad magic, a trailing-checksum mismatch, wrong version or length, nonzero flags, and excessive entry count. The checksum covers the first 128 footer bytes, including geometry and embedded hashes, but not the checksum field itself.

### 2.2 Manifest

The manifest starts with this 24-byte header:

| Offset | Size | Meaning |
| ---: | ---: | --- |
| 0 | 8 | ASCII magic `EMOONMF1` |
| 8 | 4 | format version, exactly `1` |
| 12 | 4 | flags, exactly zero |
| 16 | 8 | entry count, exactly equal to the footer count |

Each entry has a 64-byte fixed portion followed by exactly `path length` path bytes:

| Offset | Size | Meaning |
| ---: | ---: | --- |
| 0 | 4 | path length in bytes, 1 through 4096 |
| 4 | 4 | executable flag, exactly `0` or `1` |
| 8 | 8 | plaintext size |
| 16 | 8 | compressed offset relative to payload start |
| 24 | 8 | compressed length |
| 32 | 32 | SHA-256 of plaintext |
| 64 | variable | relative path bytes |

`decode_manifest` rejects short or oversized manifests, count mismatches, truncated entries or paths, trailing bytes, and non-boolean executable fields. Entries are strictly sorted in unsigned bytewise lexicographic path order (`path_less_bytewise`); duplicates and unsorted entries are invalid. `validate_manifest_entries` enforces the 1,000,000-entry maximum.

Paths are raw Linux relative path byte strings: nonempty, not absolute, not ending in `/`, no NULs, no empty components, and no `.` or `..` components. Components are at most 255 bytes and depth at most 128. There is no UTF-8 validation, Unicode normalization, or case-insensitive collision handling in `valid_relative_path` or the scanner.

Only regular files are representable. There are no symlink, hardlink, directory, device, socket, or FIFO entry types; empty directories and most permission bits are omitted. The executable flag records whether any execute bit existed when packing. Extraction writes private modes `0700` for executable files and `0600` for non-executable files.

### 2.3 Payload, zstd, and hashes

The payload contains one independent zstd frame per file in sorted manifest order. `compressed_offset` is payload-relative. Extents must be ordered, contiguous, non-overlapping, at least four bytes long, and exactly cover the payload. Even empty plaintext produces a nonempty zstd frame.

`compress_file` streams input in 64 KiB chunks, computes plaintext SHA-256 from that stream, enables the zstd frame checksum flag, and does not configure a dictionary. `decompress_entry` uses a fresh decompression context without a dictionary. The extractor does not independently parse frame-header dictionary/checksum fields; those rules are enforced by writer construction plus strict decode and hash validation, not by a separate frame-header audit.

Each extent must begin with regular zstd magic `28 b5 2f fd`, so a skippable frame is rejected. The frame must finish exactly at the end of the recorded extent: trailing bytes or a concatenated extra frame are invalid, as are truncation, zstd errors, no-progress decode, wrong plaintext size, or wrong plaintext hash.

OpenSSL EVP in `hash_util.cc` implements SHA-256. The four digest layers are: footer bytes 0-127 in the trailing footer checksum; compressed payload bytes in `payload_sha256`; complete manifest bytes in `manifest_sha256`; and per-file plaintext in each manifest entry. Extraction accumulates the compressed payload hash across the ordered extents, which exactly cover the payload. A warm cache hit still rehashes the executable's compressed payload range in `unpack_container`, so cache reuse cannot mask container damage. The packer likewise rehashes written payload and manifest ranges before publication.

## 3. CLI, runtime states, and packing behavior

### 3.1 `emoon-pack`

`packer.cc` implements `emoon-pack --runtime <file> --dir <distribution root> --out <file> [--level <zstd level>]`. The first three flags are required; `--level` defaults to 19 and is checked first by the CLI parser and then against zstd's supported range in `pack_distribution`.

Exit status is `0` for `--help`/`-h` or success, `2` for unknown/missing/invalid arguments, and `1` for packing failure with `emoon-pack: <error>` on stderr. Success prints `packed <files> files, <uncompressed> uncompressed bytes, payload <payload> bytes, output <output> bytes`.

### 3.2 Runtime states and bare-versus-corrupt handling

`emoon_unpack_self(char *root, size_t capacity)` returns `0` for a bare runtime, `-1` for invalid packed data/caller arguments/cache/filesystem failure, and `1` for success with a NUL-terminated absolute distribution root. Null output, zero capacity, or insufficient capacity returns `-1`; the path is never truncated. `EMOON_UNPACK_ROOT_CAPACITY` is 4096.

`load_container` opens `/proc/self/exe`, requires a regular file, and reads the final 160 bytes. Present footer magic followed by any checksum, version, geometry, manifest-hash, manifest-decode, or bounds failure means invalid, as does a truncated overlay. If magic is absent, bare is accepted only for the narrow ELF64 LSB shape assumed by the supported linker: ELF magic, 64-bit class, little-endian encoding, expected section-header size, nonzero section count, section table within the file, and EOF exactly after the section table. Otherwise the file is invalid rather than silently bare. As an implementation edge, a regular self file shorter than 160 bytes is classified absent before that ELF check.

On non-Apple systems `emoon_distribution_root` calls this API; result `0` becomes an empty distribution root and success must be absolute. On Apple it returns empty unconditionally because Darwin uses `--app-dir` and does not link the extractor.

### 3.3 Packing scan, links, aliases, and publication

`scan_distribution` recursively includes every regular file below the input root, including hidden files, licenses, and assets, with no special cases. Successful output ordering is deterministic because entries are sorted by the manifest's unsigned bytewise comparator.

Input symlinks are never stored as links. `open_resolved` uses Linux `openat2` with `RESOLVE_BENEATH` and `RESOLVE_NO_MAGICLINKS`; resolution may succeed only when it remains beneath the distribution root. Dangling, looping, or escaping links and unsupported non-regular objects are errors. Active `(device, inode)` tracking in `scan_directory` rejects directory-alias loops such as a link to an ancestor. Root and runtime paths are opened with `O_NOFOLLOW`, rejecting symlinks at their final components. The scanner validates output paths, enforces the entry limit, and checks duplicate output paths. Hardlinks have no special representation and are packed as separate regular-file content.

`docs/linux-packed-runtime.md` says to place output outside the input tree, but the C++ does not enforce that. Scanning occurs before temporary-output creation, so the new temporary file is not scanned, while a pre-existing output inside the input can be packed and then replaced. The only explicit output alias rejection is an existing output with the runtime's `(device, inode)`, which catches a hardlink or symlink resolving to the runtime.

Output is first written to sibling `.emoon-pack.<pid>.<random-hex>.tmp`, created with `O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC` and mode `0600`. Runtime, payload, manifest, and footer are written in order; payload and manifest are rehashed for verification. Failure before publication unlinks the temporary file. Before publication the mode becomes the runtime's low nine permission bits with owner read/execute forced on, without propagating setuid/setgid/sticky bits. The file is fsynced and closed, atomically renamed over the output path from the same directory, and the parent directory is fsynced.

## 4. Extraction cache and security behavior

`cache_base_from_environment` uses nonempty `XDG_CACHE_HOME`, otherwise `HOME` plus `/.cache`; if neither exists extraction fails. The base must normalize as absolute and contain no `.` or `..` components; repeated slashes collapse. `open_absolute_directory_no_symlinks` opens components with `openat` plus `O_NOFOLLOW` and creates missing components mode `0700`. The final cache root is `<cache-base>/emoon/packed-v1/<manifest-sha256-hex>/`.

The managed `emoon` and `packed-v1` directories must be current-user-owned directories with mode `0700`; `ensure_private_child_directory` repairs modes and replaces symlink/non-directory occupants where possible. The environment base is constrained for absolute/no-traversal/no-symlink opening, but the strict owner/mode policy applies to managed cache components and the final tree rather than making the entire base emoon-private.

For each key, `<key>.lock` is opened in `packed-v1` with `O_RDWR | O_CREAT | O_NOFOLLOW`, forced to mode `0600`, and serialized with `flock(..., LOCK_EX)`. The lock file is not part of the exact extracted tree.

`validate_existing_cache` accepts a final directory only when the complete expected tree shape is present with no extras; every directory is current-user-owned and exactly `0700`; every object is a regular file or directory, never a symlink or special object; every file is current-user-owned, link count one, exact plaintext size, exact mode `0700` or `0600`, and exact plaintext SHA-256. Cached files are reached by component-wise directory-relative opens in `open_existing_file_no_symlinks`, using `O_NOFOLLOW` for directories and final files. Even a fully valid cache is used only after the compressed payload hash matches.

New extraction uses sibling staging `.tmp-<manifest-sha256-hex>-<pid>-<random-hex>`, mode `0700`, and fsyncs its parent after creation. Directory components are opened and created relative to parent descriptors with `O_NOFOLLOW`, are forced private, and are owner-checked. Files are created with `O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC`, then `decompress_entry` sets exact mode after successful decode.

File data is fsynced through bounded `FsyncBatch` batches rather than keeping every file descriptor open; capacity starts at no more than 64 and shrinks under descriptor pressure. After compressed-payload hash verification, `fsync_staging_directories` recursively rejects symlink/non-regular objects and fsyncs directories child-first.

Publication is a same-parent `renameat` from staging to the final hash directory. If rename fails but a valid final directory appears, that raced valid cache is accepted. Successful rename disables staging cleanup and is followed by an fsync of the publish directory. Earlier failures leave no partial final directory because `StagingCleanup` recursively removes staging. A crash can leave stale staging; `cleanup_stale_staging` attempts same-key `.tmp-` cleanup while holding the lock, but failure of that cleanup attempt is not propagated. Disk-full/write errors follow the same no-partial-final path, while retries need enough space for a complete new staging tree.

## 5. Compatibility obligations and Linux-specific mechanisms

If a macOS implementation claims Packed Format v1 compatibility, these behaviors must be preserved even when the mechanism changes:

| Behavioral obligation | Linux mechanism here | macOS implication |
| --- | --- | --- |
| Read the actual executing image | `/proc/self/exe`, intentionally opened as a kernel magic link | Needs a Darwin executing-image open with clear symlink/race semantics; `/proc/self/exe` is absent. |
| Fail closed for damaged overlays and identify bare images | ELF64 LSB header and exact EOF section-table geometry | Needs a Mach-O-specific bare validation rule with the same no-fallback behavior. |
| Confine packing traversal while dereferencing in-root links | `openat2` with `RESOLVE_BENEATH` plus `RESOLVE_NO_MAGICLINKS` | Needs a race-resistant root-confinement equivalent; final-component `O_NOFOLLOW` alone is not equivalent for intermediate symlinks. |
| Reject dangling/escaping/looping/duplicate/special inputs | `openat2` errors plus active directory inode tracking | Equivalent rejection and loop/alias detection must be implemented. |
| Preserve byte-identical format, ordering, limits, extents, and hashes | `pack_format.cc`, zstd, OpenSSL EVP SHA-256 | Alternative crypto/zstd bindings must produce identical bytes and equivalent strictness. |
| Preserve 64-bit offset arithmetic and large-file behavior | `_FILE_OFFSET_BITS=64`, `off_t`, `pread` | Must reject arithmetic beyond the platform offset type and avoid truncation. |
| Symlink-safe exact cache operations | `openat`, `mkdirat`, `fstatat`, `renameat`, `unlinkat`, `AT_SYMLINK_NOFOLLOW`, `O_NOFOLLOW`, `O_DIRECTORY` | Availability and semantics need Darwin verification; no-symlink and exact-tree behavior remain required. |
| Serialize same-key extraction | lock file and `flock` | A Darwin lock must serialize all cooperating extractors. |
| Atomic publication and crash recovery | same-directory `renameat`, fsyncs, staging cleanup | No partial final tree may become visible. |
| Stable runtime API contract | return states `0`, `-1`, `1`; capacity failure without truncation | Callers should remain source-compatible. |

Linux-only assumptions are explicit in `native/packed/Makefile` and `pack_builder.cc`: `_GNU_SOURCE`, `_FILE_OFFSET_BITS=64`, Linux `openat2` headers or fallback constants, direct `syscall(SYS_openat2)`, zstd 1.4+ development files, OpenSSL libcrypto, and Linux 5.6+ for packing. The standalone tools are C++20. The full Linux runtime additionally uses the MoonBit/Rust/libnode/X11 build described in `docs/linux-packed-runtime.md`; those application dependencies are not part of the packed byte format. Whether macOS must keep the Linux cache-base paths exactly or may use a Darwin-native base while retaining `emoon/packed-v1/<hash>` is not settled by the reviewed source.

## 6. Coverage matrix and uncovered gaps

`make test` builds `emoon-pack`, `test_runtime`, and `test_pack_format`; the latter is `native/packed/test_pack_format.cc`. Names below are exact harness assertion strings or test functions. This matrix is not a claim that they ran here.

| Invariant group | Named coverage | Uncovered gaps supported by the source/tests |
| --- | --- | --- |
| Manifest paths, order, duplicates, extents | `valid sorted manifest is accepted`; `manifest traversal path is rejected`; `duplicate manifest paths are rejected`; `unsorted manifest entries are rejected`; `non-contiguous or corrupt compressed bounds are rejected` | No boundary cases for 4096-byte paths, 255-byte components, depth 128, 1,000,000 entries, or 128 MiB manifests; no Unicode-normalization or case-collision cases. |
| Manifest/footer encoding and checksum | `manifest encode/decode round trip`; `non-regular/non-boolean entry type bits are rejected`; `footer encode/decode round trip`; `corrupt footer checksum is rejected` | Sparse negative coverage for individual geometry fields, versions, flags, trailing manifest bytes, count mismatch, and oversized counts. |
| Bare, corrupt, and truncated containers | `unpacked runtime reports payload absent`; `corrupt footer is rejected as invalid`; `damaged magic cannot fall back to plain startup`; `truncated footer is invalid even on warm startup` | Only the harness linker output is the bare ELF sample; nonstandard ELF layouts and sub-160-byte files are not exercised. |
| Payload corruption and warm-cache revalidation | `packed footer and payload bounds can be decoded`; `corrupt zstd payload is rejected as invalid`; `warm cache does not mask a damaged payload` | No targeted dictionary, skippable-frame, concatenated-frame, missing-checksum, or varied truncation mutations. |
| Scanning, licenses/assets, in-root symlinks | `packer accepts valid distribution and in-root symlinks`; `license file is included and extracted`; `asset file is included and extracted`; `in-root file symlink is dereferenced`; `in-root directory symlink is dereferenced recursively`; `extracted dereferenced link is a regular file, not a symlink` | No FIFO/socket/device, hardlink-alias, mutable-tree race, output-inside-input, output-runtime alias, or symlinked root/runtime argument test. |
| Bad input links | `test_packer_rejects_bad_links`: `packer rejects a symlink escaping the distribution root`; `packer rejects a dangling symlink`; `packer rejects a symbolic link loop`; `packer rejects a directory traversal loop` | Covered examples are small and deterministic; adversarial races are absent. |
| Extraction content, modes, privacy, empty inputs | `first extraction succeeds`; `distribution root is inside the private XDG cache`; `empty regular file is preserved`; `executable bit is preserved in private mode`; `cached distribution root is private`; `packer accepts an empty distribution`; `empty distribution extracts successfully` | Empty directories are unrepresented by design; no broad wrong-owner/mode/nlink/missing/extra-object cache matrix. |
| Cache reuse and symlink tampering | `verified existing cache is reused atomically`; `planted cache symlink is never followed and cache is rebuilt` | No negative tests for relative/traversing cache environment paths, missing HOME/XDG variables, symlinked base components, or overlong returned roots. |
| Concurrency and publication | `test_concurrent_execution`: `six concurrent first extractions all succeed`; `concurrent extractions publish the same atomic cache root` | A six-child smoke test, not a stress proof; non-cooperating external writers are not simulated. |
| Interrupted writes and restart | `disk-full style write failure does not publish a partial root`; `restart after interrupted disk-full extraction verifies and publishes a complete root` | Disk full is only simulated with `RLIMIT_FSIZE` in `run_process` and ignored `SIGXFSZ` in `test_runtime`; real ENOSPC, quota, fsync/rename failure, and crash timing are untested. |
| CLI integration and large offsets | `pack_distribution` invokes the CLI with `--level 3`; `packed output is executable` | No direct tests for usage errors, exit code 2, invalid levels, repeated flags, exact summary text, >4 GiB files/payloads/offsets, `off_t` boundaries, or huge sparse files. |

## 7. Linux verification commands, not run here

For a later Linux x86-64 host with C++20, zstd 1.4+ development files, OpenSSL libcrypto development files, and `openat2` support:

```sh
cd /path/to/emoon
OUT_DIR="$(mktemp -d)/packed-build"
make -C native/packed OUT="$OUT_DIR" all
make -C native/packed OUT="$OUT_DIR" test
```

For the full Linux runtime build and dependency inspection described in `docs/linux-packed-runtime.md`:

```sh
cd /path/to/emoon
RUNTIME_BUILD="$(mktemp -d)/runtime"
bash scripts/build_linux_runtime.sh "$RUNTIME_BUILD"
EMOON="$RUNTIME_BUILD/moon/native/release/build/cmd/emoon/emoon.exe"
ldd "$EMOON"
readelf -V "$EMOON"
```

On a suitably configured Linux x86-64 machine with the documented X11, Landlock, Python, and windowing prerequisites:

```sh
cd /path/to/emoon
node tests/acceptance/app_dir_minimal.mjs "$EMOON" --keys --wm-close --packed --landlock
```

## 8. Unresolved questions for the macOS phase

1. What Darwin mechanism replaces `/proc/self/exe` while preserving executing-image identity and fail-closed overlay detection?
2. What Mach-O bare-runtime geometry should be accepted in place of the ELF64 section-table rule?
3. What traversal design can match `openat2(RESOLVE_BENEATH)` for symlink-heavy input trees?
4. Should output-inside-input remain documentation-only or become an explicit packer error?
5. Should macOS keep the Linux cache-base contract exactly or use a Darwin-specific base under the same `emoon/packed-v1/<hash>` shape?
6. How should APFS case-insensitivity and Unicode normalization handle distinct raw byte paths that collide on Darwin filesystems?
7. Should extraction explicitly audit zstd frame headers for dictionary IDs and checksum presence rather than relying on writer construction, strict decode, and SHA-256 validation?

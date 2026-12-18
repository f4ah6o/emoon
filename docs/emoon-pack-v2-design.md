# emoon packed v2 design

Status: design implemented in `packed/**` and verified on macOS arm64 as recorded in `docs/macos-arm64-packed.md` and `docs/emoon-pack-v1-compat.md`. The native `Codec::Zstd` backend is now implemented behind `packed/zstd` (libzstd C FFI, fail-closed wasm-gc fallback); legacy v1 read compatibility and cache are documented in `docs/emoon-pack-v1-compat.md`. Linux differential execution remains unverified.

## Scope

- v2 is a self-contained little-endian image: stored payload bytes, an uncompressed binary manifest, and a fixed-size footer. It is separate from the runtime executable format and may be carried by ELF or Mach-O.
- v1 is legacy read-only. The new writer emits only v2.
- All multi-byte integers are unsigned little-endian. All hashes are SHA-256. There is no alignment or padding inside the image.

## v2 image layout

Layout is exactly `[payload][manifest][footer]`; the portable image ends with the footer. ELF places that image end at physical EOF, while Mach-O places the exact image at the end of `__EMOON,__packed`.

- `payload` is the concatenation of stored chunk bytes, with no overlap, gaps, or reordering.
- `manifest` starts immediately after payload and is uncompressed.
- `footer` starts immediately after manifest and is exactly 256 bytes.
- `payload_sha256` covers the exact stored payload bytes, not plaintext.
- `manifest_sha256` covers the exact manifest bytes.
- `footer_sha256` covers footer bytes `[0,216)`; it indirectly covers payload and manifest through their hashes.

### Fixed footer fields

| Offset | Size | Field | Required value / meaning |
|---:|---:|---|---|
| 0 | 8 | `magic_start` | ASCII `EMOONPK2` |
| 8 | 2 | `footer_len` | `256` |
| 10 | 2 | `format_version` | `2` |
| 12 | 4 | `flags` | `0`; all bits reserved |
| 16 | 8 | `payload_offset` | `0` |
| 24 | 8 | `payload_size` | exact payload byte length |
| 32 | 8 | `manifest_offset` | `payload_offset + payload_size` |
| 40 | 8 | `manifest_size` | exact manifest byte length |
| 48 | 8 | `entry_count` | number of manifest entries |
| 56 | 8 | `chunk_count` | number of global chunk records |
| 64 | 8 | `image_size` | exact total image size including footer |
| 72 | 32 | `payload_sha256` | SHA-256 of stored payload bytes |
| 104 | 32 | `manifest_sha256` | SHA-256 of manifest bytes |
| 136 | 80 | `reserved` | all zero |
| 216 | 32 | `footer_sha256` | SHA-256 of footer bytes `[0,216)` |
| 248 | 8 | `magic_end` | ASCII `2KPNOOME` |

Readers reject bad magic, version, flags, `footer_len`, reserved bytes, integer overflow, inconsistent offsets/sizes, bounds violations, trailing bytes, hash mismatches, or a footer not ending at EOF.

## Manifest encoding

The manifest has a fixed 32-byte header, then all entry records in order, then all global chunk records in order, with no padding or trailing bytes.

- Header fields, in order: `magic[8]="EMANIF02"`, `u16 manifest_version=2`, `u16 header_len=32`, `u32 flags=0`, `u64 entry_count`, `u64 chunk_count`.
- Manifest counts must equal footer counts. Proposed implementation limits are `manifest_size <= 268435456` bytes, `entry_count <= 1000000`, and `chunk_count <= 1048576`.
- Entry fields, in order: `u32 path_len`, `u8[path_len] path_utf8`, `u8 type`, `u8 entry_flags`, `u16 reserved=0`, `u64 plaintext_size`, `u8[32] plaintext_sha256`, `u64 first_chunk`, `u64 chunk_count`.
- `type=1` means regular file and is the only valid type. `entry_flags` bit 0 means executable; all other bits must be zero.
- Empty files have `plaintext_size=0`, `first_chunk=0`, `chunk_count=0`, and `plaintext_sha256=SHA256(empty)`.
- Nonempty files are split sequentially into nonzero chunks of at most 4 MiB (`4194304` bytes) plaintext. The writer uses 4 MiB chunks except for the final chunk of each file.
- Global chunk fields, in order: `u8 codec`, `u8 codec_flags=0`, `u16 reserved=0`, `u64 stored_offset`, `u64 stored_length`, `u32 plaintext_length`, `u32 reserved2=0`, `u8[32] plaintext_sha256`, `u8[32] stored_sha256`.
- Valid codecs are `store=1`, `deflate=2`, and `zstd=3`. `stored_length` must be nonzero and at most 8 MiB (`8388608` bytes); `plaintext_length` must be nonzero and at most 4 MiB.

### Paths, normalization, and ordering

- Paths are strict UTF-8 relative paths using `/` separators, sorted bytewise by their encoded bytes. Duplicate and unsorted paths are rejected.
- Every path must be in Unicode normalization form NFC; a non-NFC spelling is invalid even when the host filesystem accepts it.
- The portable canonical caseless key is `NFC(full_unicode_casefold(NFC(path_utf8)))`, using locale-independent Unicode full case folding. No two entries may have equal caseless keys.
- Collision examples: NFC `é` versus NFD `e`+U+0301 is rejected because the NFD spelling is noncanonical; `Readme` and `readme` collide caselessly. Linux byte-distinct names may therefore be rejected by the v2 design, while v1 remains legacy read-only.
- The NFC check and caseless key require a reviewed Unicode normalization/case-folding implementation or tightly scoped platform Unicode FFI with test vectors and a pinned Unicode version. If that dependency is unavailable, the v2 writer/extractor must fail closed rather than skip either check.
- A path is 1–4096 bytes, has 1–128 components, and each component is 1–255 bytes.
- Reject absolute paths, empty components, `.` or `..` components, NUL, ASCII control characters, backslash, and trailing slash.
- Reject component-wise directory/file conflicts: because intermediate components are implied directories and all entries are regular files, path `p` may not be a `/`-separated proper directory prefix of path `q` (`a` conflicts with `a/b`). Plain string prefixes are fine: `a` and `ab` are both allowed.
- The builder emits regular files only; symlinks are dereferenced only when their resolved target stays inside the input root and are never represented as symlink entries.
- Nonempty entries' chunk ranges must partition `[0,chunk_count)` exactly once, in ascending entry order without overlap or gaps. `first_chunk + chunk_count` must not overflow.
- Chunk records must be ordered by `stored_offset`, start at zero, be contiguous, and end exactly at `payload_size`.
- Every chunk's plaintext length sum must match its owning entry size. Footer, manifest, and payload SHA-256 verification completes before first use, publication, or warm-cache trust; each chunk's stored hash is verified before decoding and its plaintext hash before acceptance. Per-entry plaintext hashes are verified during extraction.

## Codecs and streaming

- `store=1`: stored bytes are plaintext bytes; `stored_length == plaintext_length` and the two hashes must match.
- `deflate=2`: one independent raw DEFLATE stream per chunk as defined by RFC 1951, with no zlib or gzip wrapper, no concatenated stream, and no trailing bytes after the final block. This is the default codec.
- The writer emits deflate only when the compressed bytes are strictly smaller than plaintext; otherwise it emits store for that chunk.
- `zstd=3`: optional; one independent standard zstd frame per chunk, no dictionary, no concatenated frames, and the frame content size must match `plaintext_length`.
- Implementations stream at most one plaintext chunk (≤4 MiB) at a time plus bounded input/output codec buffers. They must never require a whole file, whole payload, or whole image in memory.
- Use `moonbitlang/x/crypto` for SHA-256 and `moonbitlang/core/compress/flate` for DEFLATE. zstd, when enabled, is a thin C backend. Do not use OpenSSL.
- Decompression rejects unknown codecs, output larger than the declared plaintext length, truncated streams, trailing compressed bytes, and total expanded output above the extractor limit. Proposed default expansion cap is 64 GiB unless explicitly overridden.

## Builder and CLI

CLI: `emoon-pack --runtime F --dir D --out O [--compression store|deflate|zstd] [--level N]`.

- Exit status: `0` for success or help, `2` for usage/argument errors, and `1` for packing, validation, or I/O failure.
- Default compression is deflate. Proposed levels are deflate 0–9 and zstd 1–19; store ignores level. Invalid levels are rejected before scanning. Legacy zstd-specific `--level` semantics may be mapped only when `--compression zstd` is explicitly supplied and applicable; otherwise they are rejected rather than silently reinterpreted.
- Scan `D` recursively and deterministically, including hidden files. Traversal order is irrelevant except for correctness; emitted entries are sorted bytewise by relative UTF-8 path.
- Reject a symlinked input root or runtime. Dereference only symlinks whose resolved targets remain inside the input root; reject dangling links, loops, depth overflow, and escapes.
- Reject output inside the input tree and reject output paths that alias the runtime by canonical path, device/inode, or hard-link identity.
- Linux path resolution uses `openat2` with `RESOLVE_BENEATH | RESOLVE_NO_MAGICLINKS` where available.
- Darwin uses component-wise `openat`/`dirfd` with `O_NOFOLLOW`, plus `readlinkat`, root-containment checks, a maximum symlink depth of 40, and inode-loop detection.
- Create a temporary sibling of `O` with `O_EXCL | O_NOFOLLOW`, private permissions, streaming writes, and hash verification while packing. A suggested name is `.<out>.tmp-<pid>-<random128>`.
- Preserve runtime low mode bits (`runtime_mode & 0777`) and always add owner read and execute (`0500`). Do not copy extended attributes or ownership as a requirement.
- Fsync the completed output file, atomically rename it over `O`, fsync the parent directory, and unlink the temporary file on every failure path.

## Executable probe and carriers

Probe result values are exactly `bare=0`, `invalid=-1`, and `valid=1`; `valid` means a valid packed executable. A corrupt packed executable must never degrade to bare.

- ELF carrier: append the entire v2 image after the runtime ELF; the footer is at physical EOF. The image start is `file_size - image_size` and must equal the approved ELF logical EOF.
- Bare ELF is accepted only for strictly parsed, approved ELF64 little-endian runtime geometry whose section/program header extents end exactly at physical EOF. Unexplained trailing bytes make the result invalid rather than bare.
- ELF logical EOF is computed from in-bounds ELF header, program-header table, section-header table, segment, and section extents; malformed or unsupported ELF is invalid.
- Mach-O carrier: store the exact image bytes in section `__EMOON,__packed`, created with linker `-sectcreate`; read the image only from that Mach-O section. Never use tail appending for Mach-O.
- Mach-O probing first structurally parses and validates a supported thin little-endian arm64 Mach-O: header magic, CPU type/subtype, file type, `ncmds`, `sizeofcmds`, load-command boundaries, segment/section bounds, and file size must be consistent, in-bounds, and non-truncated. Malformed or unsupported images are `invalid=-1`, never bare.
- Only a structurally valid supported Mach-O without `__EMOON,__packed` is bare. A present section must be unique and in-bounds, its exact size must equal the embedded v2 `image_size`, and it must contain exactly one padding-free v2 image whose footer ends at the section end; duplicates, padding, truncation, or malformed contents are invalid.
- Keep the existing `--app-dir` behavior for application-bundle output.

## Required verification order

- Footer and manifest bytes may initially be parsed only as untrusted metadata. Before first use, publication, or trust in a warm cache, verification of `footer_sha256`, `manifest_sha256`, and global `payload_sha256` must complete successfully.
- For each chunk, verify `stored_sha256` over the stored bytes before decoding; decode with bounded buffers, then verify plaintext length and `plaintext_sha256` before accepting or writing that plaintext.
- Any hash, size, codec, or structural mismatch deletes the staged tree and never publishes it.
- Warm-cache reuse also rehashes the carrier payload and compares it with the footer payload hash, so damaged packed data is never masked by apparently valid cache contents.

## Extraction cache

- Cache key is the lowercase hex encoding of `manifest_sha256`.
- Linux default base: `$XDG_CACHE_HOME/emoon/packed-v2/<key>/` when `XDG_CACHE_HOME` is valid, otherwise `$HOME/.cache/emoon/packed-v2/<key>/`.
- macOS default base: `$HOME/Library/Caches/emoon/packed-v2/<key>/`; a valid `XDG_CACHE_HOME` overrides the platform default on either OS.
- Reject relative base paths and bases containing traversal components. Open cache directories through dirfds with `O_NOFOLLOW`; never follow symlinks in any cache component or entry.
- Cache directories are mode `0700`. Extracted regular files are `0600`, or `0700` when the manifest executable bit is set. Use `fstat`/`fstatat` to verify owner and exact mode of created or existing managed directories and files before relying on them.
- Open the per-key sibling lock with `openat` using `O_CREAT|O_RDWR|O_NOFOLLOW|O_CLOEXEC` and mode `0600`. Before `flock`, `fstat` must show a regular file owned by the current effective UID with `nlink=1`; then apply `fchmod(fd,0600)`. A symlink, nonregular file, wrong owner, or hard-linked lock is rejected, never unlinked.
- Descriptor use may simply close each file after fsync or use bounded batching; it must not scale open descriptor count with tree size.
- Under the held lock, remove only stale names matching the exact `.tmp-<key>-<pid>-<random128>` grammar for the same key, without following symlinks. Nonmatching names are never touched. If stale removal fails, abort that extraction attempt and do not publish.
- Staging is a sibling directory named `.tmp-<key>-<pid>-<random128>`, created with `mkdirat` mode `0700`. Create files with `openat` using `O_EXCL | O_NOFOLLOW`.
- Fsync every file and directory involved in extraction. Publish with `renameat` only after the complete tree has been written, closed, verified, and fsynced.
- If another process races publication, accept the raced final directory only after full validation; otherwise treat it as invalid. Clean up staging on failure. Disk-full or interruption must never publish a partial final directory.
- Warm-cache reuse validates current owner, exact tree membership, file types, modes, regular-file hard-link count `nlink=1`, sizes, and SHA-256 of every extracted file, in addition to the carrier payload verification above.
- Cache validation rejects extra files, missing files, symlinks, hard links, wrong owner/mode/type/size/hash, and nested mount or device anomalies where detectable.

## Mach-O relink build

- During the original runtime build, save all object files, static libraries, link inputs, framework flags, linker flags, and SDK/toolchain identifiers needed to reproduce the link.
- To pack, relink `emoon` with `-sectcreate __EMOON __packed <image>` so the section contains exactly the image bytes and no other bytes.
- After relinking, run ad-hoc signing: `codesign --force --sign -`; then verify strictly, including Mach-O structure and section bounds.
- Probe result on M2 / macOS 27.3: a 1 GiB payload linked in 3.62 s with 1.60 GB RSS; re-signing took 4.84 s. That synthetic probe is not a full emoon relink; Phase 6 minimal real emoon results are below.
- Phase 6 now implements the saved relink plan, `--image-only` packer mode, relink CLI, ad-hoc signing/strict verification, and runtime self-extraction for the minimal arm64 fixture. See `docs/macos-arm64-packed.md`; DeepSeek Harness-scale relinks and Developer ID signing remain unverified.

## MoonBit implementation layout and phases

- CLI package: `cmd/emoon_pack`.
- Library packages: `packed/format`, `packed/compression`, `packed/executable`, `packed/builder`, `packed/extractor`, and `packed/platform`.
- Keep parsing, validation, path policy, compression orchestration, hashing, and cache logic in pure MoonBit. Use thin C FFI only for dirfd/openat operations, flock, fsync, renameat, platform resolver gaps, tightly scoped Unicode operations if chosen, and optional zstd.
- Support ELF and Mach-O carriers now; design format isolation so a PE carrier can be added later without changing the image format.
- Phase 1: binary format, validation, and golden vectors.
- Phase 2: streaming codecs and hash pipeline.
- Phase 3: builder CLI and deterministic filesystem scan.
- Phase 4: secure extractor and cache.
- Phase 5: Linux and v1 differential testing; Linux results are unverified in this macOS-only environment.
- Phase 6: Mach-O relink, strict signing verification, and minimal application integration.
- Phase 7: DSH single-file integration.
- Phase 8: isolated mock UI integration.
- Phase 9: corruption, >4 GiB, symlink, invalid-path, Unicode/APFS collision, concurrency, interruption, disk-full, cache, signature, Linux regression, performance, and documentation tests.

## Open risks

- Unicode implementation choice and version pinning remain open: reviewed pure-MoonBit normalization/case folding versus tightly scoped platform Unicode FFI, both requiring test vectors.
- Exact ELF logical-EOF behavior may vary across linker, strip, and object-layout combinations.
- zstd availability, deterministic output, memory use, and the acceptable C backend boundary are not yet proven.
- Minimal real emoon Mach-O relink, signing, and runtime extraction are verified in `docs/macos-arm64-packed.md`; DeepSeek Harness-scale payload size/performance and Developer ID signing remain unverified.
- Linux `openat2` behavior, v1 compatibility, and regression results cannot be confirmed from this macOS workspace.
- Multi-user or shared-home cache ownership semantics may require stricter policy or explicit disablement.

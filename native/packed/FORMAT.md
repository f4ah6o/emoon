# emoon packed distribution format v1

This document is the authoritative description of the self-contained Linux packed
distribution format implemented in this directory.

## Container layout

All integer fields are unsigned little-endian values. Byte strings are not NUL
terminated unless explicitly stated.

```text
+-------------------------------+
| runtime executable bytes      |  arbitrary length, nonzero
+-------------------------------+  payload_offset == runtime length
| payload                       |  concatenated zstd frames
+-------------------------------+  manifest_offset == payload_offset + payload_length
| manifest                      |
+-------------------------------+  file_size - 160
| fixed-size footer, 160 bytes  |
+-------------------------------+
```

There is no cleartext header after the runtime. A runtime locates the payload by
reading the fixed-size footer at the exact end of `/proc/self/exe`. If the footer
magic is absent, only a bare ELF64 LSB image ending at its section table is
accepted as unpacked. If the magic is present but
any checksum, version, bound, or content validation fails, extraction reports
“invalid”.

## Payload

The payload is the concatenation of one independent zstd frame per file. Frames
are written in exactly the same order as the sorted manifest entries. Each frame
is generated with the zstd frame checksum enabled. No frame contains a dictionary,
skippable frame, or concatenated extra frame as part of the format. Each extent
must begin with the regular zstd frame magic bytes `28 b5 2f fd`.

For each entry, `compressed_offset` is relative to the start of the payload, not
to the start of the executable. Compressed extents must be ordered, contiguous,
non-overlapping, at least four bytes long, and must exactly cover the payload.
Even an empty plaintext file has a nonzero compressed length because it is still
encoded as one zstd frame.

`payload_sha256` in the footer is the SHA-256 of the compressed payload byte
range exactly as stored in the executable. Each manifest entry additionally
contains the SHA-256 of that file's decompressed plaintext.

## Manifest

The manifest is uncompressed binary data. It starts with this 24-byte header:

| Offset | Size | Meaning |
| ---: | ---: | --- |
| 0 | 8 | ASCII magic `EMOONMF1` |
| 8 | 4 | format version, must be `1` |
| 12 | 4 | flags, must be zero |
| 16 | 8 | entry count; must equal the footer entry count |

Each entry has a 64-byte fixed portion followed by the relative path bytes:

| Offset | Size | Meaning |
| ---: | ---: | --- |
| 0 | 4 | path length in bytes, 1–4096 |
| 4 | 4 | executable flag; exactly `0` or `1` |
| 8 | 8 | plaintext size in bytes |
| 16 | 8 | compressed offset relative to payload start |
| 24 | 8 | compressed length in bytes |
| 32 | 32 | SHA-256 of plaintext |
| 64 | path length | relative path bytes |

Manifest entries are sorted strictly in unsigned bytewise lexicographic order by
relative path. Duplicate paths are invalid. The maximum entry count is 1,000,000
and the maximum manifest length is 128 MiB.

Paths are Linux relative paths. They must not be empty or absolute, must not end
in `/`, and must not contain NUL, empty components, `.` components, or `..`
components. A component is at most 255 bytes and a path is at most 128 components
deep. The format represents regular files only; it has no symlink, device, socket,
fifo, or hardlink entry type. The executable flag records whether any execute bit
was present when packing. Extraction writes private modes `0700` for executable
files and `0600` for non-executable files. Other mode bits and empty directories
are not represented.

`manifest_sha256` in the footer is the SHA-256 of the complete manifest byte
range.

## Footer

The footer is exactly 160 bytes:

| Offset | Size | Meaning |
| ---: | ---: | --- |
| 0 | 8 | ASCII magic `EMOONPCK` |
| 8 | 4 | format version, must be `1` |
| 12 | 4 | footer length, must be `160` |
| 16 | 8 | absolute payload offset |
| 24 | 8 | payload length |
| 32 | 8 | absolute manifest offset |
| 40 | 8 | manifest length |
| 48 | 32 | SHA-256 of compressed payload bytes |
| 80 | 32 | SHA-256 of manifest bytes |
| 112 | 8 | entry count |
| 120 | 8 | flags, must be zero |
| 128 | 32 | SHA-256 of footer bytes 0–127 |

Footer geometry is strict:

- `payload_offset` must be nonzero.
- `manifest_offset == payload_offset + payload_length`.
- `manifest_offset + manifest_length + 160 == file_size`.
- all offset arithmetic must fit in unsigned 64 bits.
- `manifest_length` must be nonzero and at most 128 MiB.

Any overlay without a valid final footer is rejected, including truncated containers.

## Packing rules

`emoon-pack` recursively includes every regular file below the distribution root,
including hidden files, assets, license files, and other files without special
cases. File contents are read once in streaming chunks; plaintext SHA-256 and
zstd compression are both computed from that stream.

Symbolic links in the input are never stored as links. A link is dereferenced only
when the complete resolution remains beneath the distribution root. Dangling
links, loops, links escaping the root, unsupported file types, and output path
duplicates are packing errors. Linux `openat2(RESOLVE_BENEATH |
RESOLVE_NO_MAGICLINKS)` is used for resolution, and active directory inode
tracking catches aliasing loops such as a directory link to an ancestor. The
runtime and distribution root path arguments themselves must not be symlinks.

The output executable is written to a temporary file in the destination
directory, its payload and manifest are re-hashed for verification, it is fsynced,
and it is then atomically renamed over the requested output path. The temporary
file is removed on failure. Output permission bits are copied from the runtime's
low nine mode bits, with owner read and execute always enabled and no setuid or
setgid bits propagated.

## Extraction rules

`emoon_unpack_self(char *root, size_t capacity)` opens `/proc/self/exe`. Return
values are:

- `0`: bare runtime with no appended data.
- `-1`: the packed data, caller arguments, cache, or filesystem operation is
  invalid or failed.
- `1`: success and `root` is a NUL-terminated absolute distribution-root path.

If `capacity` is too small, the function fails instead of truncating the path.
Callers should use `EMOON_UNPACK_ROOT_CAPACITY` bytes.

The extraction cache is:

```text
$XDG_CACHE_HOME/emoon/packed-v1/<manifest-sha256-hex>/
```

or, when `XDG_CACHE_HOME` is unset:

```text
$HOME/.cache/emoon/packed-v1/<manifest-sha256-hex>/
```

Managed cache directories are mode `0700`; cached files are mode `0600` or
`0700`. A per-key lock file serializes concurrent extraction. An existing final
directory is used only after the complete tree shape and every file's size, mode,
owner, link count, and plaintext SHA-256 have been verified. Any symlink or
non-regular object in the managed tree is invalid.

A new extraction is written to a `.tmp-<hash>-<pid>-<random>` sibling directory.
Files are created with `O_EXCL|O_NOFOLLOW`; directory components are opened with
`O_NOFOLLOW`. Every plaintext hash and the complete compressed payload hash must
match before publication. Files and directories are fsynced, and the staging
directory is atomically renamed to the final hash directory. Failure—including
disk-full failures—leaves no partial final directory. Stale staging directories
for the same hash are removed while the per-hash lock is held, so a later start
can complete after an interrupted extraction.

Cache operations deliberately do not follow symlinks. `/proc/self/exe` is the
only symlink-like object opened by the runtime, and it is a kernel-provided magic
link required by the extraction contract. Cache paths supplied through the
environment must be absolute and must not contain `.` or `..` components; their
directory components are opened without following symlinks.

# Vendored zstd public headers

These files are the unmodified public C headers and license of Zstandard
1.5.7 as shipped in the macOS arm64 Node 24.22.3 source tree
(`deps/zstd/lib/zstd.h`, `deps/zstd/lib/zstd_errors.h`, `deps/zstd/LICENSE`).
Zstandard is dual-licensed under BSD-style terms or GPLv2; this project uses
the BSD-style option (see `LICENSE`).

Only the headers are vendored. The arm64 static library is **not** copied into
this repository: `scripts/stage_moonbit_zstd.sh` links
`libzstd.a` from the already-staged `EMOON_LIBNODE_DIR/lib` directory into the
ignored `_build/zstd-stage/lib` directory at build time.

Recorded hashes (SHA-256) of the upstream inputs:

- `zstd.h`: `9b4bc8245565c98ccfc61c07749928b57e7c0f6fddb0530c4f6aa1971893d88b`
- `zstd_errors.h`: `66a8c3f71d12ea6e797e4f622f31f3f8f81c41b36f48cad4f5de7d8bfb6aac0a`
- `LICENSE`: `7055266497633c9025b777c78eb7235af13922117480ed5c674677adc381c9d8`
- `deps/zstd/lib` version: 1.5.7 (`ZSTD_VERSION_NUMBER == 10507`)

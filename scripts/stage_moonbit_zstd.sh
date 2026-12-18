#!/usr/bin/env bash
# Stage the arm64 static libzstd from the already-staged Node 24 libnode
# directory into the ignored MoonBit build tree so `moon build/test` can link
# packed/zstd without hardcoding a host path in any product file.
#
# Usage:
#   EMOON_LIBNODE_DIR=/path/to/darwin-node24-stage bash scripts/stage_moonbit_zstd.sh
#   bash scripts/stage_moonbit_zstd.sh   # reuse a valid _build/zstd-stage link
#
# Idempotent: repeating it with the same staged directory keeps the same
# symlink. The macOS runtime/DSH build scripts invoke it automatically before
# MoonBit builds; direct `moon build/test` users still run it once themselves.
set -euo pipefail
cd "$(dirname "$0")/.."
stage=${EMOON_LIBNODE_DIR:-}
dest="_build/zstd-stage/lib"
link="$dest/libzstd.a"
if [ -n "$stage" ]; then
  if [ ! -d "$stage" ]; then
    echo "EMOON_LIBNODE_DIR is not a directory: $stage" >&2
    exit 2
  fi
  stage="$(cd "$stage" && pwd -P)"
  archive="$stage/lib/libzstd.a"
  if [ ! -f "$archive" ]; then
    echo "Missing static zstd archive: $archive (set EMOON_LIBNODE_DIR to a staged Darwin arm64 libnode with lib/libzstd.a)" >&2
    exit 2
  fi
  /usr/bin/lipo "$archive" -verify_arch arm64
  mkdir -p "$dest"
  ln -sfn "$archive" "$link"
  /usr/bin/lipo "$link" -verify_arch arm64
  echo "staged $link -> $archive"
elif [ -f "$link" ]; then
  if ! /usr/bin/lipo "$link" -verify_arch arm64 >/dev/null 2>&1; then
    echo "Existing zstd staging link is not a valid arm64 static archive: $link (re-run with EMOON_LIBNODE_DIR set)" >&2
    exit 2
  fi
  echo "using existing zstd staging link: $link"
else
  echo "No zstd staging available: set EMOON_LIBNODE_DIR to the staged Darwin arm64 libnode directory (with lib/libzstd.a) or run scripts/stage_moonbit_zstd.sh once; missing $link" >&2
  exit 2
fi

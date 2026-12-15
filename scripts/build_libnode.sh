#!/usr/bin/env bash
# Reproducible static libnode builder pinned to Electron 44.11.5's exact Node.js version (24.22.3).
set -euo pipefail

NODE_VERSION="${NODE_VERSION:-24.22.3}"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="${OUT_DIR:-$ROOT_DIR/third_party/libnode-v${NODE_VERSION}-linux-x64}"
BUILD_DIR="${BUILD_DIR:-/tmp/node-v${NODE_VERSION}-build}"
JOBS="${JOBS:-$(nproc)}"

echo "Building static libnode v${NODE_VERSION} -> ${OUT_DIR} (jobs=${JOBS})"
mkdir -p "${BUILD_DIR}" "${OUT_DIR}/lib" "${OUT_DIR}/include/node"

TARBALL="${BUILD_DIR}/node-v${NODE_VERSION}.tar.xz"
if [[ ! -f "${TARBALL}" ]]; then
  curl -fsSL "https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}.tar.xz" -o "${TARBALL}"
fi

SRC_DIR="${BUILD_DIR}/node-v${NODE_VERSION}"
if [[ ! -d "${SRC_DIR}" ]]; then
  tar -xJf "${TARBALL}" -C "${BUILD_DIR}"
fi

cd "${SRC_DIR}"
./configure \
  --enable-static \
  --without-npm \
  --without-corepack \
  --without-node-snapshot \
  --with-intl=small-icu

make -j"${JOBS}"

# Collect static archives and public embedder headers
find out/Release/obj.target -name '*.a' -exec cp -f {} "${OUT_DIR}/lib/" \;
cp -f out/Release/libnode.a "${OUT_DIR}/lib/" 2>/dev/null || true
cp -f src/node.h src/node_version.h src/node_api.h src/node_api_types.h src/js_native_api.h src/js_native_api_types.h "${OUT_DIR}/include/node/"
cp -rf deps/v8/include/* "${OUT_DIR}/include/node/"
cp -rf deps/uv/include/* "${OUT_DIR}/include/node/"

echo "Static libnode v${NODE_VERSION} staged in ${OUT_DIR}"
ls -lh "${OUT_DIR}/lib/" | head -n 20

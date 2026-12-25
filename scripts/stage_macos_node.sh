#!/usr/bin/env bash
set -euo pipefail
[[ $(uname -s) == Darwin && $(uname -m) == arm64 ]] || exit 2
[[ ${NODE_SHA256:?} =~ ^[0-9a-f]{64}$ ]] || exit 2
scripts=$(cd "$(dirname "$0")" && pwd)
stage=${EMOON_LIBNODE_DIR:?}
[[ $stage == /* ]] || exit 2
mkdir "$stage"
mkdir -p "$stage/lib" "$stage/include/node" _build
mkdir _build/macos-node-source
cd _build/macos-node-source
src=node-v24.22.3.tar.xz
curl -fsSL --retry 3 "https://nodejs.org/dist/v24.22.3/$src" -o "$src"
printf '%s  %s\n' "$NODE_SHA256" "$src" | shasum -a 256 -c -
tar -xf "$src" --strip-components 1
export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
export CFLAGS="-isysroot $SDKROOT -g0"
export CXXFLAGS="$CFLAGS"
export LDFLAGS="$CFLAGS"
export CC="$(xcrun --sdk macosx --find clang)"
export CXX="$(xcrun --sdk macosx --find clang++)"
./configure --dest-os=mac --dest-cpu=arm64 --without-npm --without-corepack \
  --without-node-snapshot --with-intl=small-icu
nice -n 10 make -j3
cp src/{node,node_version,node_api,node_api_types,js_native_api,js_native_api_types}.h "$stage/include/node/"
cp -R deps/v8/include/. deps/uv/include/. "$stage/include/node/"
python3 - "$stage/lib" <<'PY'
from pathlib import Path
import filecmp, shutil, sys
lib = Path(sys.argv[1])
for archive in sorted(Path('out/Release').rglob('*.a')):
    target = lib / archive.name
    if target.exists():
        if not filecmp.cmp(target, archive, shallow=False):
            raise SystemExit(f'conflicting static archive: {archive}')
    else:
        shutil.copyfile(archive, target)
PY
test -s "$stage/lib/libnode.a"
python3 "$scripts/verify_macos_archives.py" "$stage"/lib/*.a

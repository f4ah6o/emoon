#!/usr/bin/env bash
# Build from the repository root with a staged static libnode (stock or nodecute), without CMake.
set -euo pipefail
umask 077
out=${1:?provide a new build directory}
mkdir -- "$out"
export EMOON_BUILD_ROOT=$(realpath "$out")
BUILD="$EMOON_BUILD_ROOT/shim"
STAGE=${EMOON_LIBNODE_DIR:-"$PWD/third_party/libnode-v24.22.3-linux-x64"}
test -f "$STAGE/lib/libnode.a"
mkdir "$BUILD" "$EMOON_BUILD_ROOT/bin"
export EMOON_REAL_CC=$(command -v cc)
wrapper="$EMOON_BUILD_ROOT/bin/cc"
cat >"$wrapper" <<'WRAPPER'
#!/usr/bin/env bash
set -eu
args=()
for arg; do
  case "$arg" in
    -L./native/libnode_shim/build) arg="-L$EMOON_BUILD_ROOT/shim" ;;
    @./native/libnode_shim/build/libnode.rsp) continue ;;
  esac
  args+=("$arg")
done
exec "$EMOON_REAL_CC" "${args[@]}"
WRAPPER
chmod +x "$wrapper"
ln -s "$(command -v ar)" "$EMOON_BUILD_ROOT/bin/ar"
NODECUTE_FLAGS=()
if [ -f "$STAGE/nodecute-manifest.json" ]; then
  NODECUTE_PROFILE=$(node -e "const fs=require('fs');const m=JSON.parse(fs.readFileSync(process.argv[1],'utf8'));if(m.profile)process.stdout.write(m.profile);" "$STAGE/nodecute-manifest.json" 2>/dev/null || true)
  if [ -n "$NODECUTE_PROFILE" ]; then
    NODECUTE_FLAGS+=("-DEMOON_NODECUTE_PROFILE=\"$NODECUTE_PROFILE\"")
  fi
fi
SHIM_SRC="native/libnode_shim/src/emoon_node_shim.cpp"
if [ -f "$STAGE/include/node/node_version.h" ]; then
  NODE_MAJOR=$(sed -n 's/^#define[[:space:]]\+NODE_MAJOR_VERSION[[:space:]]\+\([0-9]\+\).*/\1/p' "$STAGE/include/node/node_version.h" | head -n 1)
  if [ -n "$NODE_MAJOR" ] && [ "$NODE_MAJOR" -ge 26 ]; then
    SHIM_SRC="$BUILD/emoon_node_shim_v26.cpp"
    sed -e 's/promise->GetIsolate()/v8::Isolate::GetCurrent()/g' \
        -e 's/ctx->GetIsolate()/v8::Isolate::GetCurrent()/g' \
        -e 's/context->GetIsolate()/v8::Isolate::GetCurrent()/g' \
        native/libnode_shim/src/emoon_node_shim.cpp > "$SHIM_SRC"
  fi
fi
g++ -Inative/libnode_shim/src -fno-rtti -std=c++20 -O2 -fPIC -DEMOON_HAS_LIBNODE=1 \
  "${NODECUTE_FLAGS[@]}" \
  -I native/libnode_shim/include -I "$STAGE/include/node" -I "$STAGE/include" \
  -c "$SHIM_SRC" -o "$BUILD/emoon_node_shim.o"
# Bundle static libnode archives into one archive for MoonBit's linker (isolating simdutf).
ld -r --force-group-allocation -o "$BUILD/emoon_node_bundled.o" "$BUILD/emoon_node_shim.o" \
  --start-group "$STAGE"/lib/*.a --end-group
objcopy -w -L '*simdutf*' "$BUILD/emoon_node_bundled.o"
ar rcs "$BUILD/libemoon_node_shim.a" "$BUILD/emoon_node_bundled.o"
cargo build --release --locked --manifest-path native/gpui_ffi/Cargo.toml
make -C native/packed all
PATH="$EMOON_BUILD_ROOT/bin:$PATH" moon build --target native --release --target-dir "$EMOON_BUILD_ROOT/moon" cmd/emoon
exe="$EMOON_BUILD_ROOT/moon/native/release/build/cmd/emoon/emoon.exe"
"$exe" --verify-manifest tests/fixtures/minimal-electron-app-vfs.manifest.json --self-test
sha256sum "$exe"

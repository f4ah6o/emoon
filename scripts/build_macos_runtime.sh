#!/usr/bin/env bash
# Build the unbundled, native Apple Silicon runtime; Linux ELF packing is not used.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
test "$(uname -s)" = Darwin && test "$(uname -m)" = arm64 || {
  echo "This build needs a native Apple Silicon Mac." >&2; exit 2;
}
stage=${EMOON_LIBNODE_DIR:?set EMOON_LIBNODE_DIR to a staged Darwin arm64 static libnode}
stage="$(cd "$stage" && pwd -P)"
test -f "$stage/include/node/node_version.h" && test -f "$stage/lib/libnode.a" || {
  echo "Expected include/node/node_version.h and lib/libnode.a in $stage" >&2; exit 2;
}
for archive in "$stage"/lib/*.a; do
  /usr/bin/lipo "$archive" -verify_arch arm64
done
out=${1:?provide a new build directory}
mkdir -- "$out"
export EMOON_BUILD_ROOT="$(cd "$out" && pwd -P)"
export EMOON_LIBNODE_DIR="$stage"
export EMOON_SDKROOT="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
export EMOON_REAL_CC="$(/usr/bin/xcrun --sdk macosx --find clang)"
mkdir "$EMOON_BUILD_ROOT/shim" "$EMOON_BUILD_ROOT/bin"
shim=native/libnode_shim/src/emoon_node_shim.cpp
major="$(awk '$2 == "NODE_MAJOR_VERSION" { print $3; exit }' "$stage/include/node/node_version.h")"
if [ "$major" -ge 26 ]; then
  shim="$EMOON_BUILD_ROOT/shim/emoon_node_shim_v26.cpp"
  sed -e 's/promise->GetIsolate()/v8::Isolate::GetCurrent()/g' \
      -e 's/ctx->GetIsolate()/v8::Isolate::GetCurrent()/g' \
      -e 's/context->GetIsolate()/v8::Isolate::GetCurrent()/g' \
      native/libnode_shim/src/emoon_node_shim.cpp > "$shim"
fi
/usr/bin/xcrun --sdk macosx clang++ -arch arm64 -std=c++20 -O2 -fno-rtti \
  -DEMOON_HAS_LIBNODE=1 -Inative/libnode_shim/include -Inative/libnode_shim/src \
  -I"$stage/include/node" -I"$stage/include" -c "$shim" \
  -o "$EMOON_BUILD_ROOT/shim/emoon_node_shim.o"
/usr/bin/ar rcs "$EMOON_BUILD_ROOT/shim/libemoon_node_shim.a" "$EMOON_BUILD_ROOT/shim/emoon_node_shim.o"
cargo build --offline --locked --release --manifest-path native/gpui_ffi/Cargo.toml \
  --target-dir "$EMOON_BUILD_ROOT/gpui"
cat >"$EMOON_BUILD_ROOT/bin/cc" <<'WRAPPER'
#!/usr/bin/env bash
set -euo pipefail
args=()
node_link=0
window_link=0
for arg; do
  case "$arg" in
    # MoonBit's C runtime has a tested scalar fallback; keep Node's separate
    # simdutf version intact rather than interposing across incompatible ABIs.
    -DMOONBIT_USE_SIMDUTF) continue ;;
    */libruntime.a)
      runtime_archive="$EMOON_BUILD_ROOT/shim/moonbit-runtime-scalar.a"
      cp "$arg" "$runtime_archive"
      for member in moonbit_simdutf.o simdutf.o; do
        if /usr/bin/ar -t "$runtime_archive" | grep -Fx "$member" >/dev/null; then
          /usr/bin/ar -d "$runtime_archive" "$member"
        fi
      done
      /usr/bin/ranlib "$runtime_archive"
      arg="$runtime_archive" ;;
    -L./native/libnode_shim/build) arg="-L$EMOON_BUILD_ROOT/shim" ;;
    -L./native/gpui_ffi/target/release) arg="-L$EMOON_BUILD_ROOT/gpui/release" ;;
    @./native/libnode_shim/build/libnode.rsp) node_link=1; continue ;;
    -lemoon_gpui_ffi) window_link=1 ;;
    -lX11|-rdynamic|-lpthread|-ldl|-lm|./native/packed/build/libemoon_unpack.a|-Wl,-Bstatic|-Wl,-Bdynamic|-lzstd|-lcrypto) continue ;;
    -lstdc++) arg=-lc++ ;;
  esac
  args+=("$arg")
done
if [ "$node_link" = 1 ]; then
  args+=("$EMOON_LIBNODE_DIR"/lib/*.a -lc++ -lresolv -framework Security -framework CoreFoundation)
fi
if [ "$window_link" = 1 ]; then
  args+=(-framework AppKit -framework Security -liconv)
fi
exec "$EMOON_REAL_CC" -isysroot "$EMOON_SDKROOT" "${args[@]}"
WRAPPER
chmod +x "$EMOON_BUILD_ROOT/bin/cc"
ln -s /usr/bin/ar "$EMOON_BUILD_ROOT/bin/ar"
PATH="$EMOON_BUILD_ROOT/bin:$PATH" moon build --frozen --jobs 2 --target native --release \
  --target-dir "$EMOON_BUILD_ROOT/moon" cmd/emoon
exe="$EMOON_BUILD_ROOT/moon/native/release/build/cmd/emoon/emoon.exe"
test -x "$exe"
dialog_helper="$(dirname "$exe")/emoon-open-dialog"
"$EMOON_REAL_CC" -isysroot "$EMOON_SDKROOT" -arch arm64 -O2 -fobjc-arc \
  -framework AppKit native/gpui_ffi/src/open_dialog.m -o "$dialog_helper"
/usr/bin/lipo "$exe" -verify_arch arm64
/usr/bin/lipo "$dialog_helper" -verify_arch arm64
ELECTRON_RUN_AS_NODE=1 "$exe" -e 'require("node:assert/strict").equal(process.arch,"arm64")'
printf '%s\n' "$exe"

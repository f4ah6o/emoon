#!/usr/bin/env bash
set -euo pipefail
args=()
is_compile=0
has_output=0
for arg; do
  case "$arg" in
    -c|-E|-S) is_compile=1 ;;
    -o) has_output=1 ;;
    -lX11|-lxcb|-lwayland-client|-lwayland-cursor|-lwayland-egl|-lEGL|-lGLESv2|-lxkbcommon|-lpangoft2-1.0|-lpango-1.0|-lgobject-2.0|-lglib-2.0|-lfontconfig|-lfreetype|-rdynamic|-ldl|./native/packed/build/libemoon_unpack.a|-Wl,-Bstatic|-Wl,-Bdynamic|-lzstd|-lcrypto|-lstdc++) continue ;;
  esac
  args+=("$arg")
done
if [ "$is_compile" = 0 ] && [ "$has_output" = 1 ]; then
  if [ ! -f "$EMOON_BUILD_ROOT/shim/libgpui_macos_native.a" ]; then
    echo "macos_runtime_cc.sh: missing required $EMOON_BUILD_ROOT/shim/libgpui_macos_native.a" >&2
    exit 1
  fi
  args+=("-Wl,-force_load,$EMOON_BUILD_ROOT/shim/libgpui_macos_native.a")
  args+=(
    -framework AppKit -framework QuartzCore -framework Metal
    -framework CoreText -framework CoreGraphics -framework CoreFoundation
    -framework Security -framework UniformTypeIdentifiers
  )
fi
"$EMOON_REAL_CC" -arch arm64 -isysroot "$EMOON_SDKROOT" "${args[@]}"


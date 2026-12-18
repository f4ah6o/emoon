#!/usr/bin/env bash
set -euo pipefail
args=()
node_link=0
window_link=0
scratch=
cleanup() {
  if [ -n "$scratch" ]; then
    rm -f -- "$scratch/"*.a
    rmdir -- "$scratch"
  fi
}
trap cleanup EXIT
for arg; do
  case "$arg" in
    # MoonBit's C runtime has a tested scalar fallback; keep Node's separate
    # simdutf version intact rather than interposing across incompatible ABIs.
    -DMOONBIT_USE_SIMDUTF) continue ;;
    */libruntime.a)
      if [ -z "$scratch" ]; then
        scratch="$(mktemp -d "$EMOON_BUILD_ROOT/shim/cc-link.XXXXXXXX")"
      fi
      runtime_archive="$scratch/runtime-${#args[@]}.a"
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
"$EMOON_REAL_CC" -isysroot "$EMOON_SDKROOT" "${args[@]}"

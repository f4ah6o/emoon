#!/usr/bin/env bash
# Linux native white-box test. Only the isolated test link wraps the wait.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p _build
scratch="$(mktemp -d "$PWD/_build/owner-reply.XXXXXXXX")"
trap 'rm -rf -- "$scratch"' EXIT
mkdir -p "$scratch/libnode_ffi" "$scratch/native/libnode_shim/include"
cp native/libnode_shim/include/emoon_node_shim.h "$scratch/native/libnode_shim/include/"
cp libnode_ffi/{ffi.mbt,emoon_node_ffi_stub.c,window_handler.h,owner_reply.c} "$scratch/libnode_ffi/"
cp tests/acceptance/owner_reply_wbtest.mbt "$scratch/libnode_ffi/"
printf 'name = "f4ah6o/emoon"\n' > "$scratch/moon.mod"
sed 's|-L./native/libnode_shim/build -lemoon_node_shim @./native/libnode_shim/build/libnode.rsp|./shim.o ./sender.o -Wl,--wrap=emoon_node_env_wait_dispatch_replies|' \
  libnode_ffi/moon.pkg > "$scratch/libnode_ffi/moon.pkg"
shim=native/libnode_shim
"${CXX:-c++}" -std=c++20 -I"$shim/include" -c "$shim/src/emoon_node_shim.cpp" -o "$scratch/shim.o"
"${CXX:-c++}" -std=c++20 -I"$shim/include" "$shim/src/smoke_main.cpp" "$scratch/shim.o" -o "$scratch/smoke"
"$scratch/smoke"
"${CC:-cc}" -std=c11 -I"$shim/include" -c tests/acceptance/owner_reply.c -o "$scratch/sender.o"
(cd "$scratch" && moon test --target native libnode_ffi)

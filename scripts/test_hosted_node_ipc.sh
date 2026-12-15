#!/usr/bin/env bash
# Linux smoke test for the IPC shim in an already-running Node/V8 process.
# Usage: EMOON_TEST_NODE_ROOT=/path/to/node-v24.22.3 scripts/test_hosted_node_ipc.sh
# The Node distribution must contain bin/node and include/node. CXX may name
# a C++20 compiler executable. No libnode, MoonBit build, or display is required.
set -euo pipefail

root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
node_version=24.22.3
node_root="${EMOON_TEST_NODE_ROOT:-$HOME/.vite-plus/js_runtime/node/$node_version}"
cxx="${CXX:-c++}"

fail() { printf '%s\n' "$*" >&2; exit 1; }

[[ "$(uname -s)" == Linux ]] || fail 'This hosted Node addon runner requires Linux.'
command -v "$cxx" >/dev/null || fail "C++ compiler not found: $cxx"
command -v timeout >/dev/null || fail 'timeout (GNU coreutils) is required.'
[[ -d "$node_root" ]] || fail "Set EMOON_TEST_NODE_ROOT to an installed Node $node_version distribution."
node_root="$(cd -- "$node_root" && pwd -P)"
node="$node_root/bin/node"
headers="$node_root/include/node"
[[ -x "$node" && -f "$headers/node.h" && -f "$headers/node_version.h" ]] ||
  fail "Node executable or development headers missing under $node_root"

# Do not inherit local preload hooks or extra JS module search paths.
unset NODE_OPTIONS NODE_PATH
[[ "$("$node" --version)" == "v$node_version" ]] ||
  fail "Expected Node v$node_version at $node"
header_version="$(awk '
  $1 == "#define" && $2 == "NODE_MAJOR_VERSION" { major = $3 }
  $1 == "#define" && $2 == "NODE_MINOR_VERSION" { minor = $3 }
  $1 == "#define" && $2 == "NODE_PATCH_VERSION" { patch = $3 }
  END { print major "." minor "." patch }
' "$headers/node_version.h")"
[[ "$header_version" == "$node_version" ]] ||
  fail "Node headers report $header_version, expected $node_version"

scratch="$(mktemp -d -- "${TMPDIR:-/tmp}/emoon-hosted-node-ipc.XXXXXXXX")"
trap 'rm -rf -- "$scratch"' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
scratch="$(cd -- "$scratch" && pwd -P)"
ulimit -c 0
addon="$scratch/window_callback.node"
acceptance="$root/tests/acceptance"
shim="$root/native/libnode_shim"

printf 'Building hosted Node %s IPC addon\n' "$node_version"
"$cxx" -std=c++20 -O2 -UNDEBUG -fPIC -shared -pthread \
  -DEMOON_HAS_LIBNODE=1 -isystem "$headers" \
  -I"$shim/include" -I"$shim/src" "$acceptance/window_callback.cpp" -o "$addon"

run_test() {
  local script="$1"
  shift
  printf 'Running %s\n' "$script"
  timeout --kill-after=5s 60s "$node" "$acceptance/$script" "$@"
}

run_test main_reply.mjs "$addon"
run_test electron_virtual_module.mjs
run_test main_loader_ipc.mjs
run_test main_loader_authority.mjs
run_test preload_sandbox_isolation.mjs
printf 'Hosted Node IPC smoke PASS (not static libnode, normal entry, or native GUI).\n'

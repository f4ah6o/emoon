#!/usr/bin/env bash
# Gate 2 Verification Script: statically link native/libnode_shim against staged libnode.a,
# verify zero external libnode/v8 deps, run emoon_node_smoke + Gate 2 Host IPC handshake,
# and record stripped & gzip-9 minimal libnode baseline sizes (Spec Section 5).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
LIBNODE_DIR="${1:-$ROOT_DIR/third_party/libnode-v24.22.3-linux-x64}"
BUILD_DIR="$ROOT_DIR/native/libnode_shim/build"

if [[ ! -f "$LIBNODE_DIR/lib/libnode.a" ]]; then
  echo "ERROR: $LIBNODE_DIR/lib/libnode.a not found. Run scripts/build_libnode.sh first." >&2
  exit 1
fi

echo "=== 1. Reconfiguring & building native/libnode_shim with static libnode ==="
cmake -S "$ROOT_DIR/native/libnode_shim" -B "$BUILD_DIR" -G Ninja \
  -DEMOON_LIBNODE_DIR="$LIBNODE_DIR"
cmake --build "$BUILD_DIR"

SMOKE="$BUILD_DIR/emoon_node_smoke"
echo "=== 2. Running emoon_node_smoke (V8 Isolate + Preload/Renderer Contexts + contextBridge) ==="
"$SMOKE"

echo "=== 2b. Evaluating React 19 Renderer DOM bootstrap inside real embedded V8 Isolate ==="
node -e "
const fs = require('fs');
const src = fs.readFileSync('$ROOT_DIR/electron_v2/react_dom_shim.mbt', 'utf8')
  .split('\n').filter(l => l.trimStart().startsWith('#|')).map(l => l.replace(/^\s*#\|/, '')).join('\n');
fs.writeFileSync('/tmp/emoon_react19_v8_probe.js', src + '\nconst d = document.createElement(\"div\"); d.id = \"root\"; d.textContent = \"embedded-v8-ok\"; document.body.appendChild(d); typeof process === \"undefined\" && __emoonSerializeDocument().includes(\"embedded-v8-ok\") ? \"REACT19_V8_OK\" : \"FAIL\";\n');
"
"$SMOKE" --eval-renderer /tmp/emoon_react19_v8_probe.js
rm -f /tmp/emoon_react19_v8_probe.js

echo "=== 3. Checking dynamic dependencies (must have ZERO libnode.so / libv8.so / electron) ==="
ldd "$SMOKE"
if ldd "$SMOKE" | grep -Eqi 'libnode|libv8|electron|chromium|webkit'; then
  echo "ERROR: Forbidden shared library dependency detected!" >&2
  exit 1
fi

echo "=== 4. Running Gate 2 Host Process IPC handshake on real static libnode binary ==="
node "$ROOT_DIR/targets/deepseek-harness/gate2_host_ipc.mjs" "$SMOKE"

echo "=== 5. Recording minimal libnode binary size (unstripped / stripped / gzip-9) ==="
cp "$SMOKE" /tmp/emoon_node_smoke.stripped
strip /tmp/emoon_node_smoke.stripped
gzip -9 -c /tmp/emoon_node_smoke.stripped > /tmp/emoon_node_smoke.stripped.gz
ls -lh "$SMOKE" /tmp/emoon_node_smoke.stripped /tmp/emoon_node_smoke.stripped.gz
rm -f /tmp/emoon_node_smoke.stripped /tmp/emoon_node_smoke.stripped.gz

if command -v moon >/dev/null 2>&1; then
  echo "=== 6. Linking static libnode.a into single-binary cmd/emoon ==="
  (cd "$ROOT_DIR" && moon build --target native --release cmd/emoon)
  EMOON_BIN="$ROOT_DIR/_build/native/release/build/cmd/emoon/emoon.exe"
  "$EMOON_BIN" --self-test
  node "$ROOT_DIR/scripts/size_report.mjs"
fi

echo "=== Gate 2 Static libnode Verification: PASS ==="

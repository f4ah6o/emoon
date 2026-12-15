#!/usr/bin/env bash
# Local 1-command verification mirroring .github/workflows/ci.yml
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"
export PATH="$HOME/.moon/bin:$PATH"

echo "=== 1. C++ libnode_shim build & smoke ==="
cmake -S native/libnode_shim -B native/libnode_shim/build -G Ninja
cmake --build native/libnode_shim/build
./native/libnode_shim/build/emoon_node_smoke

echo "=== 2. Rust gpui_ffi unit tests & release staticlib ==="
cargo test --manifest-path native/gpui_ffi/Cargo.toml
cargo build --release --manifest-path native/gpui_ffi/Cargo.toml

echo "=== 3. MoonBit check & unit tests (all 8 packages) ==="
moon check --target native
moon test --target native \
  -p f4ah6o/emoon/assets \
  -p f4ah6o/emoon/paint_bridge \
  -p f4ah6o/emoon/electron \
  -p f4ah6o/emoon/host \
  -p f4ah6o/emoon/libnode_ffi \
  -p f4ah6o/emoon/gpui_rs \
  -p f4ah6o/emoon/display_list \
  -p f4ah6o/emoon/electron_v2

echo "=== 4. V8 isolation, virtual electron, React 19, Host IPC, VRT & size suites ==="
node tests/acceptance/preload_sandbox_isolation.mjs
node tests/acceptance/electron_virtual_module.mjs
node tests/acceptance/react19_v8_vertical_slice.mjs
node tests/acceptance/v8_crater_gpui_e2e.mjs
node targets/deepseek-harness/gate2_host_ipc.mjs
node scripts/rgba_to_png.mjs --self-test
node scripts/vlmkit_diff.mjs --self-test
node scripts/size_report.mjs

echo "=== ALL EMOON CHECKS PASSED ==="

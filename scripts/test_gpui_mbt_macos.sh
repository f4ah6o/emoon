#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
exe=${1:?usage: bash scripts/test_gpui_mbt_macos.sh EMOON_BINARY NEW_DIRECTORY}
out=${2:?provide a new smoke directory}
test -x "$exe"
mkdir -- "$out"
out="$(cd "$out" && pwd -P)"
bash scripts/build_gpui_mbt_macos.sh "$out/test-sidecar" --test-hooks
env -u ELECTRON_RUN_AS_NODE -u EMOON_DISABLE_WINDOW_HOST \
  "$exe" --self-test --dump-rgba "$out/rust.rgba" > "$out/rust.log"
grep -F 'backend=headless-rgba8' "$out/rust.log"
grep -F 'clean ordered shutdown complete' "$out/rust.log"
if env -u ELECTRON_RUN_AS_NODE "$exe" --self-test --window-backend nonsense > "$out/invalid.log"; then
  echo 'unknown backend unexpectedly succeeded' >&2; exit 1
fi
grep -F -- '--window-backend expects rust or gpui-mbt' "$out/invalid.log"
env -u ELECTRON_RUN_AS_NODE -u EMOON_DISABLE_WINDOW_HOST \
  GPUI_MACOS_LIBRARY="$out/test-sidecar/libgpui_macos.dylib" GPUI_NATIVE_E2E=1 \
  "$exe" --self-test --window-backend gpui-mbt --dump-rgba "$out/gpui-mbt.rgba" > "$out/gpui-mbt.log"
grep -F 'gpui-mbt native Metal frame, pointer, key and close PASS' "$out/gpui-mbt.log"
grep -F 'backend=gpui-mbt-appkit-metal' "$out/gpui-mbt.log"
grep -F 'clean ordered shutdown complete' "$out/gpui-mbt.log"
node scripts/rgba_to_png.mjs --in "$out/gpui-mbt.rgba" --width 200 --height 100 --out "$out/gpui-mbt-native-frame.png"

mkdir "$out/user-data"
env -u ELECTRON_RUN_AS_NODE -u EMOON_DISABLE_WINDOW_HOST \
  EMOON_GPUI_MBT_BACKGROUND=1 EMOON_USER_DATA_DIR="$out/user-data" \
  GPUI_MACOS_LIBRARY="$out/test-sidecar/libgpui_macos.dylib" \
  "$exe" --window-backend gpui-mbt --app-dir tests/fixtures/macos-arm64-window > "$out/app-dir.log"
grep -F 'window backend=gpui-mbt-appkit-metal' "$out/app-dir.log"
grep -F 'MAC_WINDOW_APP_LOADED' "$out/app-dir.log"
grep -F 'MAC_WINDOW_APP_QUIT' "$out/app-dir.log"
grep -F 'exited cleanly' "$out/app-dir.log"

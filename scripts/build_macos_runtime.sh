#!/usr/bin/env bash
# Build the native Apple Silicon (darwin/arm64) standalone Pure MoonBit `heme`
# runtime with ZERO libnode, ZERO V8, ZERO QuickJS, and ZERO nodecute.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."

test "$(uname -s)" = Darwin && test "$(uname -m)" = arm64 || {
  echo "This build needs a native Apple Silicon Mac (Darwin arm64)." >&2
  exit 2
}

if [ ! -f "../heme/moon.mod" ]; then
  echo "Expected sibling ../heme checkout with moon.mod (run scripts/bootstrap_workspace.sh --mode locked --lock \"\$PWD/integration.lock.json\")" >&2
  exit 2
fi

out="${1:?provide a new build output directory}"
mkdir -p -- "$out"
export EMOON_BUILD_ROOT="$(cd "$out" && pwd -P)"
export EMOON_SDKROOT="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
export EMOON_REAL_CC="$(/usr/bin/xcrun --sdk macosx --find clang)"
mkdir -p "$EMOON_BUILD_ROOT/shim" "$EMOON_BUILD_ROOT/bin"

gpui_dir="${EMOON_GPUI_DIR:-}"
if [ -z "$gpui_dir" ]; then
  for candidate in "../gpui.mbt" ".mooncakes/f4ah6o/gpui"; do
    if [ -f "$candidate/platform/macos/native.m" ]; then
      gpui_dir="$(cd "$candidate" && pwd -P)"
      break
    fi
  done
fi
if [ -z "$gpui_dir" ] || [ ! -f "$gpui_dir/platform/macos/native.m" ]; then
  echo "Expected gpui.mbt checkout with platform/macos/native.m (set EMOON_GPUI_DIR or run scripts/bootstrap_workspace.sh)" >&2
  exit 2
fi

/usr/bin/xcrun --sdk macosx clang -arch arm64 -O2 -fobjc-arc -Wall -Wextra \
  -c "$gpui_dir/platform/macos/native.m" -o "$EMOON_BUILD_ROOT/shim/gpui_macos_native.o"
/usr/bin/xcrun --sdk macosx clang -arch arm64 -O2 -fobjc-arc -Wall -Wextra \
  -c "$gpui_dir/platform/macos/accessibility.m" -o "$EMOON_BUILD_ROOT/shim/gpui_macos_accessibility.o"
/usr/bin/ar rcs "$EMOON_BUILD_ROOT/shim/libgpui_macos_native.a" \
  "$EMOON_BUILD_ROOT/shim/gpui_macos_native.o" \
  "$EMOON_BUILD_ROOT/shim/gpui_macos_accessibility.o"

cp scripts/macos_runtime_cc.sh "$EMOON_BUILD_ROOT/bin/cc"
chmod +x "$EMOON_BUILD_ROOT/bin/cc"
ln -sf /usr/bin/ar "$EMOON_BUILD_ROOT/bin/ar"

PATH="$EMOON_BUILD_ROOT/bin:$PATH" moon build --jobs 2 --target native --release \
  --target-dir "$EMOON_BUILD_ROOT/moon" cmd/emoon >&2

exe=""
for candidate in \
  "$EMOON_BUILD_ROOT/moon/native/release/build/f4ah6o/emoon/cmd/emoon/emoon.exe" \
  "$EMOON_BUILD_ROOT/moon/native/release/build/cmd/emoon/emoon.exe"; do
  if [ -x "$candidate" ]; then
    exe="$candidate"
    break
  fi
done
if [ -z "$exe" ]; then
  echo "No executable found below $EMOON_BUILD_ROOT/moon" >&2
  exit 1
fi

dialog_helper="$(dirname "$exe")/emoon-open-dialog"
"$EMOON_REAL_CC" -isysroot "$EMOON_SDKROOT" -arch arm64 -O2 -fobjc-arc \
  -framework AppKit -framework UniformTypeIdentifiers native/macos_dialog/open_dialog.m -o "$dialog_helper"

/usr/bin/lipo "$exe" -verify_arch arm64 >&2
/usr/bin/lipo "$dialog_helper" -verify_arch arm64 >&2
/usr/bin/codesign --verify --strict "$exe" >&2
/usr/bin/codesign --verify --strict "$dialog_helper" >&2
ELECTRON_RUN_AS_NODE=1 "$exe" -e 'const a = require("node:assert/strict"); a.equal(process.platform, "darwin"); a.equal(process.arch, "arm64");' >&2

printf '%s\n' "$exe"


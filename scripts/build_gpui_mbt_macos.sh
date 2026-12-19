#!/usr/bin/env bash
# Build the native sidecar from the same source as the MoonBit dependency.
set -euo pipefail
cd "$(dirname "$0")/.."
test "$(uname -s)" = Darwin && test "$(uname -m)" = arm64 || {
  echo "gpui.mbt presenter requires Apple Silicon macOS" >&2; exit 2;
}
out=${1:?usage: bash scripts/build_gpui_mbt_macos.sh NEW_DIRECTORY [--test-hooks]}
flags=()
if [ "${2-}" = --test-hooks ]; then
  flags+=(-DGPUI_TESTING)
elif [ -n "${2-}" ]; then
  echo 'unknown sidecar build option' >&2; exit 2
fi
src=${GPUI_MBT_SOURCE_DIR:-.mooncakes/f4ah6o/gpui}
test -f "$src/platform/macos/native.m" || {
  echo "Provide the patched gpui.mbt checkout via GPUI_MBT_SOURCE_DIR" >&2; exit 2;
}
grep -Eq '^pub fn Host::present_and_capture\(' "$src/platform/macos/host.mbt" || {
  echo "The selected gpui.mbt source lacks macOS scene v4–v6; rebuild it from the paired patch." >&2
  exit 2
}
mkdir -- "$out"
out="$(cd "$out" && pwd -P)"
xcrun clang -dynamiclib -arch arm64 -fobjc-arc -Wall -Wextra -Werror \
  ${flags[@]+"${flags[@]}"} "$src/platform/macos/native.m" "$src/platform/macos/accessibility.m" \
  "$src/platform/macos_text/core_text.c" -framework AppKit -framework QuartzCore -framework Metal \
  -framework CoreText -framework CoreGraphics -framework CoreFoundation -o "$out/libgpui_macos.dylib"
lipo "$out/libgpui_macos.dylib" -verify_arch arm64
printf '%s\n' "$out/libgpui_macos.dylib"

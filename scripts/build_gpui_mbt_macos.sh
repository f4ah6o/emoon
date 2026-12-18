#!/usr/bin/env bash
# Build the native sidecar from emoon's pinned MoonBit dependency, not a floating clone.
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
src=.mooncakes/f4ah6o/gpui
test -f "$src/platform/macos/native.m" || {
  echo "Run moon update first to install f4ah6o/gpui@0.10.6" >&2; exit 2;
}
grep -Eq '^version = "0\.10\.6"$' "$src/moon.mod"
mkdir -- "$out"
out="$(cd "$out" && pwd -P)"
xcrun clang -dynamiclib -arch arm64 -fobjc-arc -Wall -Wextra -Werror \
  ${flags[@]+"${flags[@]}"} "$src/platform/macos/native.m" "$src/platform/macos/accessibility.m" \
  "$src/platform/macos_text/core_text.c" -framework AppKit -framework QuartzCore -framework Metal \
  -framework CoreText -framework CoreGraphics -framework CoreFoundation -o "$out/libgpui_macos.dylib"
lipo "$out/libgpui_macos.dylib" -verify_arch arm64
printf '%s\n' "$out/libgpui_macos.dylib"

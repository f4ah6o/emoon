#!/bin/bash
set -euo pipefail
[[ $# == 3 ]] || { echo 'usage: pack_macos.sh RUNTIME APP_DIR OUTPUT' >&2; exit 2; }
root=$(cd "$(dirname "$0")/../native/macos_pack" && pwd)
helper=$(dirname "$1")/emoon-open-dialog
for binary in "$1" "$helper"; do
  [[ -x $binary ]] || { echo "missing executable: $binary" >&2; exit 1; }
  /usr/bin/lipo "$binary" -verify_arch arm64
done
[[ ! -d $3 && ! -L $3 && ! $3 -ef $1 && ! $3 -ef $helper ]] || exit 1
work=$(mktemp -d "${EMOON_PACK_TMPDIR:-/tmp}/emoon-pack.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
node "$(dirname "$0")/precompile_esm.mjs" "$2" --manifest "$(dirname "$0")/esm_cache_manifest.txt"
python3 "$root/payload.py" "$1" "$2" "$work/data"
xcrun clang -arch arm64 -Os -Wall "$root/launcher.c" -Wl,-sectcreate,__DATA_CONST,__emoon,"$work/data" -lz -o "$work/app"
/usr/bin/codesign --force --sign - "$work/app"
mkdir -p "$(dirname "$3")"
mv -f "$work/app" "$3"

#!/bin/bash
# Pack an unmodified Electron app directory into a self-extracting Linux x86_64
# single binary. This is the Linux counterpart of scripts/pack_macos.sh: it
# precompiles the ESM transform cache into <app>/.emoon-esm-cache and then
# appends a zstd-compressed payload to the runtime with native/packed's
# emoon-pack.
#
# Usage: pack_linux.sh RUNTIME APP_DIR OUTPUT
#   RUNTIME  compiled heme emoon Linux x86_64 executable
#   APP_DIR  application directory, i.e. <dist>/resources/app
#   OUTPUT   path of the single binary to create (outside APP_DIR)
set -euo pipefail
[[ $# == 3 ]] || { echo 'usage: pack_linux.sh RUNTIME APP_DIR OUTPUT' >&2; exit 2; }
runtime=$1
app_dir=$2
output=$3
script_dir=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$script_dir/../native/packed" && pwd)
packer="$root/build/emoon-pack"

[[ -x $runtime ]] || { echo "missing executable: $runtime" >&2; exit 1; }
[[ -x $packer ]] || { echo "missing executable: $packer (run: make -C native/packed all)" >&2; exit 1; }
[[ -d $app_dir ]] || { echo "missing app directory: $app_dir" >&2; exit 1; }
[[ ! -d $output && ! -L $output && ! $output -ef $runtime ]] || exit 1

# The Linux runtime looks for <extracted root>/resources/app after extracting
# the packed distribution root, so APP_DIR must be <dist>/resources/app.
app_dir_abs=$(cd "$app_dir" && pwd -P)
[[ $(basename "$app_dir_abs") == app && $(basename "$(dirname "$app_dir_abs")") == resources ]] || {
  echo "APP_DIR must be <dist>/resources/app: $app_dir" >&2
  exit 1
}
dist_dir=$(dirname "$(dirname "$app_dir_abs")")

# Reject anything that is not a 64-bit little-endian x86-64 ELF executable.
# (ELF magic, EI_CLASS=2, EI_DATA=1, e_machine=0x3e at bytes 0..4, 4, 5, 18..19.)
elf_header=$(LC_ALL=C od -An -tx1 -N 20 "$runtime" | tr -d ' \n')
if [[ ${elf_header:0:8} != 7f454c46 || ${elf_header:8:2} != 02 || ${elf_header:10:2} != 01 || ${elf_header:36:4} != 3e00 ]]; then
  echo "not a Linux x86_64 ELF executable: $runtime" >&2
  exit 1
fi

work=$(mktemp -d "${EMOON_PACK_TMPDIR:-/tmp}/emoon-pack.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
node "$script_dir/precompile_esm.mjs" "$app_dir_abs" --manifest "$script_dir/esm_cache_manifest.txt"
# emoon-pack defaults to zstd level 19; level 9 keeps packing the large DSH
# payload reasonably fast while retaining good compression.
"$packer" --runtime "$runtime" --dir "$dist_dir" --level 9 --out "$work/app"
chmod +x "$work/app"
mkdir -p "$(dirname "$output")"
mv -f "$work/app" "$output"

#!/usr/bin/env bash
# Measure Linux ELF link-flag optimizations (RELR, -rdynamic removal, -no-pie)
# on cmd/emoon release binary without modifying cmd/emoon/moon.pkg.
set -euo pipefail

if [ "$(uname -s)" != "Linux" ]; then
  echo "Skipping ELF link option benchmark on non-Linux host"
  exit 0
fi

TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

REAL_CC=$(command -v cc)
export EMOON_REAL_CC="$REAL_CC"

cat >"$TMP_DIR/cc" <<'WRAPPER'
#!/usr/bin/env bash
set -eu
args=()
is_link=1
for arg; do
  case "$arg" in
    -c) is_link=0 ;;
    -rdynamic)
      if [ "${EMOON_STRIP_RDYNAMIC:-0}" = "1" ]; then
        continue
      fi
      ;;
  esac
  args+=("$arg")
done
if [ "$is_link" = "1" ]; then
  if [ "${EMOON_NO_PIE:-0}" = "1" ]; then
    args+=("-no-pie")
  elif [ "${EMOON_RELR:-0}" = "1" ]; then
    args+=("-Wl,-z,pack-relative-relocs")
  fi
fi
exec "$EMOON_REAL_CC" "${args[@]}"
WRAPPER
chmod +x "$TMP_DIR/cc"
ln -s "$(command -v ar)" "$TMP_DIR/ar"

EXE="_build/native/release/build/cmd/emoon/emoon.exe"

section_size() {
  local bin="$1" sec="$2"
  readelf -SW "$bin" | sed -E 's/^[[:space:]]*\[[[:space:]]*[0-9]+\][[:space:]]*//' | awk -v s="$sec" '$1 == s { print "0x" $5 }' | head -n 1 | xargs -r printf "%d"
}

measure_variant() {
  local label="$1" relr="$2" strip_rdyn="$3" no_pie="$4"
  rm -f "$EXE"
  EMOON_RELR="$relr" EMOON_STRIP_RDYNAMIC="$strip_rdyn" EMOON_NO_PIE="$no_pie" \
    PATH="$TMP_DIR:$PATH" moon build --target native --release cmd/emoon >/dev/null
  test -f "$EXE"
  "$EXE" --self-test >/dev/null

  local unstripped stripped gz dynsym_cnt
  local s_rela s_relr s_dynsym s_dynstr s_ghash has_relr bench_json
  unstripped=$(stat -c%s "$EXE")
  cp "$EXE" "$TMP_DIR/bin.stripped"
  strip "$TMP_DIR/bin.stripped"
  stripped=$(stat -c%s "$TMP_DIR/bin.stripped")
  gzip -9 -c "$TMP_DIR/bin.stripped" > "$TMP_DIR/bin.stripped.gz"
  gz=$(stat -c%s "$TMP_DIR/bin.stripped.gz")

  s_rela=$(section_size "$EXE" ".rela.dyn"); s_rela=${s_rela:-0}
  s_relr=$(section_size "$EXE" ".relr.dyn"); s_relr=${s_relr:-0}
  s_dynsym=$(section_size "$EXE" ".dynsym"); s_dynsym=${s_dynsym:-0}
  s_dynstr=$(section_size "$EXE" ".dynstr"); s_dynstr=${s_dynstr:-0}
  s_ghash=$(section_size "$EXE" ".gnu.hash"); s_ghash=${s_ghash:-0}
  dynsym_cnt=$(nm -D --defined-only "$EXE" 2>/dev/null | wc -l)
  if readelf -d "$EXE" | grep -q "RELR"; then has_relr="yes"; else has_relr="no"; fi
  bench_json=$(moon run scripts/bench_compare.mbtx --target native -- --runs 20 --emoon "$EXE")

  echo "VARIANT=$label unstripped=$unstripped stripped=$stripped gzip9=$gz .rela.dyn=$s_rela .relr.dyn=$s_relr .dynsym=$s_dynsym .dynstr=$s_dynstr .gnu.hash=$s_ghash dyn_defined_syms=$dynsym_cnt has_DT_RELR=$has_relr bench=$bench_json"
}

echo "=== Linux ELF Link-Flag A/B Measurement ==="
echo "glibc: $(ldd --version 2>/dev/null | head -n 1)"
echo "ld: $(ld --version | head -n 1)"
measure_variant "baseline" 0 0 0
measure_variant "relr" 1 0 0
measure_variant "relr_no_rdynamic" 1 1 0
measure_variant "no_pie_no_rdynamic" 0 1 1

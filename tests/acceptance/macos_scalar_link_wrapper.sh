#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
test "$(uname -s)" = Darwin && test "$(uname -m)" = arm64
temp="$(mktemp -d "${TMPDIR:-/tmp}/emoon-link-test.XXXXXXXX")"
trap 'rm -rf -- "$temp"' EXIT
mkdir -p "$temp/input" "$temp/build/shim"
printf 'int scalar_symbol(void) { return 42; }\n' > "$temp/scalar.c"
printf 'int simdutf_symbol(void) { return 1; }\n' > "$temp/simdutf.c"
printf 'int scalar_symbol(void); int main(void) { return scalar_symbol() != 42; }\n' > "$temp/main.c"
export EMOON_BUILD_ROOT="$temp/build"
export EMOON_SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
compiler="$(xcrun --sdk macosx --find clang)"
"$compiler" -c "$temp/scalar.c" -o "$temp/scalar.o"
"$compiler" -c "$temp/simdutf.c" -o "$temp/simdutf.o"
/usr/bin/ar rcs "$temp/input/libruntime.a" "$temp/scalar.o" "$temp/simdutf.o"
original="$(shasum -a 256 "$temp/input/libruntime.a")"
cat > "$temp/compiler" <<'CLANG'
#!/usr/bin/env bash
set -euo pipefail
trace=
for arg; do
  case "$arg" in
    "$TEST_OUTPUT_DIR"/one|"$TEST_OUTPUT_DIR"/two) trace="$arg" ;;
  esac
done
test -n "$trace"
for arg; do
  case "$arg" in
    "$EMOON_BUILD_ROOT"/shim/cc-link.*/*.a)
      if /usr/bin/ar -t "$arg" | grep -q simdutf; then exit 1; fi
      printf '%s\n' "$arg" > "$trace.archive"
      sleep 0.25
      ;;
  esac
done
exec "$TEST_CLANG" "$@"
CLANG
chmod +x "$temp/compiler"
export TEST_CLANG="$compiler" EMOON_REAL_CC="$temp/compiler" TEST_OUTPUT_DIR="$temp"
bash scripts/macos_runtime_cc.sh "$temp/main.c" "$temp/input/libruntime.a" -o "$temp/one" & first=$!
bash scripts/macos_runtime_cc.sh "$temp/main.c" "$temp/input/libruntime.a" -o "$temp/two" & second=$!
wait "$first"
wait "$second"
"$temp/one"
"$temp/two"
test -s "$temp/one.archive" && test -s "$temp/two.archive"
! cmp -s "$temp/one.archive" "$temp/two.archive"
test "$(shasum -a 256 "$temp/input/libruntime.a")" = "$original"
test -z "$(ls -A "$EMOON_BUILD_ROOT/shim")"
printf 'macOS concurrent scalar linker wrappers PASS\n'

#!/usr/bin/env bash
# Build the standalone Linux x86_64 Pure MoonBit `heme` runtime (ZERO libnode/V8/CMake).
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
out=${1:?provide a new build directory}
mkdir -p -- "$out"
export EMOON_BUILD_ROOT=$(realpath "$out")
export EMOON_RELR=${EMOON_RELR:-1}
export EMOON_STRIP_RDYNAMIC=${EMOON_STRIP_RDYNAMIC:-0}
export EMOON_NO_PIE=${EMOON_NO_PIE:-0}
export EMOON_DYNAMIC_LIST=${EMOON_DYNAMIC_LIST:-}
if [ ! -f "../heme/moon.mod" ]; then
  echo "Expected sibling ../heme checkout (run scripts/bootstrap_workspace.sh --mode locked --lock \"\$PWD/integration.lock.json\")" >&2
  exit 2
fi
mkdir -p "$EMOON_BUILD_ROOT/bin"
export EMOON_REAL_CC=$(command -v cc)
wrapper="$EMOON_BUILD_ROOT/bin/cc"
cat >"$wrapper" <<'WRAPPER'
#!/usr/bin/env bash
set -eu
args=()
is_link=1
for arg; do
  case "$arg" in
    -c|-E|-S) is_link=0 ;;
    -rdynamic)
      if [ "${EMOON_STRIP_RDYNAMIC:-0}" = "1" ] || [ -n "${EMOON_DYNAMIC_LIST:-}" ]; then
        continue
      fi
      ;;
  esac
  args+=("$arg")
done
if [ "$is_link" = "1" ]; then
  if [ -n "${EMOON_DYNAMIC_LIST:-}" ]; then
    args+=("-Wl,--dynamic-list=$EMOON_DYNAMIC_LIST")
  fi
  if [ "${EMOON_NO_PIE:-0}" = "1" ]; then
    args+=("-no-pie")
  elif [ "${EMOON_RELR:-1}" = "1" ]; then
    args+=("-Wl,-z,pack-relative-relocs")
  fi
fi
exec "$EMOON_REAL_CC" "${args[@]}"
WRAPPER
chmod +x "$wrapper"
ln -sf "$(command -v ar)" "$EMOON_BUILD_ROOT/bin/ar"
make -C native/packed all
PATH="$EMOON_BUILD_ROOT/bin:$PATH" moon build --target native --release --target-dir "$EMOON_BUILD_ROOT/moon" cmd/emoon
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
"$exe" --verify-manifest tests/fixtures/minimal-electron-app-vfs.manifest.json --self-test
sha256sum "$exe"


#!/usr/bin/env bash
# Native arm64 macOS zero-VM sandbox launcher for dsh verification on emoon.
# Uses macOS Seatbelt (sandbox-exec) + disposable HOME/TMPDIR + local dummy proxy.
set -euo pipefail
umask 077

if [ "$(uname -s)" != "Darwin" ]; then
  echo "ERROR: macos/run-sandbox.sh requires macOS" >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
SANDBOX_DIR="$(cd "$SCRIPT_DIR/.." && pwd -P)"
PROFILE="$SCRIPT_DIR/dsh-sandbox.sb"

RAW_TMP="$(mktemp -d "${TMPDIR:-/tmp}/emoon-dsh-macos.XXXXXXXX")"
SANDBOX_TMP="$(cd "$RAW_TMP" && pwd -P)"

PROXY_PID=""
cleanup() {
  if [ -n "$PROXY_PID" ]; then kill "$PROXY_PID" 2>/dev/null || true; fi
  if [ "${DSH_SANDBOX_KEEP_TMP:-0}" != "1" ]; then
    rm -rf "$SANDBOX_TMP"
  else
    echo "[dsh-sandbox:macos] kept temp dir: $SANDBOX_TMP"
  fi
}
trap cleanup EXIT INT TERM

mkdir -p \
  "$SANDBOX_TMP/Documents/deepseek-harness/default-workspace" \
  "$SANDBOX_TMP/Library/Application Support" \
  "$SANDBOX_TMP/Library/Caches" \
  "$SANDBOX_TMP/Library/Preferences" \
  "$SANDBOX_TMP/config" \
  "$SANDBOX_TMP/data" \
  "$SANDBOX_TMP/state" \
  "$SANDBOX_TMP/cache" \
  "$SANDBOX_TMP/tmp" \
  "$SANDBOX_TMP/userdata" \
  "$SANDBOX_TMP/primary" \
  "$SANDBOX_TMP/.dsh" \
  "$SANDBOX_TMP/.agents"

READY_FILE="$SANDBOX_TMP/tmp/dummy-proxy-ready.json"
TRACE_FILE="${DSH_SANDBOX_TRACE:-$SANDBOX_TMP/tmp/dummy-proxy-trace.ndjson}"

node "$SANDBOX_DIR/dummy-proxy.mjs" \
  --host 127.0.0.1 \
  --port "${DSH_SANDBOX_PROXY_PORT:-0}" \
  --ready-file "$READY_FILE" \
  --trace "$TRACE_FILE" \
  > "$SANDBOX_TMP/tmp/dummy-proxy.log" 2>&1 &
PROXY_PID=$!

for _ in $(seq 1 100); do
  [ -s "$READY_FILE" ] && break
  sleep 0.05
done
if [ ! -s "$READY_FILE" ]; then
  echo "ERROR: dummy-proxy failed to start:" >&2
  cat "$SANDBOX_TMP/tmp/dummy-proxy.log" >&2 || true
  exit 1
fi

PROXY_URL="$(node -e 'console.log(JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")).url)' "$READY_FILE")"
echo "[dsh-sandbox:macos] dummy-proxy ready at $PROXY_URL (sandbox: $SANDBOX_TMP)"

run_in_seatbelt() {
  env \
    HOME="$SANDBOX_TMP" \
    TMPDIR="$SANDBOX_TMP/tmp" \
    XDG_CONFIG_HOME="$SANDBOX_TMP/config" \
    XDG_DATA_HOME="$SANDBOX_TMP/data" \
    XDG_STATE_HOME="$SANDBOX_TMP/state" \
    XDG_CACHE_HOME="$SANDBOX_TMP/cache" \
    DSH_HOME="$SANDBOX_TMP/.dsh" \
    DSH_AGENTS_HOME="$SANDBOX_TMP/.agents" \
    DSH_DESKTOP_PRIMARY_RUNTIME_DIR="$SANDBOX_TMP/primary" \
    EMOON_USER_DATA_DIR="$SANDBOX_TMP/userdata" \
    DSH_DESKTOP_OPEN_DEVTOOLS="0" \
    DSH_TELEMETRY_DISABLED="1" \
    DEEPSEEK_BASE_URL="$PROXY_URL" \
    DEEPSEEK_API_KEY="${DEEPSEEK_API_KEY:-dsh-sandbox-dummy-key}" \
    HTTP_PROXY="$PROXY_URL" \
    HTTPS_PROXY="$PROXY_URL" \
    http_proxy="$PROXY_URL" \
    https_proxy="$PROXY_URL" \
    NO_PROXY="127.0.0.1,localhost,::1" \
    DSH_PRODUCT_ANALYTICS_OTLP_URL="$PROXY_URL/v1/logs" \
    EMOON_BIN="${EMOON_BIN:-}" \
    sandbox-exec -f "$PROFILE" \
      -D "SANDBOX_TMP=$SANDBOX_TMP" \
      -D "SANDBOX_DIR=$SANDBOX_DIR" \
      "$@"
}

MODE="${1:---smoke}"
case "$MODE" in
  --smoke|smoke)
    shift || true
    run_in_seatbelt node "$SANDBOX_DIR/smoke-check.mjs" --expect-ro-path "$SANDBOX_DIR" "$@"
    ;;
  --run|run)
    shift || true
    if [ -z "${EMOON_BIN:-}" ] || [ ! -x "${EMOON_BIN}" ]; then
      echo "ERROR: set EMOON_BIN to an executable emoon binary" >&2
      exit 2
    fi
    if [ -z "${DSH_APP_DIR:-}" ] || [ ! -d "${DSH_APP_DIR}" ]; then
      echo "ERROR: set DSH_APP_DIR to the DSH apps/desktop directory" >&2
      exit 2
    fi
    run_in_seatbelt "$EMOON_BIN" --app-dir "$DSH_APP_DIR" "$@"
    ;;
  --shell|shell)
    run_in_seatbelt /bin/zsh -f
    ;;
  *)
    run_in_seatbelt "$@"
    ;;
esac

#!/usr/bin/env bash
# Isolated entrypoint for the Intel Linux dsh verification sandbox.
# Starts a loopback-only dummy API proxy and optional private Xvfb display,
# keeping all writable state strictly inside disposable HOME/TMPDIR.
set -euo pipefail
umask 077

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ -f "$SCRIPT_DIR/dummy-proxy.mjs" ]; then
  ASSET_DIR="$SCRIPT_DIR"
else
  ASSET_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
fi

SANDBOX_ROOT="${DSH_SANDBOX_HOME:-/home/sandbox}"
mkdir -p \
  "$SANDBOX_ROOT/Documents/deepseek-harness/default-workspace" \
  "$SANDBOX_ROOT/config" \
  "$SANDBOX_ROOT/data" \
  "$SANDBOX_ROOT/state" \
  "$SANDBOX_ROOT/cache" \
  "$SANDBOX_ROOT/run" \
  "$SANDBOX_ROOT/tmp" \
  "$SANDBOX_ROOT/userdata" \
  "$SANDBOX_ROOT/primary" \
  "$SANDBOX_ROOT/.dsh" \
  "$SANDBOX_ROOT/.agents"

printf 'XDG_DOCUMENTS_DIR="$HOME/Documents"\n' > "$SANDBOX_ROOT/config/user-dirs.dirs"

export HOME="$SANDBOX_ROOT"
export LANG="${LANG:-C.UTF-8}"
export TZ="${TZ:-UTC}"
export TMPDIR="$SANDBOX_ROOT/tmp"
export XDG_CONFIG_HOME="$SANDBOX_ROOT/config"
export XDG_DATA_HOME="$SANDBOX_ROOT/data"
export XDG_STATE_HOME="$SANDBOX_ROOT/state"
export XDG_CACHE_HOME="$SANDBOX_ROOT/cache"
export XDG_RUNTIME_DIR="$SANDBOX_ROOT/run"
export DSH_HOME="$SANDBOX_ROOT/.dsh"
export DSH_AGENTS_HOME="$SANDBOX_ROOT/.agents"
export DSH_DESKTOP_PRIMARY_RUNTIME_DIR="$SANDBOX_ROOT/primary"
export EMOON_USER_DATA_DIR="$SANDBOX_ROOT/userdata"
export DSH_DESKTOP_OPEN_DEVTOOLS="0"
export DSH_TELEMETRY_DISABLED="1"

PROXY_PID=""
XVFB_PID=""
cleanup() {
  if [ -n "$XVFB_PID" ]; then kill "$XVFB_PID" 2>/dev/null || true; fi
  if [ -n "$PROXY_PID" ]; then kill "$PROXY_PID" 2>/dev/null || true; fi
}
trap cleanup EXIT INT TERM

# 1. Start loopback dummy API & egress-blocking proxy
READY_FILE="$TMPDIR/dummy-proxy-ready.json"
TRACE_FILE="${DSH_SANDBOX_TRACE:-$TMPDIR/dummy-proxy-trace.ndjson}"
PROXY_PORT="${DSH_SANDBOX_PROXY_PORT:-0}"

node "$ASSET_DIR/dummy-proxy.mjs" \
  --host 127.0.0.1 \
  --port "$PROXY_PORT" \
  --ready-file "$READY_FILE" \
  --trace "$TRACE_FILE" \
  > "$TMPDIR/dummy-proxy.log" 2>&1 &
PROXY_PID=$!

for _ in $(seq 1 100); do
  [ -s "$READY_FILE" ] && break
  sleep 0.05
done
if [ ! -s "$READY_FILE" ]; then
  echo "ERROR: dummy-proxy failed to start:" >&2
  cat "$TMPDIR/dummy-proxy.log" >&2 || true
  exit 1
fi

PROXY_URL="$(node -e 'console.log(JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")).url)' "$READY_FILE")"
export DEEPSEEK_BASE_URL="$PROXY_URL"
export DEEPSEEK_API_KEY="${DEEPSEEK_API_KEY:-dsh-sandbox-dummy-key}"
export HTTP_PROXY="$PROXY_URL"
export HTTPS_PROXY="$PROXY_URL"
export http_proxy="$PROXY_URL"
export https_proxy="$PROXY_URL"
export NO_PROXY="127.0.0.1,localhost,::1"
export no_proxy="$NO_PROXY"
export DSH_PRODUCT_ANALYTICS_OTLP_URL="$PROXY_URL/v1/logs"

echo "[dsh-sandbox] dummy-proxy ready at $PROXY_URL (trace: $TRACE_FILE)"

# 2. Start private headless Xvfb display unless disabled
if [ "${DSH_SANDBOX_NO_XVFB:-0}" != "1" ] && command -v Xvfb >/dev/null 2>&1; then
  COOKIE="$(node -e 'console.log(require("crypto").randomBytes(16).toString("hex"))')"
  export XAUTHORITY="$TMPDIR/xauth"
  : > "$XAUTHORITY"
  chmod 600 "$XAUTHORITY"
  xauth add :0 . "$COOKIE" 2>/dev/null || true
  DISPLAY_FD_FILE="$TMPDIR/xvfb-display"
  Xvfb -displayfd 3 -auth "$XAUTHORITY" -nolisten tcp -noreset -screen 0 "${DSH_SANDBOX_SCREEN:-1280x820x24}" -dpi 96 \
    3>"$DISPLAY_FD_FILE" >"$TMPDIR/xvfb.log" 2>&1 &
  XVFB_PID=$!
  for _ in $(seq 1 100); do
    [ -s "$DISPLAY_FD_FILE" ] && break
    sleep 0.05
  done
  if [ -s "$DISPLAY_FD_FILE" ]; then
    DISP_NUM="$(tr -d '\r\n' < "$DISPLAY_FD_FILE")"
    export DISPLAY=":${DISP_NUM}"
    xauth add "$DISPLAY" . "$COOKIE" 2>/dev/null || true
    echo "[dsh-sandbox] Xvfb ready on DISPLAY=$DISPLAY"
  else
    echo "WARN: Xvfb did not report a display number; continuing headless" >&2
  fi
fi

MODE="${1:-smoke}"
case "$MODE" in
  smoke)
    shift || true
    RO_ARGS=()
    [ -d /opt/dsh-sandbox ] && RO_ARGS+=(--expect-ro-path /opt/dsh-sandbox)
    node "$ASSET_DIR/smoke-check.mjs" "${RO_ARGS[@]}" "$@"
    ;;
  run)
    shift || true
    if [ -n "${EMOON_PACKED_BIN:-}" ] && [ -x "${EMOON_PACKED_BIN}" ]; then
      exec "$EMOON_PACKED_BIN" "$@"
    fi
    EMOON_BIN="${EMOON_BIN:-/ro/bin/emoon.exe}"
    DSH_APP_DIR="${DSH_APP_DIR:-/ro/dsh/apps/desktop}"
    if [ ! -x "$EMOON_BIN" ]; then
      echo "ERROR: EMOON_BIN is not executable: $EMOON_BIN" >&2
      exit 2
    fi
    if [ ! -d "$DSH_APP_DIR" ]; then
      echo "ERROR: DSH_APP_DIR not found: $DSH_APP_DIR" >&2
      exit 2
    fi
    exec "$EMOON_BIN" --app-dir "$DSH_APP_DIR" "$@"
    ;;
  shell)
    exec /bin/bash
    ;;
  *)
    exec "$@"
    ;;
esac

#!/usr/bin/env bash
# Zero-Docker lightweight Linux namespace sandbox for dsh verification on emoon.
# Uses unprivileged user + network + PID + mount + IPC namespaces so the host
# filesystem and network remain untouched. Refuses to run if unshare fails.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SANDBOX_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

if [ "$(uname -s)" != "Linux" ]; then
  echo "ERROR: run-unshare.sh requires Linux" >&2
  exit 2
fi

if ! command -v unshare >/dev/null 2>&1; then
  echo "ERROR: 'unshare' not found (install util-linux or use env/dsh-sandbox/linux/compose.yaml)" >&2
  exit 2
fi

if ! command -v node >/dev/null 2>&1; then
  echo "ERROR: 'node' not found on PATH" >&2
  exit 2
fi

TMP_HOME="$(mktemp -d "${TMPDIR:-/tmp}/emoon-dsh-unshare.XXXXXXXX")"
cleanup() {
  rm -rf "$TMP_HOME"
}
trap cleanup EXIT INT TERM

INNER_CMD='
  set -euo pipefail
  ip link set lo up 2>/dev/null || true
  mount -t tmpfs tmpfs /run 2>/dev/null || true
  mount -t tmpfs -o mode=1777 tmpfs /tmp 2>/dev/null || true
  export DSH_SANDBOX_HOME="$1"
  shift
  exec "$1/linux/entrypoint.sh" "${@:2}"
'

exec unshare \
  --map-current-user \
  --keep-caps \
  --net \
  --pid \
  --fork \
  --kill-child \
  --mount-proc \
  --ipc \
  /bin/bash -ec "$INNER_CMD" dsh-unshare "$TMP_HOME" "$SANDBOX_DIR" "$@"

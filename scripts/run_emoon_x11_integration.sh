#!/usr/bin/env bash
set -euo pipefail

# Real X11 integration harness for emoon's window host (gpui.mbt X11 backend).
# Spawns an isolated Xvfb display, runs `emoon` with EMOON_X11_PROBE=full, and
# drives real X11 pointer/wheel/resize/keyboard actions through xdotool.
# IME preedit input is injected through the runtime's window_ime_update API
# (the X11 backend has no OS IME/XIM ingress yet), so this harness proves X11
# key routing + composing Enter/Esc guards, not real physical-keyboard IME.

OUT_DIR="${1:-/tmp/emoon-x11-integration}"
MAX_TICKS="${EMOON_X11_PROBE_MAX_TICKS:-350}"

mkdir -p "$OUT_DIR"
LOG_FILE="$OUT_DIR/emoon-x11-probe.log"
META_FILE="$OUT_DIR/emoon-x11-probe-meta.txt"
VERIFIER_FILE="$OUT_DIR/emoon-x11-verifier-result.txt"
XVFB_LOG="$OUT_DIR/xvfb-emoon.log"
DISPLAY_FILE="$OUT_DIR/xvfb-emoon-display.txt"

for cmd in Xvfb xdotool moon pgrep setsid stdbuf timeout; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "NOT_RUN: required tool '$cmd' not found in PATH" >&2
    exit 2
  fi
done

count_pgid_processes() {
  local pgid="$1"
  local out=""
  local rc=0
  out="$(pgrep -c -g "$pgid" 2>&1)" || rc=$?
  if [ "$rc" -eq 0 ]; then
    if [[ "$out" =~ ^[0-9]+$ ]]; then printf '%s\n' "$out"; return 0; fi
    echo "FAIL: unexpected pgrep output for pgid=$pgid: $out" >&2
    return 2
  elif [ "$rc" -eq 1 ]; then
    printf '0\n'
    return 0
  else
    echo "FAIL: pgrep failed for pgid=$pgid (rc=$rc): $out" >&2
    return 2
  fi
}

XVFB_PID=""
EMOON_PGID=""
cleanup() {
  if [ -n "$EMOON_PGID" ] && kill -0 -"$EMOON_PGID" 2>/dev/null; then
    kill -TERM -"$EMOON_PGID" 2>/dev/null || true
    sleep 0.2
    kill -KILL -"$EMOON_PGID" 2>/dev/null || true
  fi
  if [ -n "$XVFB_PID" ] && kill -0 "$XVFB_PID" 2>/dev/null; then
    kill -TERM "$XVFB_PID" 2>/dev/null || true
  fi
}
trap cleanup EXIT

: > "$DISPLAY_FILE"
Xvfb -displayfd 3 -screen 0 1280x720x24 -ac +extension GLX +render -noreset 3>"$DISPLAY_FILE" >"$XVFB_LOG" 2>&1 &
XVFB_PID=$!
DISPLAY_NUM=""
for _ in $(seq 1 100); do
  if ! kill -0 "$XVFB_PID" 2>/dev/null; then
    echo "FAIL: Xvfb exited before advertising display number" >&2
    cat "$XVFB_LOG" >&2 || true
    exit 1
  fi
  if [ -s "$DISPLAY_FILE" ]; then
    DISPLAY_NUM="$(tr -d ' \r\n' < "$DISPLAY_FILE")"
    if [[ "$DISPLAY_NUM" =~ ^[0-9]+$ ]]; then break; fi
  fi
  sleep 0.1
done
if ! [[ "$DISPLAY_NUM" =~ ^[0-9]+$ ]]; then
  echo "FAIL: timed out waiting for Xvfb display allocation" >&2
  exit 1
fi
export DISPLAY=":$DISPLAY_NUM"
export LIBGL_ALWAYS_SOFTWARE="${LIBGL_ALWAYS_SOFTWARE:-1}"

if command -v xdpyinfo >/dev/null 2>&1; then
  X_READY=0
  for _ in $(seq 1 30); do
    if xdpyinfo -display "$DISPLAY" >/dev/null 2>&1; then X_READY=1; break; fi
    sleep 0.1
  done
  if [ "$X_READY" -ne 1 ]; then
    echo "FAIL: Xvfb display $DISPLAY did not accept connections" >&2
    exit 1
  fi
fi

{
  echo "display=$DISPLAY"
  echo "virtual_display=Xvfb"
  echo "libgl_always_software=$LIBGL_ALWAYS_SOFTWARE"
  echo "runner_command=bash scripts/run_emoon_x11_integration.sh $OUT_DIR"
  uname -a
} > "$META_FILE"

EMOON_BIN="${EMOON_BIN:-}"
if [ -z "$EMOON_BIN" ] || [ ! -x "$EMOON_BIN" ]; then
  moon build --target native cmd/emoon
  EMOON_BIN="_build/native/debug/build/cmd/emoon/emoon.exe"
  if [ ! -x "$EMOON_BIN" ]; then
    EMOON_BIN="$(find _build ../_build -name 'emoon.exe' -type f 2>/dev/null | head -n 1 || true)"
  fi
fi
if [ -z "$EMOON_BIN" ] || [ ! -x "$EMOON_BIN" ]; then
  echo "FAIL: could not locate built emoon executable" >&2
  exit 1
fi
echo "binary=$EMOON_BIN" >> "$META_FILE"

: > "$LOG_FILE"
EMOON_X11_PROBE=full setsid stdbuf -oL -eL "$EMOON_BIN" > "$LOG_FILE" 2>&1 &
EMOON_PID=$!
EMOON_PGID="$EMOON_PID"
echo "emoon_pid=$EMOON_PID" >> "$META_FILE"

wait_pattern() {
  local pattern="$1"
  local min_count="$2"
  local max_tenths="${3:-80}"
  local i=0
  while [ "$i" -lt "$max_tenths" ]; do
    local count=""
    count="$(grep -Ec "$pattern" "$LOG_FILE" 2>/dev/null || true)"
    if [ "${count:-0}" -ge "$min_count" ]; then return 0; fi
    if ! kill -0 "$EMOON_PID" 2>/dev/null; then return 1; fi
    sleep 0.1
    i=$((i + 1))
  done
  return 1
}

fail_step() {
  echo "FAIL: step '$1' timed out" >&2
  echo "--- probe log ---" >&2
  cat "$LOG_FILE" >&2 || true
  exit 1
}

wait_pattern "EMOON_X11_PROBE ready " 1 120 || fail_step "ready"
READY_LINE="$(grep -m1 'EMOON_X11_PROBE ready ' "$LOG_FILE")"
field() {
  local key="$1"
  printf '%s\n' "$READY_LINE" | sed -n "s/.* $key=\\([^ ]*\\).*/\\1/p"
}
SEND="$(field send)"
SEND_X="${SEND%,*}"
SEND_Y="${SEND#*,}"
OVERLAY="$(field overlay)"
OVERLAY_X="${OVERLAY%,*}"
OVERLAY_Y="${OVERLAY#*,}"
EDITOR="$(field editor)"
EDITOR_X="${EDITOR%,*}"
EDITOR_Y="${EDITOR#*,}"
SEND2="$(field send2)"
SEND2_X="${SEND2%,*}"
SEND2_Y="${SEND2#*,}"

WIN1=""
WIN2=""
for _ in $(seq 1 80); do
  WIN1=""
  WIN2=""
  for w in $(timeout 5s xdotool search --pid "$EMOON_PID" 2>/dev/null || true); do
    name="$(timeout 2s xdotool getwindowname "$w" 2>/dev/null || true)"
    if [ "$name" = "emoon-probe-main" ]; then WIN1="$w"; fi
    if [ "$name" = "emoon-probe-second" ]; then WIN2="$w"; fi
  done
  if [ -n "$WIN1" ] && [ -n "$WIN2" ]; then break; fi
  sleep 0.1
done
if [ -z "$WIN1" ] || [ -z "$WIN2" ]; then fail_step "x11 window discovery"; fi
if [ "$SEND_X" = "$SEND" ] || [ "$SEND_Y" = "" ]; then fail_step "ready layout fields"; fi
echo "x11_window1=$WIN1" >> "$META_FILE"
echo "x11_window2=$WIN2" >> "$META_FILE"
echo "ready_line=$READY_LINE" >> "$META_FILE"
# Both windows are created at (0,0) by the backend; move the second window so
# pointer clicks deterministically target the intended window.
timeout 5s xdotool windowmove "$WIN2" 450 0 2>/dev/null || true
sleep 0.1

send_click() {
  local win="$1" x="$2" y="$3"
  timeout 10s xdotool mousemove --window "$win" "$x" "$y" click 1
}

# 1-3: visible-position clicks on button, overlapping overlay, and editor.
timeout 5s xdotool windowfocus "$WIN1" 2>/dev/null || true
sleep 0.2
send_click "$WIN1" "$SEND_X" "$SEND_Y" || true
wait_pattern "EMOON_X11_PROBE click window=1 .* target=send scroll_y=0" 1 60 || fail_step "click send"
send_click "$WIN1" "$OVERLAY_X" "$OVERLAY_Y" || true
wait_pattern "EMOON_X11_PROBE click window=1 .* target=overlay" 1 60 || fail_step "click overlay"
send_click "$WIN1" "$EDITOR_X" "$EDITOR_Y" || true
wait_pattern "EMOON_X11_PROBE preedit window=1 phase=2 composing=true utf8_bytes=9" 1 60 || fail_step "preedit phase 2"
wait_pattern "EMOON_X11_PROBE click window=1 .* target=editor" 1 30 || fail_step "click editor"

# 4-5: key routing. Enter to the other window must not confirm w1's preedit.
timeout 5s xdotool windowfocus "$WIN2" 2>/dev/null || true
sleep 0.2
timeout 10s xdotool key --window "$WIN2" Return
wait_pattern "EMOON_X11_PROBE key window=2 .* plan=dispatch:Enter" 1 60 || fail_step "w2 enter"
timeout 5s xdotool windowfocus "$WIN1" 2>/dev/null || true
sleep 0.2
timeout 10s xdotool key --window "$WIN1" Return
wait_pattern "EMOON_X11_PROBE key window=1 .* plan=commit_preedit" 1 60 || fail_step "composing enter commit"
timeout 10s xdotool key --window "$WIN1" Return
wait_pattern "EMOON_X11_PROBE key window=1 .* plan=dispatch:Enter" 1 60 || fail_step "plain enter"

# 6-7: second preedit, Escape cancels only composition, then plain Esc x 2.
send_click "$WIN1" "$EDITOR_X" "$EDITOR_Y" || true
wait_pattern "EMOON_X11_PROBE preedit window=1 phase=3 composing=true utf8_bytes=12" 1 60 || fail_step "preedit phase 3"
timeout 10s xdotool key --window "$WIN1" Escape
wait_pattern "EMOON_X11_PROBE key window=1 .* plan=cancel_preedit" 1 60 || fail_step "composing escape cancel"
timeout 10s xdotool key --window "$WIN1" Escape
timeout 10s xdotool key --window "$WIN1" Escape
wait_pattern "EMOON_X11_PROBE key window=1 .* plan=dispatch:Escape" 2 60 || fail_step "plain escape x2"

# 8-10: wheel scroll, stale-coordinate click, and post-scroll visible click.
timeout 10s xdotool mousemove --window "$WIN1" 200 150 click 5 || true
wait_pattern "EMOON_X11_PROBE scroll window=1 .* y=40" 1 60 || fail_step "wheel scroll"
send_click "$WIN1" "$SEND_X" "$SEND_Y" || true
wait_pattern "EMOON_X11_PROBE click window=1 .* scroll_y=40" 1 60 || fail_step "old coordinate click"
SCROLLED_Y=$((SEND_Y - 40))
if [ "$SCROLLED_Y" -lt 0 ]; then SCROLLED_Y=0; fi
send_click "$WIN1" "$SEND_X" "$SCROLLED_Y" || true
wait_pattern "EMOON_X11_PROBE click window=1 x=$SEND_X y=$SCROLLED_Y target=send scroll_y=40" 1 60 || fail_step "post-scroll send click"

# 11-12: resize and click the still-visible button at the new size.
timeout 10s xdotool windowsize "$WIN1" 420 280 || true
wait_pattern "EMOON_X11_PROBE resized window=1 width=420 height=280" 1 60 || fail_step "resize"
send_click "$WIN1" "$SEND_X" "$SCROLLED_Y" || true
wait_pattern "EMOON_X11_PROBE click window=1 x=$SEND_X y=$SCROLLED_Y target=send scroll_y=40" 2 60 || fail_step "post-resize send click"

# 13: second window click isolation.
send_click "$WIN2" "$SEND2_X" "$SEND2_Y" || true
wait_pattern "EMOON_X11_PROBE click window=2 .* target=send2" 1 60 || fail_step "w2 click"

# Wait for probe completion (or failure marker).
DONE_MARK=""
for _ in $(seq 1 "$MAX_TICKS"); do
  if grep -q 'EMOON_X11_PROBE_PASS' "$LOG_FILE" 2>/dev/null; then DONE_MARK="pass"; break; fi
  if grep -q 'EMOON_X11_PROBE fail ' "$LOG_FILE" 2>/dev/null; then DONE_MARK="fail"; break; fi
  if ! kill -0 "$EMOON_PID" 2>/dev/null; then break; fi
  sleep 0.1
done
if [ "$DONE_MARK" != "pass" ]; then
  echo "FAIL: probe did not reach EMOON_X11_PROBE_PASS (marker='$DONE_MARK')" >&2
  cat "$LOG_FILE" >&2 || true
  exit 1
fi

EXIT_CODE=0
wait "$EMOON_PID" || EXIT_CODE=$?
LEFTOVER="$(count_pgid_processes "$EMOON_PGID")"
EMOON_PGID=""
echo "exit_code=$EXIT_CODE" >> "$META_FILE"
echo "leftover=$LEFTOVER" >> "$META_FILE"

moon run scripts/verify_emoon_x11_integration.mbtx -- \
  --log "$LOG_FILE" \
  --exit-code "$EXIT_CODE" \
  --leftover "$LEFTOVER" | tee "$VERIFIER_FILE"

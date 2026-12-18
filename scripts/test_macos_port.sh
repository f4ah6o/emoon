#!/usr/bin/env bash
# Phase 9 macOS arm64 regression runner for the Pure MoonBit packed-distribution
# port. Run from anywhere; paths are resolved relative to the worktree root.
#
# It runs, in order:
#   1. MoonBit native packed unit tests (format/compression/builder/platform/
#      extractor/executable/legacy/zstd)
#   2. MoonBit wasm-gc packed unit tests (format/compression/builder/executable/
#      legacy/zstd)
#   3. emoon-pack v2, emoon-unpack v2 and legacy-v1 end-to-end acceptance
#   4. electron virtual-module helper test and stage_electron_dist acceptance
#   5. macos_dsh_build acceptance (needs a built runtime)
#   6. Mach-O relink v2 acceptance (needs a built runtime; real AppKit windows)
#
# Missing optional dependencies are reported as SKIP with the reason, never as a
# pass. A suite that exits 0 without printing its expected PASS summary is
# treated as FAIL so that a test can never be counted as passing vacuously.
# Exit status is non-zero when any suite FAILs (SKIP alone does not fail).
set -u

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd -P)" || exit 2
cd "$REPO_ROOT" || exit 2

usage() {
  cat <<'EOF'
Usage: scripts/test_macos_port.sh [options]

Options:
  --runtime-build DIR    runtime build with relink/plan.json to use for
                         macos_dsh_build and Mach-O relink acceptance
                         (default: $EMOON_DSH_RUNTIME_BUILD, else the newest
                         complete runtime found under _build/check/*)
  --dsh-dir DIR          DeepSeek Harness checkout used to locate @electron/asar
                         (default: $EMOON_DSH_DIR, else <main checkout>/_build/check/dsh)
  --asar-module FILE     @electron/asar lib/asar.js (default: $EMOON_ASAR_MODULE,
                         else discovered under --dsh-dir)
  --packer FILE          emoon-pack executable (default: $EMOON_PACK_BIN, else
                         _build/native/release/build/cmd/emoon_pack/emoon_pack.exe)
  --probe FILE           emoon-unpack-probe executable (default: $EMOON_PROBE_BIN,
                         else _build/native/release/build/cmd/emoon_unpack_probe/emoon_unpack_probe.exe)
  --log-dir DIR          directory for per-suite logs and summary.json
                         (default: _build/check/test-macos-port/<UTC timestamp>)
  --skip-relink          do not run the Mach-O relink acceptance (reported SKIP)
  -h, --help             show this help

Environment (all optional; explicit paths still have to exist):
  EMOON_NODE             Node.js used to run the acceptance tests
                         (fallback: `node` on PATH, then the local vite-plus Node 26.15.1)
  MOON_HOME              passed through to `moon`
  EMOON_LIBNODE_DIR      used by scripts/stage_moonbit_zstd.sh when
                         _build/zstd-stage/lib/libzstd.a is missing
  EMOON_DSH_RUNTIME_BUILD / EMOON_DSH_DIR / EMOON_ASAR_MODULE / EMOON_PACK_BIN / EMOON_PROBE_BIN

The runner does not build the packer, probe or runtime. Missing dependencies are
SKIPped with an explicit reason; run scripts/stage_moonbit_zstd.sh and
`moon build --frozen --target native --release cmd/emoon_pack cmd/emoon_unpack_probe`,
or `EMOON_LIBNODE_DIR=... bash scripts/build_macos_runtime.sh <new-dir>` first.
EOF
}

die_usage() {
  printf 'test_macos_port: %s\n' "$1" >&2
  usage >&2
  exit 2
}

RUNTIME_BUILD="${EMOON_DSH_RUNTIME_BUILD:-}"
DSH_DIR="${EMOON_DSH_DIR:-}"
LOG_DIR=""
ASAR_MODULE="${EMOON_ASAR_MODULE:-}"
PACKER="${EMOON_PACK_BIN:-}"
PROBE="${EMOON_PROBE_BIN:-}"
RUN_RELINK=1

while [ "$#" -gt 0 ]; do
  case "$1" in
    --runtime-build)
      [ "$#" -ge 2 ] || die_usage "missing value for --runtime-build"
      RUNTIME_BUILD="$2"; shift 2 ;;
    --dsh-dir)
      [ "$#" -ge 2 ] || die_usage "missing value for --dsh-dir"
      DSH_DIR="$2"; shift 2 ;;
    --asar-module)
      [ "$#" -ge 2 ] || die_usage "missing value for --asar-module"
      ASAR_MODULE="$2"; shift 2 ;;
    --packer)
      [ "$#" -ge 2 ] || die_usage "missing value for --packer"
      PACKER="$2"; shift 2 ;;
    --probe)
      [ "$#" -ge 2 ] || die_usage "missing value for --probe"
      PROBE="$2"; shift 2 ;;
    --log-dir)
      [ "$#" -ge 2 ] || die_usage "missing value for --log-dir"
      LOG_DIR="$2"; shift 2 ;;
    --skip-relink)
      RUN_RELINK=0; shift ;;
    -h|--help)
      usage; exit 0 ;;
    *)
      die_usage "unknown argument: $1" ;;
  esac
done

PLATFORM="$(uname -s 2>/dev/null || echo unknown)"
ARCH="$(uname -m 2>/dev/null || echo unknown)"
OS_VERSION="$(sw_vers -productVersion 2>/dev/null || echo unknown)"
GIT_HEAD="$(git -C "$REPO_ROOT" rev-parse HEAD 2>/dev/null || true)"

abs_path() {
  # Resolve an existing path; otherwise print the path made absolute against $REPO_ROOT.
  if [ -e "$1" ]; then
    (cd "$(dirname "$1")" 2>/dev/null && printf '%s/%s\n' "$(pwd -P)" "$(basename "$1")")
  else
    case "$1" in
      /*) printf '%s\n' "$1" ;;
      *) printf '%s/%s\n' "$REPO_ROOT" "$1" ;;
    esac
  fi
}

# --- toolchain / dependency resolution --------------------------------------
NODE_BIN="${EMOON_NODE:-}"
if [ -z "$NODE_BIN" ]; then
  NODE_BIN="$(command -v node 2>/dev/null || true)"
fi
if [ -z "$NODE_BIN" ] && [ -n "${HOME:-}" ] &&
  [ -x "$HOME/.local/share/vite-plus/js_runtime/node/26.15.1/bin/node" ]; then
  NODE_BIN="$HOME/.local/share/vite-plus/js_runtime/node/26.15.1/bin/node"
fi
if [ -n "$NODE_BIN" ] && [ ! -x "$NODE_BIN" ]; then
  NODE_BIN=""
fi

MOON_BIN="$(command -v moon 2>/dev/null || true)"
if [ -z "$MOON_BIN" ] && [ -n "${HOME:-}" ] && [ -x "$HOME/.moon/bin/moon" ]; then
  MOON_BIN="$HOME/.moon/bin/moon"
fi
if [ -n "$MOON_BIN" ] && [ ! -x "$MOON_BIN" ]; then
  MOON_BIN=""
fi

PYTHON3_BIN="$(command -v python3 2>/dev/null || true)"

if [ -z "$PACKER" ]; then
  PACKER="$REPO_ROOT/_build/native/release/build/cmd/emoon_pack/emoon_pack.exe"
fi
if [ -z "$PROBE" ]; then
  PROBE="$REPO_ROOT/_build/native/release/build/cmd/emoon_unpack_probe/emoon_unpack_probe.exe"
fi
PACKER="$(abs_path "$PACKER")"
PROBE="$(abs_path "$PROBE")"

if [ -z "$DSH_DIR" ]; then
  GIT_COMMON="$(git -C "$REPO_ROOT" rev-parse --git-common-dir 2>/dev/null || true)"
  if [ -n "$GIT_COMMON" ]; then
    case "$GIT_COMMON" in
      /*) ;;
      *) GIT_COMMON="$REPO_ROOT/$GIT_COMMON" ;;
    esac
    MAIN_ROOT="$(cd "$(dirname "$GIT_COMMON")" 2>/dev/null && pwd -P || true)"
    if [ -n "$MAIN_ROOT" ] && [ -d "$MAIN_ROOT/_build/check/dsh" ]; then
      DSH_DIR="$MAIN_ROOT/_build/check/dsh"
    fi
  fi
fi
if [ -n "$DSH_DIR" ]; then
  DSH_DIR="$(abs_path "$DSH_DIR")"
fi

if [ -z "$ASAR_MODULE" ] && [ -n "$DSH_DIR" ] && [ -d "$DSH_DIR/node_modules" ]; then
  if [ -f "$DSH_DIR/node_modules/@electron/asar/lib/asar.js" ]; then
    ASAR_MODULE="$DSH_DIR/node_modules/@electron/asar/lib/asar.js"
  else
    for candidate in "$DSH_DIR"/node_modules/.pnpm/@electron+asar@*/node_modules/@electron/asar/lib/asar.js; do
      if [ -f "$candidate" ]; then
        ASAR_MODULE="$candidate"
        break
      fi
    done
  fi
fi
ASAR_BLOCK=""
if [ -z "$ASAR_MODULE" ]; then
  ASAR_BLOCK="@electron/asar module not found (set EMOON_ASAR_MODULE or pass --asar-module)"
elif [ ! -f "$ASAR_MODULE" ]; then
  ASAR_BLOCK="@electron/asar module does not exist: $ASAR_MODULE"
else
  ASAR_MODULE="$(abs_path "$ASAR_MODULE")"
fi

RUNTIME_EXE_REL="moon/native/release/build/cmd/emoon/emoon.exe"
RUNTIME_HELPER_REL="moon/native/release/build/cmd/emoon/emoon-open-dialog"
RUNTIME_PLAN_REL="relink/plan.json"
runtime_complete() {
  [ -n "$1" ] && [ -x "$1/$RUNTIME_EXE_REL" ] && [ -x "$1/$RUNTIME_HELPER_REL" ] && [ -f "$1/$RUNTIME_PLAN_REL" ]
}
RUNTIME_BLOCK=""
if [ -n "$RUNTIME_BUILD" ]; then
  RUNTIME_BUILD="$(abs_path "$RUNTIME_BUILD")"
  if ! runtime_complete "$RUNTIME_BUILD"; then
    RUNTIME_BLOCK="runtime build is incomplete: $RUNTIME_BUILD (need $RUNTIME_EXE_REL, $RUNTIME_HELPER_REL and $RUNTIME_PLAN_REL)"
  fi
else
  BEST_RUNTIME=""
  BEST_MTIME=0
  for candidate in "$REPO_ROOT"/_build/check/*; do
    [ -d "$candidate" ] || continue
    runtime_complete "$candidate" || continue
    mtime="$(stat -f %m "$candidate/$RUNTIME_EXE_REL" 2>/dev/null || echo 0)"
    case "$mtime" in ''|*[!0-9]*) mtime=0 ;; esac
    if [ -z "$BEST_RUNTIME" ] || [ "$mtime" -gt "$BEST_MTIME" ]; then
      BEST_RUNTIME="$candidate"
      BEST_MTIME="$mtime"
    fi
  done
  if [ -n "$BEST_RUNTIME" ]; then
    RUNTIME_BUILD="$BEST_RUNTIME"
  else
    RUNTIME_BLOCK="no complete runtime build found under _build/check/* (run scripts/build_macos_runtime.sh <new-dir>, or pass --runtime-build DIR)"
  fi
fi

PACKER_BLOCK=""
if [ ! -x "$PACKER" ]; then
  PACKER_BLOCK="emoon-pack executable not found: $PACKER (moon build --frozen --target native --release cmd/emoon_pack cmd/emoon_unpack_probe)"
fi
PROBE_BLOCK=""
if [ ! -x "$PROBE" ]; then
  PROBE_BLOCK="emoon-unpack-probe executable not found: $PROBE (moon build --frozen --target native --release cmd/emoon_pack cmd/emoon_unpack_probe)"
fi

if [ -z "$LOG_DIR" ]; then
  LOG_DIR="$REPO_ROOT/_build/check/test-macos-port/$(date -u +%Y%m%dT%H%M%SZ)"
fi
case "$LOG_DIR" in
  /*) ;;
  *) LOG_DIR="$REPO_ROOT/$LOG_DIR" ;;
esac
mkdir -p "$LOG_DIR" || { echo "test_macos_port: cannot create log directory $LOG_DIR" >&2; exit 2; }
LOG_DIR="$(cd "$LOG_DIR" && pwd -P)"
RESULTS="$LOG_DIR/results.tsv"
: > "$RESULTS"

echo "== macOS port regression =="
echo "repo:          $REPO_ROOT"
echo "git HEAD:      ${GIT_HEAD:-unknown}"
echo "host:          $PLATFORM $ARCH (macOS $OS_VERSION)"
echo "node:          ${NODE_BIN:-MISSING}"
echo "moon:          ${MOON_BIN:-MISSING}  (MOON_HOME=${MOON_HOME:-<unset>})"
echo "EMOON_LIBNODE_DIR=${EMOON_LIBNODE_DIR:-<unset>}"
echo "packer:        $PACKER"
echo "probe:         $PROBE"
echo "DSH checkout:  ${DSH_DIR:-<unset>}"
echo "asar module:   ${ASAR_MODULE:-MISSING}${ASAR_BLOCK:+ ($ASAR_BLOCK)}"
echo "runtime build: ${RUNTIME_BUILD:-<none>}${RUNTIME_BLOCK:+ ($RUNTIME_BLOCK)}"
echo "logs:          $LOG_DIR"
echo

# --- result recording --------------------------------------------------------
# TSV columns: id label status exit_code passed failed skipped log_file detail
record_result() {
  # $1 id, $2 label, $3 log file (absolute), $4 exit code
  local id="$1" label="$2" log="$3" rc="$4"
  local status="PASS" passed="-" failed="-" skipped="-" detail="" line=""
  [ "$rc" -eq 0 ] || status="FAIL"
  case "$id" in
    moon-native|moon-wasm)
      line="$(grep -oE 'Total tests: [0-9]+, passed: [0-9]+, failed: [0-9]+\.' "$log" 2>/dev/null | tail -n 1)"
      if [ -n "$line" ]; then
        passed="$(printf '%s\n' "$line" | sed -E 's/^Total tests: ([0-9]+), passed: ([0-9]+), failed: ([0-9]+)\.$/\2/')"
        failed="$(printf '%s\n' "$line" | sed -E 's/^Total tests: ([0-9]+), passed: ([0-9]+), failed: ([0-9]+)\.$/\3/')"
        skipped="0"
        if [ "$status" = "PASS" ] && [ "$passed" -eq 0 ] && [ "$failed" -eq 0 ]; then
          status="FAIL"
          detail="moon test reported zero tests; refusing to count as a pass"
        fi
        # A nonzero failed count is a failure even if the command somehow exited 0.
        if [ "$failed" -gt 0 ]; then status="FAIL"; fi
      else
        [ "$status" = "PASS" ] && { status="FAIL"; detail="moon test PASS summary line missing"; }
      fi
      ;;
    emoon-pack-v2|emoon-unpack-v2|emoon-legacy-v1)
      line="$(grep -oE 'PASS [^:]+: [0-9]+ passed, [0-9]+ failed, [0-9]+ skipped' "$log" 2>/dev/null | tail -n 1)"
      if [ -n "$line" ]; then
        passed="$(printf '%s\n' "$line" | sed -E 's/.*: ([0-9]+) passed, ([0-9]+) failed, ([0-9]+) skipped$/\1/')"
        failed="$(printf '%s\n' "$line" | sed -E 's/.*: ([0-9]+) passed, ([0-9]+) failed, ([0-9]+) skipped$/\2/')"
        skipped="$(printf '%s\n' "$line" | sed -E 's/.*: ([0-9]+) passed, ([0-9]+) failed, ([0-9]+) skipped$/\3/')"
        if [ "$failed" -gt 0 ]; then status="FAIL"; fi
        if [ "$status" = "PASS" ] && [ "$passed" -eq 0 ]; then
          status="FAIL"
          detail="acceptance printed zero passed items; refusing to count as a pass"
        fi
      else
        [ "$status" = "PASS" ] && { status="FAIL"; detail="acceptance PASS summary line missing"; }
      fi
      ;;
    macho-relink-v2)
      line="$(grep -oE 'PASS \([0-9]+ checks\)' "$log" 2>/dev/null | tail -n 1)"
      if [ -n "$line" ]; then
        passed="$(printf '%s\n' "$line" | sed -E 's/^PASS \(([0-9]+) checks\)$/\1/')"
        failed="0"
        skipped="0"
        if [ "$status" = "PASS" ] && [ "$passed" -eq 0 ]; then
          status="FAIL"
          detail="relink acceptance reported zero checks; refusing to count as a pass"
        fi
      else
        [ "$status" = "PASS" ] && { status="FAIL"; detail="relink PASS summary line missing"; }
      fi
      ;;
    stage-electron-dist)
      line="$(grep -c 'stage_electron_dist acceptance PASS' "$log" 2>/dev/null || true)"
      if [ "${line:-0}" -eq 0 ] && [ "$status" = "PASS" ]; then
        status="FAIL"
        detail="stage_electron_dist acceptance PASS line missing"
      fi
      ;;
    electron-virtual-module)
      line="$(grep -c 'PASS' "$log" 2>/dev/null || true)"
      if [ "${line:-0}" -eq 0 ] && [ "$status" = "PASS" ]; then
        status="FAIL"
        detail="electron_virtual_module printed no PASS line"
      fi
      if [ "$status" = "PASS" ]; then
        detail="$line PASS lines (assertion script; no per-check summary)"
      fi
      ;;
    macos-dsh-build)
      if grep -q 'macos_dsh_build test skipped:' "$log" 2>/dev/null; then
        status="SKIP"
        detail="$(grep -m 1 'macos_dsh_build test skipped:' "$log" | sed 's/^macos_dsh_build test skipped: //')"
      else
        line="$(grep -c 'macos_dsh_build acceptance PASS' "$log" 2>/dev/null || true)"
        if [ "${line:-0}" -eq 0 ] && [ "$status" = "PASS" ]; then
          status="FAIL"
          detail="macos_dsh_build acceptance PASS line missing"
        fi
      fi
      ;;
  esac

  local log_name
  log_name="$(basename "$log")"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
    "$id" "$label" "$status" "$rc" "$passed" "$failed" "$skipped" "$log_name" "$detail" >> "$RESULTS"
  printf '    -> %s (exit %s; passed=%s failed=%s skipped=%s)%s\n' \
    "$status" "$rc" "$passed" "$failed" "$skipped" "${detail:+ - $detail}"
  if [ "$status" = "FAIL" ]; then
    printf '    --- last 25 log lines (%s) ---\n' "$log_name"
    tail -n 25 "$log" | sed 's/^/    | /'
    printf '    --- end %s ---\n' "$log_name"
  fi
}

record_skip() {
  # $1 id, $2 label, $3 reason
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "SKIP" "-" "-" "-" "-" "-" "$3" >> "$RESULTS"
  printf '==> [%s] %s\n    -> SKIP - %s\n' "$1" "$2" "$3"
}

run_suite() {
  # $1 id, $2 label, $3 log basename, rest: command
  local id="$1" label="$2" log_name="$3"
  shift 3
  local log="$LOG_DIR/$log_name" rc=0
  printf '==> [%s] %s\n' "$id" "$label"
  "$@" > "$log" 2>&1 || rc=$?
  record_result "$id" "$label" "$log" "$rc"
}

# --- 0. zstd staging for direct moon native test linking ---------------------
NATIVE_BLOCK=""
if [ -z "$MOON_BIN" ]; then
  NATIVE_BLOCK="moon executable not found (install MoonBit or add ~/.moon/bin to PATH)"
elif ! /usr/bin/lipo "$REPO_ROOT/_build/zstd-stage/lib/libzstd.a" -verify_arch arm64 >/dev/null 2>&1; then
  STAGE_LOG="$LOG_DIR/00-stage-zstd.log"
  if bash "$REPO_ROOT/scripts/stage_moonbit_zstd.sh" > "$STAGE_LOG" 2>&1; then
    echo "staged libzstd.a: $(tail -n 1 "$STAGE_LOG")"
  elif [ -n "${EMOON_LIBNODE_DIR:-}" ]; then
    # An explicitly configured libnode stage failed validation: run the native
    # suite anyway so its compiler/link failure is recorded as a real FAIL.
    echo "warning: zstd staging failed with EMOON_LIBNODE_DIR set; native tests will report the link failure"
    cat "$STAGE_LOG" | tail -n 5 | sed 's/^/    | /'
  else
    NATIVE_BLOCK="libzstd.a is not staged at _build/zstd-stage/lib/libzstd.a; set EMOON_LIBNODE_DIR to a staged Darwin arm64 libnode (with lib/libzstd.a) or run scripts/stage_moonbit_zstd.sh, then rerun"
  fi
fi

# --- 1/2. MoonBit native and wasm-gc packed unit tests -----------------------
NATIVE_PACKAGES="-p packed/format -p packed/compression -p packed/builder -p packed/platform -p packed/extractor -p packed/executable -p packed/legacy -p packed/zstd"
WASM_PACKAGES="-p packed/format -p packed/compression -p packed/builder -p packed/executable -p packed/legacy -p packed/zstd"

if [ -n "$NATIVE_BLOCK" ]; then
  record_skip "moon-native" "MoonBit native packed unit tests" "$NATIVE_BLOCK"
else
  # shellcheck disable=SC2086
  run_suite "moon-native" "MoonBit native packed unit tests" "01-moon-native.log" \
    "$MOON_BIN" test --frozen --target native $NATIVE_PACKAGES
fi
if [ -z "$MOON_BIN" ]; then
  record_skip "moon-wasm" "MoonBit wasm-gc packed unit tests" "moon executable not found (install MoonBit or add ~/.moon/bin to PATH)"
else
  # shellcheck disable=SC2086
  run_suite "moon-wasm" "MoonBit wasm-gc packed unit tests" "02-moon-wasm.log" \
    "$MOON_BIN" test --frozen --target wasm-gc $WASM_PACKAGES
fi

# --- 3. pack / unpack / legacy e2e -------------------------------------------
NODE_BLOCK="Node.js not found (set EMOON_NODE or add node to PATH)"
if [ -z "$NODE_BIN" ]; then
  record_skip "emoon-pack-v2" "emoon-pack v2 acceptance" "$NODE_BLOCK"
elif [ -z "$PYTHON3_BIN" ]; then
  record_skip "emoon-pack-v2" "emoon-pack v2 acceptance" "python3 not found on PATH (required for independent verification)"
elif [ -n "$PACKER_BLOCK" ]; then
  record_skip "emoon-pack-v2" "emoon-pack v2 acceptance" "$PACKER_BLOCK"
else
  run_suite "emoon-pack-v2" "emoon-pack v2 acceptance" "03-emoon-pack-v2.log" \
    "$NODE_BIN" tests/acceptance/emoon_pack_v2.mjs "$PACKER"
fi

if [ -z "$NODE_BIN" ]; then
  record_skip "emoon-unpack-v2" "emoon-unpack v2 acceptance" "$NODE_BLOCK"
elif [ -n "$PACKER_BLOCK" ]; then
  record_skip "emoon-unpack-v2" "emoon-unpack v2 acceptance" "$PACKER_BLOCK"
elif [ -n "$PROBE_BLOCK" ]; then
  record_skip "emoon-unpack-v2" "emoon-unpack v2 acceptance" "$PROBE_BLOCK"
else
  run_suite "emoon-unpack-v2" "emoon-unpack v2 acceptance" "04-emoon-unpack-v2.log" \
    "$NODE_BIN" tests/acceptance/emoon_unpack_v2.mjs "$PACKER" "$PROBE"
fi

if [ -z "$NODE_BIN" ]; then
  record_skip "emoon-legacy-v1" "emoon legacy v1 acceptance" "$NODE_BLOCK"
elif [ -n "$PROBE_BLOCK" ]; then
  record_skip "emoon-legacy-v1" "emoon legacy v1 acceptance" "$PROBE_BLOCK"
else
  run_suite "emoon-legacy-v1" "emoon legacy v1 acceptance" "05-emoon-legacy-v1.log" \
    "$NODE_BIN" tests/acceptance/emoon_legacy_v1.mjs "$PROBE"
fi

# --- 4. helper / staging acceptance ------------------------------------------
if [ -z "$NODE_BIN" ]; then
  record_skip "electron-virtual-module" "electron virtual module helper acceptance" "$NODE_BLOCK"
else
  run_suite "electron-virtual-module" "electron virtual module helper acceptance" "06-electron-virtual-module.log" \
    "$NODE_BIN" tests/acceptance/electron_virtual_module.mjs
fi

if [ -z "$NODE_BIN" ]; then
  record_skip "stage-electron-dist" "stage_electron_dist acceptance" "$NODE_BLOCK"
elif [ -n "$ASAR_BLOCK" ]; then
  record_skip "stage-electron-dist" "stage_electron_dist acceptance" "$ASAR_BLOCK"
else
  run_suite "stage-electron-dist" "stage_electron_dist acceptance" "07-stage-electron-dist.log" \
    "$NODE_BIN" tests/acceptance/stage_electron_dist.mjs "$ASAR_MODULE"
fi

# --- 5. macOS DSH build acceptance (synthetic .app, real runtime/relinker) ---
if [ -z "$NODE_BIN" ]; then
  record_skip "macos-dsh-build" "macos_dsh_build acceptance" "$NODE_BLOCK"
elif [ "$PLATFORM" != "Darwin" ] || [ "$ARCH" != "arm64" ]; then
  record_skip "macos-dsh-build" "macos_dsh_build acceptance" "requires native macOS arm64"
elif [ -n "$RUNTIME_BLOCK" ]; then
  record_skip "macos-dsh-build" "macos_dsh_build acceptance" "$RUNTIME_BLOCK"
elif [ -n "$ASAR_BLOCK" ]; then
  record_skip "macos-dsh-build" "macos_dsh_build acceptance" "$ASAR_BLOCK"
elif [ -n "$PACKER_BLOCK" ]; then
  record_skip "macos-dsh-build" "macos_dsh_build acceptance" "$PACKER_BLOCK"
elif [ -n "$PROBE_BLOCK" ]; then
  record_skip "macos-dsh-build" "macos_dsh_build acceptance" "$PROBE_BLOCK"
else
  run_suite "macos-dsh-build" "macos_dsh_build acceptance" "08-macos-dsh-build.log" \
    env EMOON_DSH_RUNTIME_BUILD="$RUNTIME_BUILD" EMOON_ASAR_MODULE="$ASAR_MODULE" \
    "$NODE_BIN" tests/acceptance/macos_dsh_build.mjs "$ASAR_MODULE"
fi

# --- 6. Mach-O relink v2 acceptance (real AppKit window fixture) -------------
if [ "$RUN_RELINK" -eq 0 ]; then
  record_skip "macho-relink-v2" "Mach-O relink v2 acceptance" "disabled by --skip-relink"
elif [ -z "$NODE_BIN" ]; then
  record_skip "macho-relink-v2" "Mach-O relink v2 acceptance" "$NODE_BLOCK"
elif [ "$PLATFORM" != "Darwin" ] || [ "$ARCH" != "arm64" ]; then
  record_skip "macho-relink-v2" "Mach-O relink v2 acceptance" "requires native macOS arm64"
elif [ -n "$RUNTIME_BLOCK" ]; then
  record_skip "macho-relink-v2" "Mach-O relink v2 acceptance" "$RUNTIME_BLOCK"
elif [ -n "$PACKER_BLOCK" ]; then
  record_skip "macho-relink-v2" "Mach-O relink v2 acceptance" "$PACKER_BLOCK"
elif [ -n "$PROBE_BLOCK" ]; then
  record_skip "macho-relink-v2" "Mach-O relink v2 acceptance" "$PROBE_BLOCK"
else
  mkdir -p "$LOG_DIR/relink-out"
  run_suite "macho-relink-v2" "Mach-O relink v2 acceptance" "09-macho-relink-v2.log" \
    "$NODE_BIN" tests/acceptance/emoon_macho_relink_v2.mjs \
      --runtime "$RUNTIME_BUILD/$RUNTIME_EXE_REL" \
      --plan "$RUNTIME_BUILD/$RUNTIME_PLAN_REL" \
      --packer "$PACKER" \
      --probe "$PROBE" \
      --out "$LOG_DIR/relink-out/emoon" \
      --evidence "$LOG_DIR/macho-relink-v2.evidence.json"
fi

# --- summary -----------------------------------------------------------------
echo
echo "===== summary ===== $(git -C "$REPO_ROOT" rev-parse --short HEAD 2>/dev/null || true) on $PLATFORM $ARCH (macOS $OS_VERSION)"
awk -F '\t' '
function pad(s, n,   r) { r = s; while (length(r) < n) r = r " "; return r }
BEGIN {
  print pad("suite", 24) pad("status", 8) pad("passed/failed/skipped", 24) "label / detail"
}
{
  status = $3
  if ($5 ~ /^[0-9]+$/ && $6 ~ /^[0-9]+$/ && $7 ~ /^[0-9]+$/) {
    counts = $5 "/" $6 "/" $7
    tp += $5; tf += $6; ts += $7; counted += 1
  } else {
    counts = "n/a"
  }
  extra = $2
  if ($9 != "") extra = extra " - " $9
  print pad($1, 24) pad(status, 8) pad(counts, 24) extra
  if (status == "PASS") pass += 1
  else if (status == "FAIL") fail += 1
  else if (status == "SKIP") skip += 1
  else other += 1
}
END {
  total = pass + fail + skip + other
  print ""
  print "Suites: " total " total, " pass+0 " PASS, " fail+0 " FAIL, " skip+0 " SKIP"
  print "Counted test items (suites that report numeric counts): " tp+0 " passed, " tf+0 " failed, " ts+0 " skipped across " counted+0 " suites"
  if (fail + other > 0) exit 1
  exit 0
}' "$RESULTS"
SUMMARY_RC=$?

# Machine-readable summary next to the logs (best effort when Node is present).
if [ -n "$NODE_BIN" ]; then
  "$NODE_BIN" - "$RESULTS" "$LOG_DIR/summary.json" \
    "$REPO_ROOT" "${GIT_HEAD:-}" "$PLATFORM" "$ARCH" "$OS_VERSION" \
    "${NODE_BIN:-}" "${MOON_BIN:-}" "${MOON_HOME:-}" "${EMOON_LIBNODE_DIR:-}" \
    "${ASAR_MODULE:-}" "${DSH_DIR:-}" "${RUNTIME_BUILD:-}" "$PACKER" "$PROBE" "${PYTHON3_BIN:-}" "$RUN_RELINK" <<'NODE' || true
const fs = require('node:fs')
const [resultsPath, outPath, repoRoot, gitHead, platform, arch, osVersion,
  nodeBin, moonBin, moonHome, emoonLibnodeDir, asarModule, dshDir, runtimeBuild,
  packer, probe, python3, runRelink] = process.argv.slice(2)
const opt = value => (value === '' || value === undefined ? null : value)
const num = value => (/^[0-9]+$/.test(value) ? Number(value) : null)
const suites = fs.readFileSync(resultsPath, 'utf8').split('\n').filter(Boolean).map(line => {
  const [id, label, status, exitCode, passed, failed, skipped, logFile, detail] = line.split('\t')
  return {
    id, label, status,
    exit_code: num(exitCode),
    passed: num(passed), failed: num(failed), skipped: num(skipped),
    log: logFile === '-' ? null : logFile,
    detail: opt(detail),
  }
})
const count = status => suites.filter(suite => suite.status === status).length
const numeric = suites.filter(suite => suite.passed !== null && suite.failed !== null && suite.skipped !== null)
const sum = key => numeric.reduce((total, suite) => total + suite[key], 0)
const summary = {
  schema: 'emoon.macos-port-test-run',
  version: 1,
  generated_at: new Date().toISOString(),
  platform: { os: platform, arch, os_version: osVersion },
  repository: { root: repoRoot, git_head: opt(gitHead) },
  environment: {
    node: opt(nodeBin), moon: opt(moonBin), moon_home: opt(moonHome),
    emoon_libnode_dir: opt(emoonLibnodeDir), asar_module: opt(asarModule),
    dsh_dir: opt(dshDir), runtime_build: opt(runtimeBuild),
    packer: opt(packer), probe: opt(probe), python3: opt(python3),
    relink_enabled: runRelink === '1',
  },
  suites,
  totals: {
    suites: {
      total: suites.length,
      passed: count('PASS'), failed: count('FAIL'), skipped: count('SKIP'),
    },
    counted_tests: {
      passed: sum('passed'), failed: sum('failed'), skipped: sum('skipped'),
      suites_reporting_counts: numeric.length,
    },
  },
}
fs.writeFileSync(outPath, `${JSON.stringify(summary, null, 2)}\n`)
NODE
fi

echo
echo "Logs: $LOG_DIR"
if [ -f "$LOG_DIR/summary.json" ]; then
  echo "Summary JSON: $LOG_DIR/summary.json"
else
  echo "Summary JSON: not written (Node.js unavailable)"
fi
exit "$SUMMARY_RC"

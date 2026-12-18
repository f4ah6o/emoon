#!/usr/bin/env bash
# Build the single-file macOS arm64 DeepSeek Harness executable:
#   stage packaged .app resources -> emoon-pack image -> relink/adhoc-sign/verify.
# The DSH checkout is never modified; packaging output stays in its ignored
# .desktop-build directory. The final output is one self-extracting Mach-O.
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: scripts/build_macos_dsh.sh --dsh-dir /path/to/deepseek-harness --out ./dist/dsh [options]

Required:
  --dsh-dir DIR          deepseek-harness checkout (apps/desktop/package.json present)
  --out FILE             final single-file executable (atomically replaced)

Options:
  --runtime-build DIR    reuse/build the Phase7 runtime build with relink/plan.json
                         (default: <repo>/_build/check/phase7-macos-dsh-runtime)
  --app PATH             use an already packaged .app bundle or Contents/Resources
                         instead of the DSH unsigned-artifacts directory
  --compression MODE     deflate (default) or store
  --level N              deflate level 0-9 (default: 6)
  --asar-module FILE     @electron/asar module used by the staging script
  --verify-input-hashes  re-hash every relink input before linking
  --metadata FILE        write a JSON build evidence record
  -h, --help             show this help

Without --app, the script reuses
  <dsh-dir>/apps/desktop/.desktop-build/targets/mac-arm64/unsigned-artifacts/mac-arm64/DeepSeek Harness.app
and runs `pnpm run package:mac:arm64:unsigned -- --dir` in apps/desktop only
when that packaging output is absent. Packaging needs pnpm and network/caches;
the final executable needs none of Node, pnpm, MoonBit, Electron, or the DSH checkout.
EOF
}

usage_error() {
  printf 'build_macos_dsh: %s\n' "$1" >&2
  usage >&2
  exit 2
}

die() {
  printf 'build_macos_dsh: %s\n' "$1" >&2
  exit 1
}

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd -P)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd -P)"

DSH_DIR=""
OUT=""
RUNTIME_BUILD=""
APP_OVERRIDE=""
COMPRESSION="deflate"
LEVEL="6"
ASAR_MODULE=""
METADATA=""
VERIFY_HASHES=0
ORIGINAL_ARGS=("$@")
T_START=$SECONDS
SCRIPT_STARTED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

while [ "$#" -gt 0 ]; do
  case "$1" in
    --dsh-dir)
      [ "$#" -ge 2 ] || usage_error "missing value for --dsh-dir"
      DSH_DIR="$2"; shift 2 ;;
    --out)
      [ "$#" -ge 2 ] || usage_error "missing value for --out"
      OUT="$2"; shift 2 ;;
    --runtime-build)
      [ "$#" -ge 2 ] || usage_error "missing value for --runtime-build"
      RUNTIME_BUILD="$2"; shift 2 ;;
    --app)
      [ "$#" -ge 2 ] || usage_error "missing value for --app"
      APP_OVERRIDE="$2"; shift 2 ;;
    --compression)
      [ "$#" -ge 2 ] || usage_error "missing value for --compression"
      COMPRESSION="$2"; shift 2 ;;
    --level)
      [ "$#" -ge 2 ] || usage_error "missing value for --level"
      LEVEL="$2"; shift 2 ;;
    --asar-module)
      [ "$#" -ge 2 ] || usage_error "missing value for --asar-module"
      ASAR_MODULE="$2"; shift 2 ;;
    --metadata)
      [ "$#" -ge 2 ] || usage_error "missing value for --metadata"
      METADATA="$2"; shift 2 ;;
    --verify-input-hashes)
      VERIFY_HASHES=1; shift ;;
    -h|--help)
      usage; exit 0 ;;
    *)
      usage_error "unknown argument: $1" ;;
  esac
done

[ -n "$DSH_DIR" ] || usage_error "--dsh-dir is required"
[ -n "$OUT" ] || usage_error "--out is required"
case "$COMPRESSION" in deflate|store) ;; *) usage_error "--compression must be deflate or store" ;; esac
case "$LEVEL" in ''|*[!0-9]*) usage_error "--level must be an integer 0-9" ;; esac
[ "${#LEVEL}" -eq 1 ] && [ "$LEVEL" -le 9 ] || usage_error "--level must be an integer 0-9"

NODE_BIN="${EMOON_NODE:-}"
if [ -z "$NODE_BIN" ]; then
  NODE_BIN="$(command -v node 2>/dev/null || true)"
fi
if [ -z "$NODE_BIN" ] && [ -n "${HOME:-}" ] &&
  [ -x "$HOME/.local/share/vite-plus/js_runtime/node/26.15.1/bin/node" ]; then
  NODE_BIN="$HOME/.local/share/vite-plus/js_runtime/node/26.15.1/bin/node"
fi
[ -n "$NODE_BIN" ] && [ -x "$NODE_BIN" ] || die "Node is required at build time to run the staging and relink front-ends; set EMOON_NODE"

abs_path() {
  "$NODE_BIN" -e 'console.log(require("node:path").resolve(process.argv[1]))' "$1"
}

DSH_DIR="$(abs_path "$DSH_DIR")"
OUT="$(abs_path "$OUT")"
OUT_PARENT="$(dirname "$OUT")"
[ -d "$DSH_DIR" ] || die "DSH directory not found: $DSH_DIR"

TMP_PARENT="${TMPDIR:-/tmp}"
TMP_PARENT="${TMP_PARENT%/}"
[ -d "$TMP_PARENT" ] || TMP_PARENT="/tmp"
TMP_ROOT="$(mktemp -d "$TMP_PARENT/emoon-dsh-stage.XXXXXX")"

cleanup() {
  local status=$?
  trap - EXIT INT TERM HUP
  if [ -n "${TMP_ROOT:-}" ] && [ -d "$TMP_ROOT" ]; then
    rm -rf "$TMP_ROOT"
  fi
  exit "$status"
}
trap cleanup EXIT INT TERM HUP

# --- Phase7 runtime: bare emoon + adjacent helper + relink plan ---------------
if [ -z "$RUNTIME_BUILD" ]; then
  RUNTIME_BUILD="$REPO_ROOT/_build/check/phase7-macos-dsh-runtime"
fi
RUNTIME_BUILD="$(abs_path "$RUNTIME_BUILD")"
RUNTIME_EXE="$RUNTIME_BUILD/moon/native/release/build/cmd/emoon/emoon.exe"
HELPER_SOURCE="$RUNTIME_BUILD/moon/native/release/build/cmd/emoon/emoon-open-dialog"
PLAN="$RUNTIME_BUILD/relink/plan.json"
if [ ! -x "$RUNTIME_EXE" ] || [ ! -x "$HELPER_SOURCE" ] || [ ! -f "$PLAN" ]; then
  [ ! -e "$RUNTIME_BUILD" ] || die "runtime build directory exists but is incomplete: $RUNTIME_BUILD"
  [ -n "${EMOON_LIBNODE_DIR:-}" ] || die "runtime build not found; set EMOON_LIBNODE_DIR to the staged Darwin arm64 static libnode so scripts/build_macos_runtime.sh can build $RUNTIME_BUILD"
  printf 'build_macos_dsh: building runtime into %s\n' "$RUNTIME_BUILD" >&2
  EMOON_NODE="$NODE_BIN" bash "$REPO_ROOT/scripts/build_macos_runtime.sh" "$RUNTIME_BUILD" >&2
fi
# Reject an older runtime whose embedded Electron module still only looks next
# to process.execPath: the packaged helper lives under resources/helpers. The
# embedded JS is not a plain string in the Mach-O, so compare build times.
HELPER_SOURCE_FILE="$REPO_ROOT/electron_v2/electron_module_js.mbt"
if [ -f "$HELPER_SOURCE_FILE" ]; then
  runtime_mtime="$(stat -f %m "$RUNTIME_EXE")"
  helper_source_mtime="$(stat -f %m "$HELPER_SOURCE_FILE")"
  if [ "$runtime_mtime" -lt "$helper_source_mtime" ]; then
    die "runtime executable predates electron_v2/electron_module_js.mbt packaged helper resolution; rebuild it with scripts/build_macos_runtime.sh"
  fi
fi

PACKER="$REPO_ROOT/_build/native/release/build/cmd/emoon_pack/emoon_pack.exe"
PROBE="$REPO_ROOT/_build/native/release/build/cmd/emoon_unpack_probe/emoon_unpack_probe.exe"
if [ ! -x "$PACKER" ] || [ ! -x "$PROBE" ]; then
  MOON_BIN="$(command -v moon 2>/dev/null || true)"
  if [ -z "$MOON_BIN" ] && [ -x "${HOME:-}/.moon/bin/moon" ]; then MOON_BIN="$HOME/.moon/bin/moon"; fi
  [ -n "$MOON_BIN" ] || die "emoon-pack/emoon-unpack-probe are missing and moon is not available to build them"
  # The packer/probe MoonBit link needs _build/zstd-stage/lib/libzstd.a.
  # Stage from EMOON_LIBNODE_DIR when set, otherwise reuse a valid existing
  # staging link; fail clearly when neither is available.
  bash "$REPO_ROOT/scripts/stage_moonbit_zstd.sh" >&2
  printf 'build_macos_dsh: building emoon-pack and emoon-unpack-probe\n' >&2
  (cd "$REPO_ROOT" && "$MOON_BIN" build --target native --release cmd/emoon_pack cmd/emoon_unpack_probe >&2)
fi
[ -x "$PACKER" ] || die "emoon-pack binary not found or not executable: $PACKER"
[ -x "$PROBE" ] || die "emoon-unpack-probe binary not found or not executable: $PROBE"

# --- Locate (or create) the DSH packaged .app --------------------------------
PACKAGED_NOW=0
PACKAGE_COMMAND=""
if [ -n "$APP_OVERRIDE" ]; then
  APP_PATH="$(abs_path "$APP_OVERRIDE")"
  [ -e "$APP_PATH" ] || die "packaged app not found: $APP_PATH"
else
  APP_PATH="$DSH_DIR/apps/desktop/.desktop-build/targets/mac-arm64/unsigned-artifacts/mac-arm64/DeepSeek Harness.app"
  if [ ! -d "$APP_PATH" ]; then
    [ -f "$DSH_DIR/apps/desktop/package.json" ] || die "not a deepseek-harness checkout (missing apps/desktop/package.json): $DSH_DIR"
    PNPM_BIN="${DSH_PNPM:-}"
    if [ -z "$PNPM_BIN" ]; then PNPM_BIN="$(command -v pnpm 2>/dev/null || true)"; fi
    if [ -z "$PNPM_BIN" ] && [ -x "$DSH_DIR/apps/desktop/node_modules/.bin/pnpm" ]; then
      PNPM_BIN="$DSH_DIR/apps/desktop/node_modules/.bin/pnpm"
    fi
    [ -n "$PNPM_BIN" ] || die "packaged app is absent and pnpm is not available to run package:mac:arm64:unsigned -- --dir"
    PACKAGE_COMMAND="pnpm run package:mac:arm64:unsigned -- --dir"
    PACKAGE_LOG="$TMP_ROOT/package.log"
    printf 'build_macos_dsh: %s (in %s)\n' "$PACKAGE_COMMAND" "$DSH_DIR/apps/desktop" >&2
    set +e
    (
      cd "$DSH_DIR/apps/desktop" &&
      PATH="$(dirname "$NODE_BIN"):$DSH_DIR/apps/desktop/node_modules/.bin:$PATH" \
        "$PNPM_BIN" run package:mac:arm64:unsigned -- --dir
    ) >"$PACKAGE_LOG" 2>&1
    package_status=$?
    set -e
    if [ "$package_status" -ne 0 ]; then
      tail -n 80 "$PACKAGE_LOG" >&2 || true
      if [ -n "$METADATA" ]; then
        mkdir -p "$(dirname "$(abs_path "$METADATA")")" 2>/dev/null || true
        cp "$PACKAGE_LOG" "$(abs_path "$METADATA").package.log" 2>/dev/null || true
      fi
      die "DSH packaging failed (exit $package_status); full log: ${METADATA:+$(abs_path "$METADATA").package.log}"
    fi
    if [ -n "$METADATA" ]; then
      cp "$PACKAGE_LOG" "$(abs_path "$METADATA").package.log" 2>/dev/null || true
    fi
    PACKAGED_NOW=1
    [ -d "$APP_PATH" ] || die "DSH packaging succeeded but did not produce $APP_PATH"
  fi
fi

# --- @electron/asar module used to materialize app.asar -----------------------
if [ -z "$ASAR_MODULE" ]; then
  ASAR_MODULE="$("$NODE_BIN" -e '
    const fs = require("node:fs"), path = require("node:path");
    const root = process.argv[1];
    const direct = path.join(root, "node_modules/@electron/asar/lib/asar.js");
    if (fs.existsSync(direct)) { console.log(direct); process.exit(0); }
    const pnpm = path.join(root, "node_modules/.pnpm");
    if (fs.existsSync(pnpm)) {
      for (const name of fs.readdirSync(pnpm).sort()) {
        if (!name.startsWith("@electron+asar@")) continue;
        const candidate = path.join(pnpm, name, "node_modules/@electron/asar/lib/asar.js");
        if (fs.existsSync(candidate)) { console.log(candidate); break; }
      }
    }
  ' "$DSH_DIR" 2>/dev/null || true)"
fi
if [ -z "$ASAR_MODULE" ] || [ ! -f "$ASAR_MODULE" ]; then
  die "@electron/asar module not found under $DSH_DIR; pass --asar-module /path/to/@electron/asar/lib/asar.js"
fi
ASAR_MODULE="$(abs_path "$ASAR_MODULE")"

# --- Stage Resources -> distribution root ------------------------------------
STAGE_DIR="$TMP_ROOT/distribution"
STAGE_METADATA="$TMP_ROOT/stage-metadata.json"
printf 'build_macos_dsh: staging packaged resources with helper %s\n' "$HELPER_SOURCE" >&2
T_STAGE_START=$SECONDS
"$NODE_BIN" "$REPO_ROOT/scripts/stage_electron_dist.mjs" \
  --dir "$APP_PATH" --out "$STAGE_DIR" --asar "$ASAR_MODULE" \
  --platform macos --helper "$HELPER_SOURCE" --metadata "$STAGE_METADATA" >&2
STAGE_SECONDS=$((SECONDS - T_STAGE_START))

# --- Pack image, relink, ad-hoc sign, strict verify, probe, atomic publish -----
mkdir -p "$OUT_PARENT"
RELINK_ARGS=(--plan "$PLAN" --dir "$STAGE_DIR" --out "$OUT"
  --emoon-pack "$PACKER" --emoon-unpack-probe "$PROBE" --compression "$COMPRESSION")
if [ "$COMPRESSION" = deflate ]; then RELINK_ARGS+=(--level "$LEVEL"); fi
if [ "$VERIFY_HASHES" -eq 1 ]; then RELINK_ARGS+=(--verify-input-hashes); fi
RELINK_OUT="$TMP_ROOT/relink.out"
RELINK_LOG="$TMP_ROOT/relink.log"
T_RELINK_START=$SECONDS
if ! "$NODE_BIN" "$REPO_ROOT/scripts/pack_macos_relink.mjs" "${RELINK_ARGS[@]}" >"$RELINK_OUT" 2>"$RELINK_LOG"; then
  cat "$RELINK_OUT" >&2 || true
  cat "$RELINK_LOG" >&2 || true
  die "pack/relink failed; no output was published"
fi
cat "$RELINK_OUT"
cat "$RELINK_LOG" >&2
[ -f "$OUT" ] && [ -x "$OUT" ] || die "relink reported success but output is missing or not executable: $OUT"
RELINK_SECONDS=$((SECONDS - T_RELINK_START))

# Independent post-publish checks recorded in evidence.
/usr/bin/codesign --verify --strict --verbose=2 "$OUT" >/dev/null 2>&1 || die "codesign --verify --strict failed for $OUT"
/usr/bin/lipo "$OUT" -verify_arch arm64 >/dev/null || die "output is not arm64: $OUT"
PROBE_RESULT="$("$PROBE" --probe "$OUT")"
[ "$PROBE_RESULT" = "valid" ] || die "strict MoonBit carrier probe did not report valid: $PROBE_RESULT"

if [ -n "$METADATA" ]; then
  METADATA_ABS="$(abs_path "$METADATA")"
  mkdir -p "$(dirname "$METADATA_ABS")"
  METADATA_TMP="$(dirname "$METADATA_ABS")/.$(basename "$METADATA_ABS").tmp.$$"
  EMOON_DSH_ORIGINAL_ARGS="${ORIGINAL_ARGS[*]:-}" \
  EMOON_DSH_PACKAGED_NOW="$PACKAGED_NOW" \
  EMOON_DSH_PACKAGE_COMMAND="$PACKAGE_COMMAND" \
  EMOON_DSH_COMPRESSION="$COMPRESSION" \
  EMOON_DSH_LEVEL="$LEVEL" \
  EMOON_DSH_SCRIPT_STARTED_AT="$SCRIPT_STARTED_AT" \
  EMOON_DSH_STAGE_SECONDS="$STAGE_SECONDS" \
  EMOON_DSH_RELINK_SECONDS="$RELINK_SECONDS" \
  EMOON_DSH_TOTAL_SECONDS="$((SECONDS - T_START))" \
  "$NODE_BIN" - "$METADATA_TMP" "$STAGE_METADATA" "$STAGE_DIR" "$RUNTIME_BUILD" "$RUNTIME_EXE" \
    "$HELPER_SOURCE" "$PLAN" "$DSH_DIR" "$APP_PATH" "$OUT" "$RELINK_LOG" "$REPO_ROOT" "$PROBE" <<'NODE'
const fs = require('node:fs')
const path = require('node:path')
const crypto = require('node:crypto')
const [metadataTmp, stageMetadataPath, stageDir, runtimeBuild, runtimeExe, helperSource, planPath,
  dshDir, appPath, outPath, relinkLogPath, repoRoot, probePath] = process.argv.slice(2)
function sha256(file) {
  const hash = crypto.createHash('sha256')
  const fd = fs.openSync(file, 'r')
  try {
    const chunk = Buffer.alloc(1024 * 1024)
    let position = 0
    for (;;) {
      const count = fs.readSync(fd, chunk, 0, chunk.length, position)
      if (count === 0) break
      hash.update(chunk.subarray(0, count))
      position += count
    }
  } finally { fs.closeSync(fd) }
  return hash.digest('hex')
}
function readJsonIfPresent(file) {
  try { return JSON.parse(fs.readFileSync(file, 'utf8')) } catch { return null }
}
const stage = readJsonIfPresent(stageMetadataPath)
const outStat = fs.statSync(outPath)
const helperStat = fs.statSync(helperSource)
const desktopPackage = readJsonIfPresent(path.join(dshDir, 'apps', 'desktop', 'package.json')) || {}
const rootPackage = readJsonIfPresent(path.join(dshDir, 'package.json')) || {}
const git = (() => {
  try {
    const { execFileSync } = require('node:child_process')
    return execFileSync('/usr/bin/git', ['-C', dshDir, 'rev-parse', 'HEAD'], { encoding: 'utf8' }).trim()
  } catch { return null }
})()
const outputDirEntries = fs.readdirSync(path.dirname(outPath))
const tempSiblings = outputDirEntries.filter(name => name.startsWith('.emoon-relink-') || name.startsWith('.emoon-dsh-'))
const relinkMessage = fs.readFileSync(relinkLogPath, 'utf8').trim()
const evidence = {
  schema: 'emoon.macos-arm64.dsh-build',
  version: 1,
  generated_at: new Date().toISOString(),
  build_script: 'scripts/build_macos_dsh.sh',
  repository: repoRoot,
  arguments: process.env.EMOON_DSH_ORIGINAL_ARGS || '',
  timing: {
    started_at: process.env.EMOON_DSH_SCRIPT_STARTED_AT || null,
    finished_at: new Date().toISOString(),
    stage_seconds: Number(process.env.EMOON_DSH_STAGE_SECONDS),
    relink_seconds: Number(process.env.EMOON_DSH_RELINK_SECONDS),
    total_seconds: Number(process.env.EMOON_DSH_TOTAL_SECONDS),
    measurement: 'whole-second SECONDS counter; relink includes emoon-pack deflate, Mach-O relink, ad-hoc signing, strict verification and probe',
  },
  dsh: {
    directory: dshDir,
    git_head: git,
    package_name: rootPackage.name ?? null,
    version: rootPackage.version ?? desktopPackage.version ?? null,
    desktop_package: desktopPackage.name ?? null,
    desktop_main: desktopPackage.main ?? null,
    packaged_during_this_run: process.env.EMOON_DSH_PACKAGED_NOW === '1',
    packaging_command: process.env.EMOON_DSH_PACKAGE_COMMAND || null,
    app_bundle: appPath,
  },
  runtime: {
    build_directory: runtimeBuild,
    executable: runtimeExe,
    plan: planPath,
    helper: {
      source: helperSource,
      size: helperStat.size,
      mode: `0${(helperStat.mode & 0o777).toString(8)}`,
      sha256: sha256(helperSource),
      resolution: 'EMOON_OPEN_DIALOG_HELPER (absolute) > adjacent to process.execPath > resources/helpers/emoon-open-dialog > dirname(resourcesPath)/helpers/emoon-open-dialog',
    },
  },
  staging: stage,
  relink: {
    compression: process.env.EMOON_DSH_COMPRESSION,
    level: process.env.EMOON_DSH_COMPRESSION === 'deflate' ? Number(process.env.EMOON_DSH_LEVEL) : null,
    message: relinkMessage,
    probe_executable: probePath,
    probe_result: 'valid',
    codesign_verify_strict: true,
    signature: 'adhoc',
    arch: 'arm64',
  },
  output: {
    path: outPath,
    size: outStat.size,
    mode: `0${(outStat.mode & 0o777).toString(8)}`,
    sha256: sha256(outPath),
    single_file: true,
    temp_siblings_remaining: tempSiblings,
  },
  staging_temp_cleaned_on_exit: true,
}
fs.writeFileSync(metadataTmp, `${JSON.stringify(evidence, null, 2)}\n`)
NODE
  mv -f "$METADATA_TMP" "$METADATA_ABS"
  printf 'build_macos_dsh: evidence written to %s\n' "$METADATA_ABS" >&2
fi

printf 'build_macos_dsh: wrote %s (%s bytes, sha256 %s)\n' "$OUT" "$(stat -f %z "$OUT")" "$(/usr/bin/shasum -a 256 "$OUT" | awk '{print $1}')" >&2

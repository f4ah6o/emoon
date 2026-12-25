#!/usr/bin/env bash
# Hosted macos-15: Node 24 arm64, Corepack (corepack enable), Git.
set -euo pipefail
if [[ $# != 1 || -z ${1:-} ]]; then
  echo "Usage: $0 OUTPUT_APP_DIR" >&2
  exit 2
fi
if [[ $(node -p '[process.platform, process.arch, process.versions.node].join(":")') != darwin:arm64:24.22.3 ]]; then
  echo 'Expected native macOS arm64 Node.js 24.22.3' >&2
  exit 1
fi
out=$(node -p 'require("node:path").resolve(process.argv[1])' -- "$1")
if [[ -e $out || -L $out ]]; then
  echo "Output must not exist: $out" >&2
  exit 1
fi
cd "$(dirname "$0")/.."
ref=5cbf6b8d614020bb10f4c1343b0f26c61a40767f
# Keep intermediates in disposable runner storage for failure diagnostics.
DSH_WORK_DIR=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/dsh-stage.XXXXXXXX")
export DSH_WORK_DIR
unset LIBNODE_STAGE_DIR
export DSH_UPSTREAM_DIR="$DSH_WORK_DIR/upstream"
export DSH_RUNTIME_RAW_DIR="$DSH_WORK_DIR/runtime"
export DSH_STAGED_DIR="$DSH_WORK_DIR/staged"
raw="$DSH_WORK_DIR/raw"
app="$DSH_STAGED_DIR/resources/app"
target=targets/deepseek-harness
mkdir -p "$raw" "$DSH_STAGED_DIR/resources"
git init -q "$DSH_UPSTREAM_DIR"
(
  cd "$DSH_UPSTREAM_DIR"
  git fetch --depth=1 https://github.com/deepseek-ai/deepseek-harness.git "$ref"
  git checkout --detach FETCH_HEAD
  test "$(git rev-parse HEAD)" = "$ref"
  pnpm install --frozen-lockfile
  pnpm run build:artifacts
  pnpm --filter ./apps/cli --filter ./apps/desktop-host --filter ./apps/desktop build
  pnpm --config.allow-unused-patches=true --filter @deepseek-ai/dsh-desktop deploy --prod --legacy "$raw"
  cp -a apps/desktop/lib "$raw/"
  if [[ -d apps/desktop/dist ]]; then
    cp -a apps/desktop/dist "$raw/"
  fi
)
tsx="$DSH_UPSTREAM_DIR/node_modules/.bin/tsx"
node "$target/materialize_staged_app.mjs" --src "$raw" --dst "$app"
"$tsx" "$target/select_runtime.mjs"
node "$target/materialize_staged_app.mjs" --workspace-roots \
  --src "$DSH_WORK_DIR/dsh-host-raw" --dst "$DSH_RUNTIME_RAW_DIR"
"$tsx" "$target/stage_runtime.mjs"
test -f "$app/package.json"
test -f "$app/lib/main.js"
test -f "$app/dsh/desktop-runtime.json"
mkdir -p "$(dirname "$out")"
mv "$app" "$out"
printf 'Staged DSH %s for --app-dir %s\n' "$ref" "$out"

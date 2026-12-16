#!/usr/bin/env bash
# Linux: pass a make test output directory containing emoon-pack and test_runtime.
set -euo pipefail
B=${1:-native/packed/build}
D=$(mktemp -d "${TMPDIR:-/tmp}/emoon-sync.XXXXXXXX")
trap 'rm -rf -- "${D:?}"' EXIT
export XDG_CACHE_HOME="$D/cache"
cc -shared -fPIC -x c - -o "$D/t.so" <<'EOF'
#define _GNU_SOURCE
#include <stdio.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/syscall.h>
int fsync(int fd) {
  struct stat st; int result = syscall(SYS_fsync,fd);
  if (!result && !fstat(fd,&st) && S_ISDIR(st.st_mode)) dprintf(2,"%lu:%lu\n",(unsigned long)st.st_dev,(unsigned long)st.st_ino);
  return result;
}
EOF
for n in {1..96}; do
  mkdir -p "$D/tree/a$n/b/c"
  printf "%s" "$n" > "$D/tree/a$n/b/c/item"
done
"$B/emoon-pack" --runtime "$B/test_runtime" --dir "$D/tree" --out "$D/exe"
root=$(
  ulimit -n 48
  for fd in {11..32}; do eval "exec $fd</dev/null"; done
  LD_PRELOAD="$D/t.so" timeout 20 "$D/exe" 2>"$D/count"
)
diff -qr "$D/tree" "$root"
python3 - "$root" "$D/count" <<'PY'
import os, sys
seen = set(open(sys.argv[2]).read().splitlines())
dirs = [os.stat(p) for p, _, _ in os.walk(sys.argv[1])]
missing = [s for s in dirs if f"{s.st_dev}:{s.st_ino}" not in seen]
if len(dirs) != 289 or missing:
    sys.exit(f"directories: {len(dirs)}, not synced: {len(missing)}")
print("Packed directory sync PASS")
PY

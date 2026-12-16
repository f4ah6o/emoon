#!/usr/bin/env bash
# Linux: pass a make test output directory containing emoon-pack and test_runtime.
set -euo pipefail
B=${1:-native/packed/build}
D=$(mktemp -d "${TMPDIR:-/tmp}/emoon-sync.XXXXXXXX")
trap 'rm -rf -- "${D:?}"' EXIT
export XDG_CACHE_HOME="$D/cache"
cc -shared -fPIC -x c - -o "$D/t.so" <<'EOF'
#define _GNU_SOURCE
#include <errno.h>
#include <signal.h>
#include <stdlib.h>
#include <stdio.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/syscall.h>
int fsync(int fd) {
  struct stat st; int result = syscall(SYS_fsync,fd);
  const char *kind = getenv("EMOON_FAIL_SYNC");
  static unsigned count;
  if (kind && !result && !fstat(fd, &st) &&
      (*kind == 'f' ? S_ISREG(st.st_mode) : S_ISDIR(st.st_mode)) && ++count == 75) {
    if (*kind == 'k') kill(getpid(), SIGKILL);
    dprintf(2, "injected ENOSPC\n");
    errno = ENOSPC;
    return -1;
  }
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
# Fail after at least one full batch, not during cache setup.
for kind in file directory; do
  export XDG_CACHE_HOME="$D/fault-$kind"
  status=0
  EMOON_FAIL_SYNC="$kind" LD_PRELOAD="$D/t.so" timeout 20 "$D/exe" >"$D/out" 2>"$D/error" || status=$?
  [[ $status == 3 && ! -s "$D/out" ]]
  python3 - "$XDG_CACHE_HOME/emoon/packed-v1" "$D/error" <<'PY'
import pathlib, sys
base = pathlib.Path(sys.argv[1])
assert "injected ENOSPC" in pathlib.Path(sys.argv[2]).read_text()
assert not any(p.is_dir() for p in base.iterdir()), "partial or staging tree survived"
PY
  root=$(timeout 20 "$D/exe")
  diff -qr "$D/tree" "$root"
  echo "Delayed ENOSPC ($kind) cleanup and retry PASS"
done
# Bypass destructors at directory sync, then race two fresh openers.
export XDG_CACHE_HOME="$D/interrupted"
python3 - "$D/exe" "$D/t.so" "$D/tree" <<'PY'
import os, pathlib, signal, subprocess, sys
exe, preload, tree = sys.argv[1:]
base = pathlib.Path(os.environ["XDG_CACHE_HOME"]) / "emoon/packed-v1"
proc = subprocess.run([exe], env=dict(os.environ, LD_PRELOAD=preload, EMOON_FAIL_SYNC="kill"),
                      capture_output=True, timeout=20)
if proc.returncode != -signal.SIGKILL or proc.stdout:
    sys.exit("expected interrupted extraction without published path")
dirs = [p for p in base.iterdir() if p.is_dir()]
if len(dirs) != 1 or not dirs[0].name.startswith(".tmp-") or not any(dirs[0].rglob("item")):
    sys.exit("expected populated staging directory only")
with subprocess.Popen(["timeout", "20", exe], stdout=subprocess.PIPE) as a, \
     subprocess.Popen(["timeout", "20", exe], stdout=subprocess.PIPE) as b:
    roots = [p.communicate()[0].decode().strip() for p in (a, b)]
    if a.returncode or b.returncode or not roots[0] or roots[0] != roots[1]:
        sys.exit("concurrent recovery failed")
if dirs[0].exists() or [p for p in base.iterdir() if p.is_dir()] != [pathlib.Path(roots[0])]:
    sys.exit("orphan staging directory after recovery")
subprocess.run(["diff", "-qr", tree, roots[0]], check=True)
print("Interrupted extraction and concurrent recovery PASS")
PY

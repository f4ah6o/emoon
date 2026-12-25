#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
t=$(mktemp -d /tmp/emoon-test.XXXXXXXX)
trap 'rm -rf "$t"' EXIT
mkdir "$t/app dir"
echo example > "$t/app dir/a b"
cat > "$t/runtime" <<'SH'
#!/bin/sh
set -eu
if [ "$1" = -e ]; then echo "$2"; exit 0; fi
[ "$1" = --app-dir ]
[ "$3" = 'extra arg' ]
[ "$(cat "$2/a b")" = example ]
[ -x "$(dirname "$0")/emoon-open-dialog" ]
echo "$2"
exit 42
SH
chmod +x "$t/runtime"
cp "$t/runtime" "$t/emoon-open-dialog"
if [[ $(uname) == Darwin ]]; then
  # Script fixtures are not Mach-O: use a native shim to invoke the test script.
  cp "$t/runtime" "$t/app dir/check"
  printf '%s\n' '#include <unistd.h>' '#include <libgen.h>' 'int main(int argc,char **v){chdir(dirname(v[0])); execv("app/check",v);return 1;}' > "$t/check.c"
  # Check helper relative to app rather than the shim script.
  sed -i '' 's|$(dirname "$0")|$2/..|' "$t/app dir/check"
  clang -arch arm64 "$t/check.c" -o "$t/runtime"
  cp "$t/runtime" "$t/emoon-open-dialog"
  scripts/pack_macos.sh "$t/runtime" "$t/app dir" "$t/run"
  codesign --verify "$t/run"
else
  python3 native/macos_pack/payload.py "$t/runtime" "$t/app dir" "$t/data"
  cat > "$t/test.c" <<'C'
#define _XOPEN_SOURCE 700
#include "launcher.c"
#include <assert.h>
int main(int argc, char **argv) {
    unsigned char bad[18] = {2,4};
    memcpy(bad+13,"../x",4);
    assert(unpack(bad,sizeof bad) == -1);
    unsigned char buf[4096];
    size_t n = fread(buf,1,sizeof buf,stdin);
    return launch(buf,n,argc,argv);
}
C
  cc -Wall -I native/macos_pack "$t/test.c" -o "$t/run"
fi
status=0
touch "$t/data"
path=$("$t/run" 'extra arg' < "$t/data") || status=$?
[[ $status == 42 && $path == /tmp/emoon.*/app && ! -e ${path%/app} ]]
[[ $(ELECTRON_RUN_AS_NODE=1 "$t/run" -e 'console.log(123)' < "$t/data") == 'console.log(123)' ]]

# native/packed

Self-contained Linux C++20 packed-distribution tools. Build the default static extractor before linking
`cmd/emoon`. Re-link the runtime after changing the archive; MoonBit may cache
the previous executable. The standalone tests do not require MoonBit.

## Build

```sh
make -C native/packed
```

Build products are placed in `native/packed/build` by default. Override
the destination with `OUT`:

```sh
make -C native/packed OUT=/path/to/build
```

Required system dependencies are a C++20 compiler, zstd 1.4 or newer development
headers and library, and OpenSSL libcrypto development headers and library.
Packing also uses Linux `openat2`, available since Linux 5.6.

## Pack a distribution

```sh
emoon-pack --runtime <file> --dir <distribution root> --out <file>
```

The runtime must already contain the extraction library (`emoon_unpack.cc`) and
call `emoon_unpack_self` during startup. All regular files under the distribution
root are included, including assets and license files. In-root symbolic links are
dereferenced; dangling, looping, or escaping links are errors.

## Runtime extraction API

```c
#include "emoon_unpack.h"

char root[EMOON_UNPACK_ROOT_CAPACITY];
int result = emoon_unpack_self(root, sizeof(root));
```

Results are `0` for no embedded payload, `-1` for invalid data or extraction
failure, and `1` for success. On success `root` is the verified private cache
directory containing the extracted distribution. See `FORMAT.md` for the binary
format, cache layout, atomic publication behavior, and symlink rules.

## Test

```sh
make -C native/packed test
# or with an explicit output directory
make -C native/packed OUT=/path/to/build test
```

The standalone test harness builds no MoonBit code. It covers manifest/footer
validation, traversal and duplicate rejection, in-root symlink dereferencing,
dangling/looping/escaping symlink rejection, license inclusion, executable bits,
absent and corrupt payload handling, planted cache symlinks, concurrent first
extraction, and restart after a disk-full-style interrupted write.

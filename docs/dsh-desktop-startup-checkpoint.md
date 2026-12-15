# DSH Desktop startup checkpoint

**DSH Desktop has not started.** At emoon feature-branch base `89bdac1`, the
static app built with real embedded Node.js 24.22.3. Isolated native RunAsNode
and headless rendering of a fixture both passed. Neither check establishes
DSH application evaluation or GUI startup.

## Input and isolation

The input was a local build of DSH Desktop `0.3.0-rc.2` from checkout
`a686108f31`. Its version matches the [pinned upstream baseline](dsh-desktop-baseline.md),
but the checkout differs. The original `lib/main.js` had SHA-256
`e82fe64425f60a1450b6cb69c2f62b79e54fdc1815350e53c4378d515187ab80`.

The VFS input contained 395 compiled app files. No credentials, configuration
or `node_modules` directory were packed directly. The probes used OS isolation
without network access or a real user profile. Module hooks are not a security
boundary.

## First unresolved import with the original entry

Each row records where a disposable build stopped with the unmodified entry.
The experimental changes were cumulative and do not establish FS, crypto or
timer support in checked-in emoon code.

| Probe configuration | First blocker |
| --- | --- |
| Stock | `node:fs` |
| Opt-in experimental in-memory filesystem | `node:crypto` |
| Add restricted crypto | `node:timers/promises` |
| Add timer facade | `@deepseek-ai/dsh-error` |

## Diagnostic bundle only

To test packaging feasibility, bundle the trusted compiled entry with its
already installed, lockfile-resolved dependencies. Run from the compiled
app root in the isolated environment with the installed esbuild 0.28.2 on
`PATH`. Each invocation creates a fresh output directory outside the app tree
and leaves the entry untouched.

```sh
(
  set -eu
  test "$(esbuild --version)" = 0.28.2
  scratch=$(mktemp -d /tmp/emoon-dsh.XXXXXXXX)
  esbuild lib/main.js --bundle --platform=node --target=node24 --format=esm \
    --external:electron --external:'*.node' \
    --outfile="$scratch/main.mjs" --metafile="$scratch/metafile.json"
)
```

The recorded run used 245 inputs and produced a 1,978,749-byte `main.mjs`.
Repeating the command produced a byte-identical bundle. For the probe, only
the entry in a disposable copy was replaced with that bundle. Running
`scripts/pack_vfs.mjs` on the copy yielded 395 files. This checkpoint contains
documentation only, with no DSH binaries, app data or generated artifacts.

**Both the stock and experimental profiles stopped at `node:process`** in
the rebuilt sandbox probe. Bundling changed the import order relative to
the stock run with the original entry. The changed first blocker does not
show that the earlier imports work. This variant is a packaging experiment,
not the original production package. ESM/CommonJS interoperability, dynamic
`require` calls, asset paths and external Node built-ins remain limitations.

## Remaining startup contracts

1. Define the scoped `process` API available to the application.
2. Resolve dependencies and runtime imports under isolation.
3. Provide the real named exports required from `electron`.
4. Verify asset and renderer loading with DSH itself.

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

From the emoon root in isolation, put a trusted installed esbuild on
`PATH` (0.28.2 for this checkpoint). Use a trusted compiled app with its
dependencies already installed. The helper neither installs packages nor
runs the app.

```sh
scratch=$(mktemp -d /tmp/emoon-dsh.XXXXXXXX) || exit 1
node scripts/bundle_app_probe.mjs "$APP" lib/main.js "$scratch/bundle"
```

Pass the app directory, a relative JS entry without `..`, and a new directory
outside the app under an existing parent. The probe writes Node 24 ESM
`main.mjs` and `metafile.json` with output keys relative to that directory.
Electron and `*.node` stay external. Use a fresh path after failure. Results
can vary with tool versions. This does not establish startup or compatibility
with other Electron apps.

The recorded run used 245 inputs and produced a 1,978,749-byte `main.mjs`.
Repeating the command produced a byte-identical bundle. For the probe, only
the entry in a disposable copy was replaced with that bundle. Running
`scripts/pack_vfs.mjs` on the copy yielded 395 files. This checkpoint contains
documentation only, with no DSH binaries, app data or generated artifacts.

Bundling changed the import order relative to the stock run with the
original entry. The changed first blocker does not show that the earlier
imports work. This variant is a packaging experiment, not the original
production package.

A follow-up native release build used the same bundle and a temporary
`node:process` facade under the experimental profile. It supplied only a
frozen synthetic `argv` and the platform string, without exposing the real
process object or changing global `process`. The default profile still
stopped at `node:process`; the opt-in run stopped at `node:tty`. Both exited
with status 1 before a window appeared. This only checks import resolution:
it does not show that the application's color detection or startup ran.
The facade is not included in the checked-in runtime.

## Remaining startup contracts

1. Decide what process and TTY behavior the app can use without exposing host state.
2. Resolve dependencies and runtime imports under isolation.
3. Provide the real named exports required from `electron`.
4. Verify asset and renderer loading with DSH itself.

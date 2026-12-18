# emoon-pack v2 builder: Intel Linux x86_64 verification

## Scope and status

This record covers the Pure MoonBit packed v2 **builder** (`packed/format`,
`packed/compression`, `packed/builder`, `packed/platform`, `cmd/emoon_pack`)
on an Intel x86_64 Linux host. The builder phases below passed their local
Linux checks. The official `mizchi/actrun` CI replay did **not** pass and the
GitHub account gate was not met, so **nothing in this work was pushed to
`main`**. The local commits are recorded in the table below.

Out of scope and deliberately not imported from the Mac branch: the v2
extractor, extraction cache, ELF/Mach-O carrier probing, Mach-O relink, and
DeepSeek Harness Desktop integration. The v2 builder therefore produces a
format-verified image, but a v2 image is not yet directly executable on Linux.

## Source baseline and scope selection

Read before implementation:

- `main` base: `829405e70ff4ff65c5e6d2c6ebb4ea6c50fd0d82`
- `codex/moonbit-pack-macos-arm64` HEAD: `c8f2c8649e8ff7cb163f72b5914cca3866100bf9`
- Merge base: `829405e70ff4ff65c5e6d2c6ebb4ea6c50fd0d82`
- The remote-tracking ref had been stale at `938522f`; the fetch updated it.

The Mac branch had added extractor, cache, carrier, Mach-O relink, and DSH
commits after `938522f`. Only the builder implementation through `938522f`
(format, compression, streaming builder, POSIX platform layer, CLI, and
acceptance suite) was brought to `main`. The later extractor/cache/carrier
work and the Mach-O-specific `--image-only` builder behavior were excluded.

## Environment

| Item | Value |
| --- | --- |
| Kernel | `Linux 7.0.0-44-generic x86_64` |
| Distribution | Ubuntu 24.04.5 LTS |
| MoonBit | `moon 0.1.20261207 (454d7df 2026-12-07)` |
| C compiler | GCC 13.3.0 (Ubuntu 13.3.0-6ubuntu2~24.04.2) |
| Cargo | 1.96.1 |
| Node.js | v26.15.0 |
| Python | 3.12.3 |
| Real runtime | Linux ELF64 built with `scripts/build_linux_runtime.sh` |

## Local commits and checks

| Phase | Local commit | Standard Linux checks | actrun | Pushed |
| --- | --- | --- | --- | --- |
| 1 | `5960cf5deab043c4ecacc07bbf195ba39d835b56` | `moon check`; 86/86 unit tests; v2 acceptance 30/30 with 0 skipped; `make -C native/packed all test` | `run-1`: `partial_failed`, step 2 failed | No |
| 2 | `d9efa54ce517d02e411b5dd0884f86b0bb212f2c` | `moon check`; 86/86 unit tests; v2 acceptance 32/32 with 0 skipped | `run-1`: `partial_failed`, step 2 failed | No |
| 3 (code/tests) | `c99a2bcc988ef514e490502c59b476c665ce060f` | `moon check`; 86/86 unit tests; v2 acceptance 32/32 with 0 skipped; real-runtime acceptance passed; `make -C native/packed all test` | `run-1`: `partial_failed`, step 2 failed | No |

The documentation commit containing this record adds no code. At the time of
recording, local `main` is ahead of `origin/main` by the three implementation
commits above plus this documentation commit. `origin/main` remains
`829405e70ff4ff65c5e6d2c6ebb4ea6c50fd0d82`.

### Commands used

```sh
export PATH="$HOME/.cargo/bin:$HOME/.moon/bin:$PATH"
moon check --target native
moon test --target native \
  -p f4ah6o/emoon/packed/format \
  -p f4ah6o/emoon/packed/compression \
  -p f4ah6o/emoon/packed/builder \
  -p f4ah6o/emoon/packed/platform
moon build --target native --release cmd/emoon_pack
node tests/acceptance/emoon_pack_v2.mjs \
  _build/native/release/build/cmd/emoon_pack/emoon_pack.exe
make -C native/packed all test
```

Phase 2 added two acceptance cases, which is why the count grew from 30 to 32.
All Linux-applicable cases ran: invalid UTF-8 names and `Readme.txt` versus
`readme.txt` collisions were executed on ext4 rather than skipped.

The v2 test binary used for the recorded real-runtime check had SHA-256
`3efa04eb9d51a897ce768d7b32013a205c65a51fb55882669ed011ffb55be7aa`.

## Linux-specific builder changes in Phase 2

- Source re-opening now uses Linux `openat2(2)` with
  `RESOLVE_BENEATH | RESOLVE_NO_MAGICLINKS`, with the portable component-wise
  resolver retained as the fallback when `openat2` is unavailable.
- The trace below confirms the new syscall is exercised on this host:

  ```text
  openat2(3, "sub/file.txt", {flags=O_RDONLY|O_NONBLOCK|O_CLOEXEC, resolve=RESOLVE_NO_MAGICLINKS|RESOLVE_BENEATH}, 24) = 7
  ```

- New acceptance coverage:
  - Linux `/proc/self/fd` magic-link symlink is rejected.
  - A directory replaced by an outside symlink **after scanning** is rejected
    on source re-open, with no output publication and no temporary sibling.
  - Existing invalid UTF-8, casefold collision, FIFO, symlink escape, loop,
    and chain-depth cases were verified to run on Linux.

## Real Intel Linux runtime verification

The real runtime was built from the checkout with the repository's documented
script (using the staged static libnode at
`third_party/libnode-v24.22.3-linux-x64`):

```sh
export PATH="$HOME/.cargo/bin:$HOME/.moon/bin:$PATH"
export CARGO_NET_OFFLINE=true
bash scripts/build_linux_runtime.sh _work/linux-runtime
REAL=_work/linux-runtime/moon/native/release/build/cmd/emoon/emoon.exe
"$REAL" --self-test
node tests/acceptance/emoon_pack_v2_linux.mjs \
  _build/native/release/build/cmd/emoon_pack/emoon_pack.exe \
  native/packed/build/emoon-pack \
  "$REAL" \
  tests/fixtures/app-dir-minimal
```

Results:

- Runtime SHA-256:
  `b7b0dbba0b93703a2f9ba7e2657d808077500aa82e305977551025c3ab624de7`
- `--self-test` exited 0 and reported
  `app=emoon-minimal-electron-app entry=main.js backend=headless-rgba8`
  plus clean ordered shutdown.
- The v2 packer packed the real ELF runtime with the five-file
  `tests/fixtures/app-dir-minimal` directory. The output was 164,359,658 bytes.
- The shared independent Python verifier (`emoon_pack_v2_verify.py`) checked
  the runtime prefix, footer, manifest, payload, every chunk hash, and entry
  ownership.
- The native v1 `emoon-pack` ran on the same runtime and directory with
  `--level 3`. Its manifest, parsed independently by
  `emoon_pack_v1_manifest.py`, had the same five paths, sizes, plaintext
  SHA-256 values, and executable bits as the v2 manifest. Packed bytes were
  not compared because the two formats and codecs differ.
- No `.emoon-pack` temporary siblings remained.

The helper extraction avoids maintaining two copies of the v2 verifier:
`emoon_pack_v2.mjs` and `emoon_pack_v2_linux.mjs` both invoke
`tests/acceptance/emoon_pack_v2_verify.py`.

## actrun local GitHub Actions check

The tool was **not installed** for this work. An existing official package
installation was used:

- Path: set `ACTRUN_CLI` to the verified local `@mizchi/actrun/dist/actrun.js` installation.
- Package: `@mizchi/actrun` 0.32.0, repository `https://github.com/mizchi/actrun`
- CLI SHA-256: `f40b51358877bba1c922039eff40daab739a4a4a99a9cb1c4d9c35557de06088`
- The CLI hash matches the pinned `f4ah6o/gpui` actrun lock. The npm registry
  integrity for 0.32.0 (`sha512-RrFy81H/XpXgHeIAeFVlxI5NryFk2V3QLpKTIlaV6SNcS/un8k/Vt/BE4k8QZafo8GrQe7kd1Wo/qqURomswBw==`)
  also matches that lock.

Command run for each phase SHA (no `--skip-action`, no action overrides, no
dry-run substituted for execution):

```sh
ACT="${ACTRUN_CLI:?Set ACTRUN_CLI to the verified actrun.js path}"
node "$ACT" workflow run .github/workflows/ci.yml \
  --local --trigger push --ref main --no-nix --trust \
  --run-root _work/actrun/phase1
```

`--local` was used because this actrun version reports worktree mode as not
implemented for `--repo` execution. The tracked worktree was clean at the
recorded SHA when each run started.

### Results

| Phase SHA | actrun state | Required step outcome |
| --- | --- | --- |
| `5960cf5` | `partial_failed` | `test-and-verify/step_1` succeeded; `step_2` failed; `step_3` onward skipped |
| `d9efa54` | `partial_failed` | same failure at `step_2` |
| `c99a2bc` | `partial_failed` | same failure at `step_2` |

Failure detail for `test-and-verify/step_2` ("Install native build
dependencies"):

```text
sudo: a terminal is required to read the password; either use the -S option to read from standard input or configure an askpass helper
sudo: パスワードが必要です
```

A dry-run also reported that the required
`dtolnay/rust-toolchain@stable` action is not supported in this actrun MVP.
Because required steps failed or were not run, the actrun check is **not**
considered successful and the push gate is not met. Logs and run records are
under the untracked `_work/actrun/phase{1,2,3}/` directories.

The applicable push-triggered job was `emoon CI / test-and-verify`. The
`dsh-sandbox verification` workflow is filtered to `env/dsh-sandbox/**` and its
own workflow file; `nodecute` is pull-request/manual only, so neither was
triggered by these changes.

## Push gate status

- actrun local check: not successful (required `step_2` failed; a required
  setup action is unsupported in actrun 0.32.0).
- Active GitHub account reported by `gh auth status`: `fujita-obr`.
  `f4ah6o` is present but inactive. The required active operator is
  `f4ah6o`; no account switch, credential change, or remote URL change was
  made, and `fujita-obr` was not used.
- Commit author and committer for all local commits: `f4ah6o
  <14793610+f4ah6o@users.noreply.github.com>`.
- Therefore no `git push` was executed. `origin/main` is still
  `829405e70ff4ff65c5e6d2c6ebb4ea6c50fd0d82`.

## Remaining limitations and follow-up

- v2 extraction/cache, carrier probing, Mach-O relink, and DSH integration
  remain out of scope and unverified on Linux.
- The `openat2` fallback path is the previously verified portable resolver;
  it was not exercised at runtime on a kernel without `openat2`.
- The Linux `/proc/self/fd` case is rejected by the scanner's absolute-target
  rule before source re-open; `RESOLVE_NO_MAGICLINKS` is defense in depth.
- Tests cover multi-chunk files up to about 5 MiB and the existing failure
  injection; >4 GiB payloads, real concurrency stress, and real disk-full
  remain outside this run.
- To push these commits later: run the actrun check successfully on a host
  where the required steps are supported, make `f4ah6o` the active GitHub
  operator without changing account credentials, confirm author/committer,
  rebase unpushed commits if `main` moved, rerun checks, then push.

# macOS arm64 runtime bring-up

> **Current Status (Standalone `f4ah6o/heme`)**: `emoon` on macOS arm64 now builds and runs directly on standalone `f4ah6o/heme` with **zero `libnode`, zero V8, and zero C++ runtime linkage** (`scripts/build_macos_runtime.sh` + `scripts/audit_no_libnode.mjs` + `scripts/audit_no_cpp_runtime.mjs`, verified on `macos-15` arm64 in `e3-heme-standalone-macos-arm64` and `macos-appkit`). No `EMOON_LIBNODE_DIR` or stock Node.js source build is required:
>
> ```sh
> bash scripts/bootstrap_workspace.sh --mode locked --lock "$PWD/integration.lock.json"
> bash scripts/build_macos_runtime.sh _build/macos-runtime
> ```
>
> The `EMOON_LIBNODE_DIR` / stock Node v24.22.3 sections and 104,441,240-byte Mach-O figures below are preserved strictly as a **historical pre-`heme`-unification archive**.

The AppKit backend presents the existing RGBA raster output in a native window.
The initial input contract is click, ASCII/special keys, Cmd+Q and window close.
IME, accessibility and resizing are not part of this initial backend.
`BrowserWindow.setFullScreen` (including its events), `setVibrancy` and
`setBackgroundColor` update JavaScript compatibility state only. They do not
change the native AppKit window, backdrop or pixel background.

On Apple Silicon the link wrapper gives each concurrent link a private temporary
scalar MoonBit archive and leaves the generated input archive unchanged. The
Node shim selects the V8 API at compile time from the staged Node headers.
The native backend is enabled for macOS arm64; macOS x86_64 can compile the
headless crate, not the AppKit runtime.

Hosted macOS CI (`macos-appkit` on `macos-15` arm64) covers the native AppKit
open-dialog helper (`native/macos_dialog/`), concurrent scalar link wrapper
(`tests/acceptance/macos_scalar_link_wrapper.sh`), and virtual Electron APIs
(`tests/acceptance/electron_virtual_module.mjs`). Rendering on macOS targets
`f4ah6o/gpui` (`gpui/platform/macos` AppKit / Metal / CoreText) rather than the
retired `native/gpui_ffi` Rust crate.
For emoon, a dialog that specifies neither file nor folder mode defaults to
file selection, including empty or multi-select-only option arrays.
The dialog protocol tests do not click a live `NSOpenPanel` or sign in to DSH;
these require a separate interactive, authorized local test.

Run the hosted macOS helper and API verification from the repository root:

```sh
mkdir -p _build/macos-ci
xcrun --sdk macosx clang -fobjc-arc -Werror=deprecated-declarations -framework AppKit -framework UniformTypeIdentifiers \
  native/macos_dialog/open_dialog_options.m -o _build/macos-ci/open_dialog_options
_build/macos-ci/open_dialog_options
xcrun --sdk macosx clang -fobjc-arc -Werror=deprecated-declarations -framework AppKit -framework UniformTypeIdentifiers \
  native/macos_dialog/open_dialog.m -o _build/macos-ci/emoon-open-dialog
bash tests/acceptance/macos_scalar_link_wrapper.sh
node tests/acceptance/electron_virtual_module.mjs
```

With a staged **Darwin arm64 static libnode** and the MoonBit dependency
cache already available, use `EMOON_LIBNODE_DIR=/path/to/stage
scripts/build_macos_runtime.sh _build/macos-runtime`. The stage requires the
corresponding public headers, `lib/libnode.a`, and its dependent static archives.
The installed Node CLI is not a substitute. This produces an `--app-dir`
runtime. A stage-free green AppKit smoke does not verify the final runtime
link or DeepSeek Harness.

### Experimental single-file DSH build

On Apple Silicon with Xcode command-line tools, Python 3 and native Node
24.22.3, set `runtime` to the executable path printed by the build above.
Keep `emoon-open-dialog` beside it. From the repository root run:

```bash
corepack enable
bash scripts/stage_macos_dsh.sh "$PWD/_build/dsh-app"
bash scripts/pack_macos.sh "$runtime" "$PWD/_build/dsh-app" "$PWD/_build/dsh"
codesign --verify --strict _build/dsh
ELECTRON_RUN_AS_NODE=1 _build/dsh -p 'process.arch'
```

Staging downloads and builds a pinned upstream checkout and requires a new
output directory. Unlike the Linux ELF packer, the Mach-O launcher embeds
the runtime, helper and app in a section and extracts them to a private
temporary directory on every launch. Allow disk space for a full copy per
instance. The launcher removes the directory after its child exits; forced
termination may leave files behind. The signature is ad hoc, not Developer
ID or notarized. Node mode alone does not verify the GUI.

For real DeepSeek Harness verification, use a disposable profile and a
loopback-only mock after network isolation has been verified.

## Historical Archive (pre-`heme` unification): Staging stock Node v24.22.3

> Retained for historical comparison only; `libnode` / V8 was removed in PR #44.

Use v24.22.3 for the first Darwin comparison to the existing Linux stock runtime.
The selective CI baseline is v26.15.0 on Ubuntu x64 and is not a Darwin archive.
The Node module/V8 C++ ABI is private: don't mix headers or static dependencies
between releases, profiles, or platforms.

Only when a long build is authorized:

1. Obtain `node-v24.22.3.tar.xz` from the Node.js official distribution, and verify
   the exact SHA-256 against Node.js's signed release manifest with trusted
   release keys. Extract into the checkout's private `_build/macos-node-source`
   tree. Do not install Node on the Mac or change its regular profiles.
2. On an ARM64 terminal, from that verified source tree, configure and build:

   ```sh
   export CC="$(xcrun --sdk macosx --find clang)"
   export CXX="$(xcrun --sdk macosx --find clang++)"
   ./configure --dest-os=mac --dest-cpu=arm64 --without-npm --without-corepack \
     --without-node-snapshot --with-intl=small-icu
   nice -n 10 make -j2
   ```

   Node v24.22.3's `configure.py` says `--enable-static` is deprecated because
   `libnode.a` is already produced. Don't use `--fully-static` on macOS.
   Preserve enough free disk for routine use; on the current 8-GB Mac start
   with at most two jobs and monitor memory pressure and free disk.
3. Stage ARM64 `libnode.a` and its static dependency archives from this exact
   `out/Release` tree into a fresh `_build/libnode-v24.22.3-darwin-arm64/lib`.
   Validate each archive with `lipo <archive> -verify_arch arm64` and reject differing
   duplicates rather than overwriting. Copy Node's `src/{node.h,node_version.h,
   node_api.h,node_api_types.h,js_native_api.h,js_native_api_types.h}` (as six
   individual files), `deps/v8/include/`, and `deps/uv/include/` into the same
   stage's `include/node/` directory. Preserve header subdirectories.
4. With MoonBit dependencies already acquired, run the documented macOS runtime
   build and confirm the actual Mach-O result/Node-mode smoke before testing
   ordinary applications. The AppKit smoke above is independent of the final runtime link.

References: [Node v24.22.3 build prerequisites](https://github.com/nodejs/node/blob/v24.22.3/BUILDING.md),
[Node v24.22.3 configure.py](https://github.com/nodejs/node/blob/v24.22.3/configure.py),
[emoon’s Linux nodecute CI recipe](https://github.com/f4ah6o/emoon/blob/main/.github/workflows/nodecute-libnode-verify.yml).

## Historical Archive (pre-`heme` unification): Verified macOS window smoke (Node v24.22.3)

On an Apple M2 Mac mini with macOS 26.5 and Xcode 26.5, the complete
Darwin arm64 executable linked against static Node v24.22.3 (V8
13.6.233.17-node.63). The full native build produced a 104,441,240-byte
Mach-O; Node mode passed a standard-module, Unicode, and Promise smoke.
The Darwin linker keeps Node's simdutf and uses MoonBit's built-in scalar
UTF conversion, avoiding two different versions of the same C++ symbols.

Use the synthetic app to verify the AppKit window without DSH, credentials,
or external services. On the checkout with the built Mach-O:

```sh
emoon_path=_build/macos-runtime/moon/native/release/build/cmd/emoon/emoon.exe
/usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network*)'   "$emoon_path" --app-dir tests/fixtures/macos-arm64-window
```

The smoke creates a 320×200 document, renders a green band on a dark
background, and requests `app.quit()` 6.5 seconds after the document loads.
In the verified run, WindowServer reported the matching process's on-screen
window (320×232 points including its title bar). emoon submitted five
display-list commands, executed the renderer, and the process exited with
code 0 and the CLI's `exited cleanly` message. Window capture did not
succeed; there is no screenshot or pixel-level result for this full app run.
DeepSeek Harness Desktop, resizing, IME and accessibility are not covered.

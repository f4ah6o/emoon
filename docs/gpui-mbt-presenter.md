# gpui.mbt presenter (macOS arm64 experiment)

This is an opt-in presenter for **the existing libnode/V8 `cmd/emoon`**.
Unlike the older `cmd/demo_macos`, it does not change the JavaScript engine
or boot a separate application. The default invocation still uses the Rust
backend. The selected path uses the pinned `f4ah6o/gpui@0.10.6` AppKit/Metal
host to create and display its windows. Rust still supplies the headless
framebuffer and host services; this is not yet a Rust-free build.

## Launch

Build the [Apple Silicon runtime](macos-arm64-runtime.md), with its
documented Node staging and MoonBit dependency setup, then build the
sidecar into a new directory:

```sh
bash scripts/build_gpui_mbt_macos.sh _build/gpui-mbt-sidecar
EMOON_BIN=_build/macos-runtime/moon/native/release/build/cmd/emoon/emoon.exe
GPUI_MACOS_LIBRARY="$PWD/_build/gpui-mbt-sidecar/libgpui_macos.dylib" \
  "$EMOON_BIN" --window-backend gpui-mbt --app-dir tests/fixtures/macos-arm64-window
```

No fallback is silently selected if the gpui.mbt host cannot start.
The loader expects a trusted local sidecar; this does not yet replace
the Linux ELF packing path or produce a single-file macOS distribution.
For a controlled test without foreground activation, set
`EMOON_GPUI_MBT_BACKGROUND=1`. This uses the upstream unfocused host and
is not a replacement for normal interactive launch.

## Verified boundary and limitations

Crater's display commands for rectangle fills, borders, text, and rectangular
clips become gpui.mbt Scene v1 items. Primary-button clicks, ASCII/basic
navigation keys and native close requests enter the same emoon owner dispatcher
as the default presenter. Hidden windows are recreated when shown, retaining
their last rendered display list.

Rounded geometry is currently drawn square, fonts use the host's legacy text
path, and image/complex paint items are omitted on this backend. Viewport
resizes, IME, application shortcuts and DSH Desktop are not verified by this
smoke. Keep using the default backend for full existing feature coverage.

## Compare native smoke results

The test builds a separate sidecar with upstream window-scoped test hooks,
opens an unfocused disposable emoon window, reads the actual Metal framebuffer
and checks pointer, Enter and close event mappings. It does not inject events into
other apps or edit OS permissions. The same command checks the default Rust
headless path separately and verifies an ordinary libnode Electron fixture
loads and quits using the unfocused gpui.mbt host.

```sh
bash scripts/test_gpui_mbt_macos.sh "$EMOON_BIN" _build/gpui-mbt-native-check
```

The output includes native and Rust-side RGBA buffers, the native
`gpui-mbt-native-frame.png`, and separate logs. Do not distribute or run
the test-hooks sidecar as the normal presenter.

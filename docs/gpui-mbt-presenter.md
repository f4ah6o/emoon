# gpui.mbt presenter (macOS arm64 experiment)

This is an opt-in presenter for **the existing libnode/V8 `cmd/emoon`**.
Unlike the older `cmd/demo_macos`, it does not change the JavaScript engine
or boot a separate application. The default invocation still uses the Rust
backend. The selected path uses the gpui.mbt AppKit/Metal host to create and
display its windows. Rust still supplies the headless
framebuffer and host services; this is not yet a Rust-free build.

## Launch

This branch needs the gpui.mbt macOS scene ABI v4–v6 patch (tested at
`2e4cc5acb17510461470eb927457577a80c4ede9`; base `5e5a822`). The old
Mooncakes package does not yet provide these APIs. Until the corresponding
gpui.mbt revision is published, check out both patches in adjacent
directories and create a local parent `moon.work`:

```moonbit
members = ["./emoon", "./gpui.mbt"]
```

Follow the [Apple Silicon runtime](macos-arm64-runtime.md) prerequisites to
stage libnode. From the emoon checkout:

```sh
export GPUI_MBT_SOURCE_DIR="$(cd ../gpui.mbt && pwd -P)"
EMOON_BIN=$(bash scripts/build_macos_runtime.sh _build/macos-runtime | tail -1)
bash scripts/build_gpui_mbt_macos.sh _build/gpui-mbt-sidecar
GPUI_MACOS_LIBRARY="$PWD/_build/gpui-mbt-sidecar/libgpui_macos.dylib" \
  "$EMOON_BIN" --window-backend gpui-mbt --app-dir tests/fixtures/macos-arm64-window
```

The workspace and sidecar must use the same gpui.mbt revision. Do not publish
the emoon candidate against the old registry package.

No fallback is silently selected if the gpui.mbt host cannot start.
The loader expects a trusted local sidecar; this does not yet replace
the Linux ELF packing path or produce a single-file macOS distribution.
For a controlled test without foreground activation, set
`EMOON_GPUI_MBT_BACKGROUND=1`. This uses the upstream unfocused host and
is not a replacement for normal interactive launch.

## Verified boundary and limitations

Crater display commands for fills, uniform borders, text, existing SVG raster
payloads and rectangular clips are carried into the Metal scene. Rounded fills
and uniform borders use SDF coverage. Icons reuse the straight-alpha RGBA
payload; duplicate frames within one scene are uploaded once. System CoreText
receives the preferred CSS family, weight and vertical origin. Primary-button clicks, ASCII/basic
navigation keys and native close requests enter the same emoon owner dispatcher
as the default presenter. Hidden windows are recreated when shown, retaining
their last rendered display list.

Complex CSS paints and asymmetric rounded corners are not added here. Full
CSS font-stack fallback, embedded web fonts, font-aware layout parity and
general browser paint parity remain open. This smoke also does not qualify
viewport resizing, IME, application shortcuts or sending DSH conversations.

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

## DSH screenshot comparison

For comparable blank-profile DSH frames (same locale, scale, theme and view),
compare the actual native window content, not a static HTML replay or a
partially loaded editor. The image-only VLMKit subcommand needs no API key:

```sh
vlmkit diff png before.png candidate.png --threshold 0.10 --output-dir ./vrt-diff --json
```

An emoon-before/emoon-after result is a change measurement, not an Electron
parity score. Keep the packaged DSH Chromium reference sandbox enabled. If it
cannot start under the same outer isolation, report the reference as missing
rather than substituting a different OS, screen or screenshot.

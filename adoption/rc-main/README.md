# Release Candidate Main Adoption Manifests (Linux x64)

These manifests pin the 4-repository `main` Release Candidate baseline built in
`dsh-delivery-verify.yml` run [`51622193615`](https://github.com/f4ah6o/emoon/actions/runs/51622193615):

- `f4ah6o/emoon`: `7f8e2af4d0adf1489d29a57fa2b7c164dbed1ca1`
- `f4ah6o/nodecute`: `2f4c22cf46cb7caff76660d5b3e309029e86ddf9` (producer run `51617262890`, profile `cute-emoon-dsh`)
- `f4ah6o/node.mbt`: `f81a5bf3ec1430712d8c26d612d841a489df81ee` (producer run `51617491903`, profile `desktop-host-dsh-compat`, helper `19,461,088 B`, `sha256: e2d636071e5b32bb6189ad2b38cde0ca61a8e6d6564466957f20dc745bb7cf11`)
- `gpui-mbt/gpui.mbt`: `3c06956ffdc714300be562906684ab9f14138740` (producer run `51540048911`, profile `x11-egl-xvfb-mesa-software`)
- Upstream DSH: `deepseek-ai/deepseek-harness@5cbf6b8d614020bb10f4c1343b0f26c61a40767f` (unmodified)

## Known Scope Caveats

- **Physical/OS Japanese IME (`gpui.text.ime.os_real`)**: `NOT_RUN` (deterministic adapter, Ubuntu protocol, and X11 direct-text checks pass under Xvfb, which does not establish physical/OS IME parity).
- **`f4ah6o/node.mbt` verification tier**: `adoption-candidate-known-diff` (`verifyMode=known-diff`, `verifyRawRc=1`, 13 registered known-diff exceptions, 0 unregistered failures).
- **Config R (unpacked upstream Electron 44.11.5)**: diagnostic-only (`UNDETERMINED` in run `51622193615` due to upstream Electron timing out on `mock disconnected`; `emoonFailed: false`, `emoonChildExitOk: true`).
- **Native dependencies**: Config A and Config B still link selective static `libnode` (`nodecute`) and standard Linux X11/EGL/Pango/Fontconfig shared libraries (40 `ldd` entries).

# Main IPC transport checkpoint

The normal loader blocks in window_call until finish_node_env returns the
integer reply. The owner runs preload and renderer inside that dispatch.
Never wait there for Main, or pump Main from the runtime thread. The current
-8 result is failure, not a document commit. The native post_message inbox
is not a return path (wait_dispatch removes the environment from the registry).

The loader now passes a private enqueue(channel, argsJson) callback as
argument two of the native call, outside the JSON request. The shim keeps one
persistent function per window on the Node
worker stack. Only a well-formed loadFile with a matching positive window ID
reply can retain it. That reply is a testable contract for future success.
The current runtime still ends at -8 or another failure. A new load drops
the previous handle even if the new dispatch fails or omits the callback.
Main also calls the private binding with (numericWindowId, enqueue) on
invalidation. This never reaches host dispatch and only removes the matching
function. All remaining handles are cleared before leaving the isolate.
Retention does not commit Main's queue or authorize delivery.

The Main queue accepts up to 64 outstanding requests per load
(256 UTF-16 code units for channel, 65536 for args). It starts work only
after onLoadFile succeeds and onFileLoaded returns. Failed load, navigation,
reload and destruction reject outstanding promises. Already running handlers
cannot be interrupted. The loader supplies no allowInvoke policy, so no
channels are granted. Preload still rejects IPC.

Run tests/acceptance/electron_virtual_module.mjs and
tests/acceptance/main_loader_ipc.mjs separately with Node 24. The latter
uses the extracted loader with a JS stand-in for the native integer call.

The Linux addon harness uses a Node 24 installation with matching headers.
Set NODE24 to its prefix and run from the repository root in a subshell.

```sh
(
  set -eu
  ulimit -c 0
  tmp=$(mktemp -d)
  trap 'rm -f "$tmp/window.node" && rmdir "$tmp"' EXIT
  g++ -std=c++20 -fPIC -shared -DEMOON_HAS_LIBNODE \
    -I native/libnode_shim/include -I native/libnode_shim/src \
    -I "$NODE24/include/node" tests/acceptance/window_callback.cpp -o "$tmp/window.node"
  timeout 15 "$NODE24/bin/node" -e 'require(process.argv[1])' "$tmp/window.node"
)
```

The addon checks handle identity on the calling Node isolate with a separate
responder thread. It then runs the same calls on embedded Node workers with
synthetic host replies, including normal exit with a retained function and
shutdown during a blocked call.

Next step: associate the callback with a fresh native document token and
a trusted window/document/channel policy. Discard requests on failed
dispatch. Deliver only after returning to the worker event loop.
The native side must retain Main callbacks only on the worker, and move only
owned bytes and opaque request IDs between threads. Settle preload resolvers
on their owning isolate after rechecking document lifetime. Discard stale
replies and release handles before isolate teardown. Do not forward foreign
realm objects through the existing Promise pass-through.

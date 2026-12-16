# Main IPC transport checkpoint

> **Status (phase 2, current):** The sections below record earlier native
> checkpoints and are kept as design history; several "still missing / no
> production caller" statements describe those earlier checkpoints. The
> production `--app-dir` path now has a generic preload ↔ Main round trip:
> the preload queues `ipcRenderer.invoke` promises locally, the owner pumps
> the outbox into the native staged/live queues, Main executes registered
> `ipcMain.handle` handlers asynchronously, the worker polls Main promises
> on its own libuv loop, and the owner settles the original preload Promise
> after rechecking the live window/document. See
> `docs/dsh-desktop-ipc-verification.md` for the implemented path, evidence,
> value limits and remaining limitations. The historical "Preload still
> rejects IPC" and "No production caller stages invokes yet" notes are no
> longer true for normal `--app-dir` launches.
>
> **Status (phase 3, current):** The normal `--app-dir` path also carries
> one-way Main -> renderer notifications. `webContents.send` copies the
> send-time arguments as JSON into a per-window FIFO queue, the native
> worker holds a document-token-checked notification queue, and the owner
> dispatches each notification into the live preload realm after checking
> the live window/document. The preload implements `on`, `once`, `off`,
> `removeListener` and `removeAllListeners`; a listener-less send is
> reported as `listeners=0`, and stale-document or destroyed-window
> notifications are dropped. Document replacement and destroy release the
> owner's pending invokes explicitly. `loadURL` is still not implemented:
> it aborts with the standard `ERR_ABORTED` code without committing a
> document, so the DSH workspace document is not reached. See
> `docs/dsh-desktop-notification-verification.md` for the implemented
> path, limits and the DSH Set Up Later evidence. The historical sections
> below remain as design history for earlier checkpoints.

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
  timeout 15 "$NODE24/bin/node" tests/acceptance/main_reply.mjs "$tmp/window.node"
)
```

The addon checks handle identity on the calling Node isolate with a separate
responder thread. It then runs the same calls on embedded Node workers with
synthetic host replies, including normal exit with a retained function and
shutdown during a blocked call.

The addon also stages calls during synthetic load dispatch and observes the
actual embedded worker callback reentering the host with both IDs. It checks
byte ownership, malformed UTF-8, queue limits, mismatched and failed replies,
replacement, explicit and reentrant cancellation, rejected promises, and
shutdown with work queued behind a synchronous barrier.

## Native one-way delivery

Only a trusted synchronous load dispatcher can obtain a nonzero
`emoon_node_current_document()`. During that dispatch, on that thread,
`emoon_node_stage_invoke(document, channel, args_json)` copies UTF-8 slices
and returns an opaque request ID (zero on refusal). The ID acknowledges
staging only. The owner does not call JS or wait for handler completion.
The native queue holds at most 64 waiting jobs across windows per worker.
Byte caps are three times the JS code-unit limits. The worker checks exact
UTF-8 and code-unit lengths before calling JS.

After a matching success the worker temporarily references the existing
async wakeup and calls enqueue(channel, argsJson, documentId, requestId)
on the loop. IDs are BigInts local to the private interface. Main currently
uses only the first two arguments. Revocation purges waiting jobs and the
worker checks the document token again before delivery. No promise result
is sent back. Shutdown via the registry remains unavailable once
wait_dispatch takes ownership.

Next step: wire a trusted window/document/channel policy and producer into
the runtime. No production caller stages invokes yet. Settle preload resolvers
on their owning isolate after rechecking document lifetime. Discard stale
replies and release handles before isolate teardown. Do not forward foreign
realm objects through the existing Promise pass-through.

## Recipient settlement prerequisite

V8ContextState can now track up to 64 resolvers for one document on its
creating thread. A future trusted producer must register staged IDs in
increasing order and use a fresh recipient context on navigation. Replies
may arrive out of order. Only InvokeReply (source window, document and request IDs,
status and owned UTF-8 bytes) can travel between threads. The owner must enter the isolate and
call settle outside the registry lock. It checks all three IDs before consuming a request once,
enters the recipient context and defaults to rejection. A trusted caller
would need to reauthorize success independently of the reply. Successful
payloads remain primitive strings, limited to 65536 UTF-16 units. No JSON
objects or foreign Promise values are forwarded. Revocation releases pending
handles without running script in the discarded document.

The Node addon above exercises this internal helper in a second context
with synthetic replies. No production code registers requests or pumps
replies yet. The existing contextBridge Promise path is unchanged.

## Main reply snapshot prerequisite

WindowCalls::snapshot runs on the worker with a native Invoke and its
Promise. It returns no envelope while pending, stopping or after document
revocation or replacement. A rejection becomes an empty failure without
reading its reason. Only primitive strings up to 65536 UTF-16 units that
round-trip through UTF-8 succeed. Main already JSON-encodes handler results.
The snapshot copies those bytes and never parses them or grants authority.

## Hosted delivery checkpoint

WindowCalls::observe binds a Promise to an increasing native request ID
on the worker thread and isolate, up to 64 per live document. The caller
must handle rejection. take_reply polls by window, document and request,
leaves pending work intact and consumes a settled binding once. Revocation
and worker teardown drop the document's handles. No asynchronous callback
retains a pointer to a worker or recipient.

main_reply.mjs supplies already settled Promises from the extracted Main
queue to the addon with fixture IDs. It moves owned replies out of worker
state, destroys that state, then calls settle in a separate recipient
context on the same hosted isolate. It checks out-of-order success and
failure, default denial and cancellation after capture. A separate native
Promise exercises pending-to-ready polling. The positive authorization
exists only in the test.

## Optional owner reply dispatch

emoon_node_env_wait_dispatch_replies accepts a trusted C callback on the
waiting thread. The existing MoonBit entry uses wait_dispatch without a
reply callback. Neither path grants a channel or changes load success.

With a callback, the worker samples each enqueue Promise immediately after
its Node CallbackScope closes. A pending Promise produces no reply and
does not keep the loop alive. Later settlement needs a separate mechanism.
The worker snapshots only live results into a 64-slot FIFO under queue_mu.
Reentrant load admission reserves space for the current job. Publication
never waits for capacity. Overflow or a throwing owner callback reports an
internal error after join.

The owner drains published replies before a subsequent synchronous request.
It releases queue_mu and clears the current load during each callback.
The byte slice expires on return. Revocation purges queued replies for the
window and shutdown drops undelivered turns. An already dequeued turn can
race invalidation. The recipient must check the live document, request and
authority again. Bound native recipients now share the load lifetime described below.

The hosted addon exercises this C API with a synthetic successful load,
a rejection, a pending Promise and a successful string per document.
Only the fixture authorizes settlement on a separate renderer isolate.

## MoonBit owner binding

`NodeEnv::wait_dispatch_replies` copies each borrowed payload into MoonBit
`Bytes` and delivers an owned `InvokeReply` on the waiting thread. The two
closures are borrowed for the wait and retained separately for each call.
The normal entry still uses `wait_dispatch`. It has no bound recipient
and no channel is enabled by the binding.

Run `bash scripts/test_owner_reply.sh` on Linux for the stub smoke and
native MoonBit test. Only its temporary test link substitutes a synthetic
sender for the C wait. The test retains replies across buffer reuse and
wait return. Run `bash scripts/test_hosted_node_ipc.sh` separately for
the real C queue with a hosted Node worker.

## Document lifetime on the window host

At a2569b9, run_renderer in cmd/emoon/window_host.mbt returned -8 even
after successful script evaluation. The local win reference went out of
scope, but rt.windows still owned both contexts. A retry could reuse the
failed script's globals. Normally cmd/emoon/main.mbt called rt.shutdown()
after wait_dispatch returned, destroying the contexts and isolate there.

The first loadFile uses the window's initial isolate. Each later attempt
discards the old isolate before creating fresh preload and renderer realms.
Every failed attempt, including -8, discards both realms before replying.
Window identity and GPUI layout survive. This does not roll back submitted
drawing commands. Bridge proxy bindings live until isolate teardown, and
Promise forwarding uses V8 callback data instead of leaked persistent roots.

The Node 24 addon runs a headless probe with a synthetic positive dispatch
reply. A second worker call reads real renderer state and a bridge result.
Replacement and a test-only cancel call destroy the owner-side isolate with
a pending recipient and verify stale handles fail. This exercises the native
lifetime independently of the MoonBit dispatch tests. No new production
cancel message or successful load mode exists. Visible presentation and an
owner event pump remain unimplemented. The normal loader still reports Interactive GUI unavailable.


## Native owner gate

During synchronous dispatch, V8ContextState::bind_load captures the window,
native token and lifetime from the current load once. The token identifies
a single attempt, independent of URL or window reuse. Only a matching host
reply activates that lifetime. Main replacement, matching enqueue cancellation
and worker exit revoke it. This native check does not replace Main's own
generation check or authorize a channel.

The owner calls stage with a trusted local policy installed at binding.
Absent policy denies all requests. Each accepted request stores its exact
channel and resolver in the context's 64-entry table. A bound context refuses
raw track calls and ignores the legacy authorization flag at settlement.
A withdrawn grant rejects the live Promise. For a revoked document the next
matching settlement drops all roots without entering that context. Otherwise
context teardown releases them. There is no proactive owner wakeup.

The per-load lock serializes revocation with final settlement outside the
registry and queue locks. Policies and resolver hooks must never wait on
Main. Run microtasks separately on the owner. The hosted fixture holds an
actual dequeued successful reply across reload, explicit cancellation and
worker exit. Only the fixture supplies grants and positive load replies.
Normal entry still needs a live window after load, an approved policy,
a preload producer and owner delivery before this gate can be used there.

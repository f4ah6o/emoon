// Node addon test. Borrow the running Node platform, never dispose it.
#include "emoon_node_shim.cpp"
#include <cassert>

namespace {
int32_t dispatch(void*, EmoonSlice request) {
  std::string json(reinterpret_cast<const char*>(request.ptr), request.len);
  if (json == R"(["loadFile",2,"ok",null])") return 2;
  if (json == R"(["loadFile",1,"fail",null])") return -8;
  return 1;
}

thread_local bool allow_once = false;

// Real bare V8 realms on the dispatch owner. Only the integer host reply
// is synthetic. The worker never receives a context or an isolate handle.
struct DocumentProbe {
  uint64_t isolate = 0, preload = 0, renderer = 0;
  int calls = 0, turns = 0, denials = 0;
  uint64_t denied = 0, withdrawn = 0;
  InvokeReply late{};
  void discard() {
    auto& target = *g_contexts.at(renderer);
    v8::Locker lock(target.isolate);
    v8::Isolate::Scope scope(target.isolate);
    v8::HandleScope handles(target.isolate);
    assert(late.success && late.bytes == "deferred");
    assert(target.pending.size() == 1);
    auto promise = target.pending.at(late.request).resolver.Get(target.isolate)->GetPromise();
    assert(!target.settle(late, true));
    assert(target.pending.empty() && promise->State() == v8::Promise::kPending);
  }
  std::thread::id owner = std::this_thread::get_id();
};

int32_t document_dispatch(void* data, EmoonSlice request) {
  auto& p = *static_cast<DocumentProbe*>(data);
  auto bytes = [](std::string_view s) {
    return EmoonSlice{reinterpret_cast<const uint8_t*>(s.data()), s.size()};
  };
  auto eval = [&](std::string_view code) {
    return emoon_v8_eval_script(p.renderer, bytes(code), bytes("page.js"), nullptr);
  };
  std::string_view message(reinterpret_cast<const char*>(request.ptr), request.len);
  ++p.calls;
  if (message == "check") {
    assert(eval("if (++count !== 42 || answer !== 42 || received !== '42') throw Error()").status == EMOON_OK);
    return 1;
  }
  if (p.isolate) {
    p.discard();
    auto revoked = g_contexts.at(p.renderer)->revoked;
    assert(emoon_v8_isolate_destroy(p.isolate).status == EMOON_OK);
    assert(revoked->load());
    assert(!g_contexts.count(p.preload) && !g_contexts.count(p.renderer));
    auto stale = eval("count");
    assert(stale.status == EMOON_ERR_HANDLE_REVOKED);
    emoon_buf_free(stale.error);
    p.isolate = 0;
    if (message == "cancel") return 1;
  }
  assert(emoon_node_current_document());
  p.isolate = emoon_v8_isolate_create().handle;
  p.preload = emoon_v8_context_create(p.isolate, EMOON_CTX_PRELOAD, nullptr, nullptr).handle;
  p.renderer = emoon_v8_context_create(p.isolate, EMOON_CTX_RENDERER, nullptr, nullptr).handle;
  {
    auto& target = *g_contexts.at(p.renderer);
    v8::Locker lock(target.isolate);
    v8::Isolate::Scope scope(target.isolate);
    v8::HandleScope handles(target.isolate);
    auto doc = emoon_node_current_document();
    auto& preload = *g_contexts.at(p.preload);
    assert(preload.bind_load());
    assert(preload.stage(bytes("hosted.read"), bytes("[]")).IsEmpty());
    p.denied = emoon_node_stage_invoke(doc, bytes("hosted.deny"), bytes("[]"));
    assert(p.denied);
    assert(target.bind_load([](int32_t window, uint64_t token, std::string_view name) noexcept {
      return window == 1 && token && (name == "hosted.defer" ||
          name == "hosted.read" || (allow_once && name == "hosted.once"));
    }));
    assert(!target.bind_load());
    assert(target.stage(bytes("unknown"), bytes("[]")).IsEmpty());
    assert(target.track(1, doc, p.denied).IsEmpty());
    assert(emoon_node_stage_invoke(doc, bytes("hosted.pending"), bytes("[]")));
    assert(!target.stage(bytes("hosted.defer"), bytes("[]")).IsEmpty());
    if (p.late.request) assert(!target.settle(p.late, true));
    p.late = {1, doc, target.last_request, {}, false};
    assert(!target.settle(p.late, true));  // No settlement during load.
    allow_once = true;
    auto once = target.stage(bytes("hosted.once"), bytes("[]")).ToLocalChecked();
    once->MarkAsHandled();
    p.withdrawn = target.last_request;
    allow_once = false;
    auto ctx = target.context.Get(target.isolate);
    v8::Context::Scope entered(ctx);
    auto promise = target.stage(bytes("hosted.read"), bytes("[]")).ToLocalChecked();
    assert(ctx->Global()->Set(ctx, v8::String::NewFromUtf8Literal(target.isolate, "reply"),
                              promise).FromMaybe(false));
    assert(target.pending.size() == 3 && current_load->jobs.size() == 5);
  }
  assert(emoon_v8_context_bridge_expose(p.preload, p.renderer, bytes("api"),
      bytes("({read: async () => 42, pending: () => new Promise(() => {})})")).status == EMOON_OK);
  assert(eval(R"JS(
    let count = 41, answer;
    reply.then(v => globalThis.received = v);
    api.read().then(v => answer = v);
    api.pending();
  )JS").status == EMOON_OK);
  return 1;
}

struct Probe {
  uint64_t document = 0, request = 0;
  int loads = 0, deliveries = 0;
};

int32_t stage(void* data, EmoonSlice request) {
  auto& probe = *static_cast<Probe*>(data);
  auto doc = emoon_node_current_document();
  std::string json(reinterpret_cast<const char*>(request.ptr), request.len);
  if (!doc) {
    assert(json == "seen:" + std::to_string(probe.document) + ":" +
                   std::to_string(probe.request));
    ++probe.deliveries;
    return 1;
  }
  uint8_t channel[] = {'t', 0, 'x'}, args[] = {'[', '1', ']'};
  auto submit = [&](uint64_t token) {
    return emoon_node_stage_invoke(token, {channel, 3}, {args, 3});
  };
  assert(doc != probe.document && !submit(probe.document));
  probe.document = doc;
  if (probe.loads == 4) {
    channel[0] = 0xff;
    assert(submit(doc));  // Invalid UTF-8 must never reach JS.
    channel[0] = 't';
  }
  probe.request = submit(doc);
  assert(probe.request);
  if (++probe.loads == 1) {
    for (int i = 1; i < 64; ++i) assert(submit(doc));
    assert(!submit(doc));
  }
  if (probe.loads == 5) assert(submit(doc));  // Revoked by the first callback.
  channel[0] = args[0] = '?';
  return dispatch(nullptr, request);
}

constexpr char delivery[] = R"JS(
  const call = __emoonWindowCall;
  let returned = false;
  const stale = () => call('stale');
  const load = (id, fn, path = 'ok') =>
    call(JSON.stringify(['loadFile', id, path, null]), fn);
  load(1, stale, 'fail');
  load(3, stale);
  load(2, stale);
  call(2, stale);
  load(1, stale);
  const receive = (channel, args, doc, req) => {
    if (!returned || channel !== 't\0x' || args !== '[1]' ||
        typeof doc !== 'bigint' || typeof req !== 'bigint') return stale();
    call('seen:' + doc + ':' + req);
    call(1, receive);
    return Promise.reject(Error('denied'));
  };
  load(1, receive);
  returned = true;
)JS";

constexpr char exercise[] = R"JS((
(call, has = () => true) => {
  const a = () => { throw Error("unexpected delivery") }, b = () => a();
  const load = (id, fn, path = 'ok') =>
    call(JSON.stringify(['loadFile', id, path, null]), fn);
  call('["create","title",10,10]', a);
  if (!has(1)) return false;
  if (load(1, a) !== 1 || load(2, b) !== 2) return false;
  if (!has(1, a) || !has(2, b)) return false;
  load(1, b); call(1, a);
  if (!has(1, b)) return false;
  if (load(1, a, 'fail') !== -8) return false;
  if (!has(1)) return false;
  load(1, a); call(1, a);
  if (!has(1)) return false;
  load(1, a); load(1); load(3, a);
  return has(1) && has(2, b) && has(3);
}
))JS";

// Exercise the real callback on this Node isolate with a bytes-only responder.
// Inspect the persistent handles only here, never from the responder.
void inspect(v8::Local<v8::Context> ctx) {
  NodeEnvState state;
  WindowCalls calls{&state, {}, {}};
  std::thread host([&state] {
    std::unique_lock lock(state.queue_mu);
    for (;;) {
      state.changed.wait(lock, [&] { return state.stopping || !state.request.empty(); });
      if (state.stopping) return;
      state.response = dispatch(nullptr, {
          reinterpret_cast<const uint8_t*>(state.request.data()), state.request.size()});
      state.request.clear();
      state.changed.notify_one();
    }
  });
  auto* iso = ctx->GetIsolate();
  auto data = v8::External::New(iso, &calls);
  auto call = v8::Function::New(ctx, window_call, data).ToLocalChecked();
  auto has = v8::Function::New(ctx, [](const v8::FunctionCallbackInfo<v8::Value>& args) {
    auto& docs = static_cast<WindowCalls*>(args.Data().As<v8::External>()->Value())->documents;
    auto it = docs.find(args[0].As<v8::Int32>()->Value());
    args.GetReturnValue().Set(it == docs.end() ? args[1]->IsUndefined()
        : it->second.enqueue.Get(args.GetIsolate())->StrictEquals(args[1]));
  }, data).ToLocalChecked();
  auto source = v8::String::NewFromUtf8(iso, exercise).ToLocalChecked();
  auto fn = v8::Script::Compile(ctx, source).ToLocalChecked()->Run(ctx).ToLocalChecked();
  v8::Local<v8::Value> argv[] = {call, has};
  auto ok = fn.As<v8::Function>()->Call(ctx, ctx->Global(), 2, argv).ToLocalChecked();
  assert(ok->IsTrue());
  {
    std::lock_guard lock(state.queue_mu);
    state.stopping = true;
    state.changed.notify_one();
  }
  host.join();
}
void recipient(v8::Local<v8::Context> host) {
  auto* iso = host->GetIsolate();
  auto local = v8::Context::New(iso);
  V8ContextState target;
  target.isolate = iso;
  target.context.Reset(iso, local);
  assert(target.track(42, 0, 1).IsEmpty() && target.track(42, 7, 0).IsEmpty());
  assert(target.track(0, 7, 1).IsEmpty());
  auto first = target.track(42, 7, 1).ToLocalChecked();
  assert(first->GetCreationContextChecked() == local);
  assert(target.track(42, 7, 1).IsEmpty() && target.track(42, 8, 2).IsEmpty());
  assert(target.track(43, 7, 2).IsEmpty());
  assert(!target.settle({43, 7, 1, "wrong source", true}, true));
  auto denied = target.track(42, 7, 2).ToLocalChecked();
  denied->MarkAsHandled();
  assert(target.settle({42, 7, 2, "secret", true}));
  assert(denied->State() == v8::Promise::kRejected);
  assert(denied->Result()->StrictEquals(
      v8::String::NewFromUtf8Literal(iso, "emoon: invoke failed")));
  assert(!target.settle({42, 8, 1, "wrong", true}, true));
  assert(!target.settle({42, 7, 3, "unknown", true}, true));
  assert(first->State() == v8::Promise::kPending);
  InvokeReply reply{};
  std::thread producer([&reply] {
    std::string source("a\0b", 3);
    reply = {42, 7, 1, source, true};
    source.clear();
  });
  producer.join();
  assert(target.settle(std::move(reply), true));
  assert(iso->GetCurrentContext() == host);
  assert(first->State() == v8::Promise::kFulfilled);
  v8::String::Utf8Value bytes(iso, first->Result());
  assert(bytes.length() == 3 && !std::memcmp(*bytes, "a\0b", 3));
  assert(!target.settle({42, 7, 1, "again", true}, true));
  assert(target.track(42, 7, 1).IsEmpty());
  for (auto payload : {std::string("\xff"), std::string(65537, 'x'),
                       std::string(3 * 65536 + 1, 'x')}) {
    auto id = target.last_request + 1;
    auto bad = target.track(42, 7, id).ToLocalChecked();
    bad->MarkAsHandled();
    assert(target.settle({42, 7, id, payload, true}, true));
    assert(bad->State() == v8::Promise::kRejected);
  }
  auto stale = target.track(42, 7, 10).ToLocalChecked();
  for (int i = 11; i < 74; ++i) assert(!target.track(42, 7, i).IsEmpty());
  assert(target.track(42, 7, 74).IsEmpty());
  target.revoke();
  assert(target.pending.empty() && target.track(42, 7, 75).IsEmpty());
  assert(!target.settle({42, 7, 10, "late", true}, true));
  assert(stale->State() == v8::Promise::kPending);
}
// Same hosted isolate, separate recipient realm. Only the envelope leaves
// the worker scope. All permissions and identities here are fixture-local.
void deliver_replies(const v8::FunctionCallbackInfo<v8::Value>& args) {
  auto* iso = args.GetIsolate();
  V8ContextState target;
  target.isolate = iso;
  target.context.Reset(iso, v8::Context::New(iso));
  auto good = target.track(1, 17, 1).ToLocalChecked();
  auto bad = target.track(1, 17, 2).ToLocalChecked();
  auto denied = target.track(1, 17, 3).ToLocalChecked();
  auto cancelled = target.track(1, 17, 4).ToLocalChecked();
  bad->MarkAsHandled();
  denied->MarkAsHandled();
  Invoke jobs[] = {{1,17,1,"read","[false]"}, {1,17,2,"read","[true]"},
                   {1,17,3,"read","[]"}, {1,17,4,"read","[]"}};
  std::vector<InvokeReply> replies;
  {
    NodeEnvState state;
    WindowCalls calls{&state, {}, {}};
    calls.documents.emplace(1, WindowCalls::Document{17, {}});
    for (int i = 0; i < 4; ++i) {
      assert(args[i]->IsPromise());
      auto promise = args[i].As<v8::Promise>();
      assert(calls.observe(jobs[i], promise));
      assert(!calls.observe(jobs[i], promise));
    }
    std::thread wrong_owner([&] {
      assert(!calls.take_reply(jobs[0]));
      assert(!target.settle({1, 17, 1, "wrong owner", true}, true));
    });
    wrong_owner.join();
    assert(!calls.take_reply({2,17,1,"",""}));
    assert(!calls.take_reply({1,18,1,"",""}));
    assert(!calls.take_reply({1,17,5,"",""}));
    for (int i : {1, 0, 2, 3}) {
      auto reply = calls.take_reply(jobs[i]);
      assert(reply && !calls.take_reply(jobs[i]));
      replies.push_back(std::move(*reply));
    }
    auto pending = v8::Promise::Resolver::New(iso->GetCurrentContext()).ToLocalChecked();
    Invoke next{1,17,5,"read","[]"};
    assert(calls.observe(next, pending->GetPromise()));
    assert(!calls.take_reply(next));
    pending->Resolve(iso->GetCurrentContext(),
                     v8::String::NewFromUtf8Literal(iso, "ready")).Check();
    auto ready = calls.take_reply(next);
    assert(ready && ready->success && ready->bytes == "ready");
    for (int i = 6; i < 70; ++i) {
      next.request = i;
      assert(calls.observe(next, args[0].As<v8::Promise>()));
    }
    next.request = 70;
    assert(!calls.observe(next, args[0].As<v8::Promise>()));
    calls.revoke(1);
    next.request = 6;
    assert(!calls.take_reply(next));
  }
  assert(target.settle(std::move(replies[0]), true));
  assert(target.settle(std::move(replies[1]), true));
  assert(target.settle(std::move(replies[2])));
  assert(denied->State() == v8::Promise::kRejected);
  target.revoke();
  assert(!target.settle(std::move(replies[3]), true));
  assert(cancelled->State() == v8::Promise::kPending && target.pending.empty());
  assert(good->State() == v8::Promise::kFulfilled && bad->State() == v8::Promise::kRejected);
  auto results = v8::Array::New(iso, 2);
  results->Set(iso->GetCurrentContext(), 0, good->Result()).Check();
  results->Set(iso->GetCurrentContext(), 1, bad->Result()).Check();
  args.GetReturnValue().Set(results);
}

// Test-only worker state. IDs come from native fixtures, never the Promise.
void capture(const v8::FunctionCallbackInfo<v8::Value>& args) {
  assert(args[0]->IsPromise());
  auto promise = args[0].As<v8::Promise>();
  NodeEnvState state;
  WindowCalls calls{&state, {}, {}};
  Invoke job{1, 17, 23, "read", "[]"};
  calls.documents.emplace(1, WindowCalls::Document{17, {}});
  auto reply = calls.snapshot(job, promise);
  calls.revoke(1);
  assert(!calls.snapshot(job, promise));
  calls.documents.emplace(1, WindowCalls::Document{18, {}});
  assert(!calls.snapshot(job, promise));
  state.stopping = true;
  calls.documents.at(1).token = 17;
  assert(!calls.snapshot(job, promise));
  if (!reply) return;
  assert(reply->window == 1 && reply->document == 17 && reply->request == 23);
  if (!reply->success) {
    assert(reply->bytes.empty());
    args.GetReturnValue().Set(false);
    return;
  }
  v8::Local<v8::String> value;
  assert(WindowCalls::decode(args.GetIsolate(), reply->bytes, 65536, &value));
  args.GetReturnValue().Set(value);
}

void check_reply_queue() {
  InvokeReplyQueue<2> queue;
  assert(!queue.try_pop());
  const std::string bytes("a\0b", 3);
  InvokeReply last{2, 9, 1, bytes, true};
  std::thread producer([&] {
    assert(queue.try_push({1, 7, 1, "first", true}));
    assert(queue.try_push({1, 7, 2, {}, false}));
    assert(!queue.try_push(std::move(last)));
  });
  producer.join();  // No recipient was needed to finish publication.
  assert(last.bytes == bytes);
  auto first = queue.try_pop();
  assert(first && first->bytes == "first" && first->success);
  assert(queue.try_push(std::move(last)));  // Reuse the vacated slot.
  auto second = queue.try_pop();
  assert(second && second->request == 2 && !second->success);
  auto third = queue.try_pop();
  assert(third && third->window == 2 && third->document == 9 &&
         third->request == 1 && third->bytes == bytes && third->success);
  assert(queue.empty() && !queue.try_pop());
  assert(queue.try_push({1, 7, 3, {}, false}));
  assert(queue.try_push({2, 9, 2, bytes, true}));
  queue.discard_window(1);
  auto live = queue.try_pop();
  assert(live && live->window == 2 && live->bytes == bytes && queue.empty());
}

void hosted_owner_turn(void* data, int32_t window, uint64_t document,
                       uint64_t request, int32_t success, EmoonSlice bytes) {
  InvokeReply reply{window, document, request,
      std::string(reinterpret_cast<const char*>(bytes.ptr), bytes.len), success == 1};
  auto& p = *static_cast<DocumentProbe*>(data);
  assert(p.owner == std::this_thread::get_id());
  assert(!emoon_node_current_document() && p.calls == 2 * p.turns + 1 + (p.turns == 2));
  auto& target = *g_contexts.at(p.renderer);
  assert(window == 1 && document == target.document);
  if (request == p.denied) {
    assert(!success && bytes.len == 0 && p.denials == p.turns);
    ++p.denials;
    return;
  }
  assert(success == 1 && p.denials == p.turns + 1);
  if (request == p.late.request) {
    p.late = std::move(reply);  // Hold a dequeued reply across invalidation.
    return;
  }
  auto* iso = target.isolate;
  v8::Locker lock(iso);
  v8::Isolate::Scope scope(iso);
  v8::HandleScope handles(iso);
  auto ctx = target.context.Get(iso);
  v8::Context::Scope entered(ctx);
  if (request == p.withdrawn) {
    auto once = target.pending.at(request).resolver.Get(iso)->GetPromise();
    assert(target.settle(reply, true));
    assert(once->State() == v8::Promise::kRejected);
    return;
  }
  auto received = [&] {
    return ctx->Global()->Get(ctx, v8::String::NewFromUtf8Literal(iso, "received"))
        .ToLocalChecked();
  };
  iso->SetMicrotasksPolicy(v8::MicrotasksPolicy::kExplicit);
  assert(target.settle(reply));
  assert(!target.settle(reply));
  assert(received()->IsUndefined());
  iso->PerformMicrotaskCheckpoint();
  assert(received()->StrictEquals(v8::String::NewFromUtf8Literal(iso, "42")));
  ++p.turns;
}
}  // namespace

NODE_MODULE_INIT() {
  NODE_SET_METHOD(exports, "capture", capture);
  NODE_SET_METHOD(exports, "delivery", deliver_replies);
  check_reply_queue();
  recipient(context);
  inspect(context);
  g_platform.reset(node::GetMultiIsolatePlatform(node::GetCurrentEnvironment(context)));
  g_platform_initialized = true;
  EmoonNodeEnvConfig config{};
  config.entry_specifier = {reinterpret_cast<const uint8_t*>("main"), 4};
  std::string program = std::string("if (!") + exercise +
      "(__emoonWindowCall)) throw Error('window call failed')";
  config.bootstrap = {reinterpret_cast<const uint8_t*>(program.data()), program.size()};
  for (int i = 0; i < 3; ++i) {
    auto env = emoon_node_env_start(&config);
    assert(env.status == EMOON_OK);
    if (i == 2) {
      // Cancel while the worker is blocked waiting for a host reply.
      auto& state = *g_node_envs.at(env.handle);
      std::unique_lock lock(state.queue_mu);
      state.changed.wait(lock, [&] { return state.stopping || !state.request.empty(); });
      assert(!state.stopping);
    }
    auto result = i == 2 ? emoon_node_env_shutdown(env.handle)
                         : emoon_node_env_wait_dispatch(env.handle, dispatch, nullptr);
    assert(result.status == EMOON_OK);
  }
  constexpr char lifetime[] = R"JS(
    const call = __emoonWindowCall;
    let loads = 0;
    function load() {
      let returned = false;
      const read = async (channel, args) => {
        if (channel === 'hosted.deny') throw Error('private');
        if (channel === 'hosted.defer') return 'deferred';
        if (channel === 'hosted.once') return 'private';
        if (channel === 'hosted.pending') return new Promise(() => {});
        if (!returned || channel !== 'hosted.read' || args !== '[]') process.abort();
        setImmediate(() => {
          if (call('check') !== 1) throw Error('document lifetime');
          if (++loads < 2) load();
          else if (loads === 2) {
            call(1, read);
            if (call('cancel') !== 1) throw Error('cancel');
            load();
          }
        });
        await Promise.resolve();
        return '42';
      };
      if (call('["loadFile",1,"ok",null]', read) !== 1) throw Error('load');
      returned = true;
    }
    load();
  )JS";
  DocumentProbe document;
  config.bootstrap = {reinterpret_cast<const uint8_t*>(lifetime), sizeof(lifetime) - 1};
  auto hosted = emoon_node_env_start(&config);
  assert(hosted.status == EMOON_OK);
  assert(emoon_node_env_wait_dispatch_replies(hosted.handle, document_dispatch,
      hosted_owner_turn, &document).status == EMOON_OK);
  assert(document.calls == 7 && document.turns == 3);
  document.discard();  // Worker exit with a live recipient and outstanding request.
  assert(emoon_v8_isolate_destroy(document.isolate).status == EMOON_OK);
  assert(!g_isolates.count(document.isolate));
  Probe probe;
  config.bootstrap = {reinterpret_cast<const uint8_t*>(delivery), sizeof(delivery) - 1};
  auto env = emoon_node_env_start(&config);
  assert(env.status == EMOON_OK);
  auto result = emoon_node_env_wait_dispatch(env.handle, stage, &probe);
  assert(result.status == EMOON_OK);
  assert(probe.loads == 5 && probe.deliveries == 1);
  assert(!emoon_node_current_document());
  // Service one load before shutdown takes the registry entry. The next
  // synchronous call proves the worker has queued the first load's work.
  constexpr char cancel[] = R"JS(
    __emoonWindowCall('["loadFile",1,"ok",null]', () => process.abort());
    __emoonWindowCall('barrier');
  )JS";
  config.bootstrap = {reinterpret_cast<const uint8_t*>(cancel), sizeof(cancel) - 1};
  env = emoon_node_env_start(&config);
  assert(env.status == EMOON_OK);
  {
    auto& state = *g_node_envs.at(env.handle);
    std::unique_lock lock(state.queue_mu);
    state.changed.wait(lock, [&] { return state.stopping || !state.request.empty(); });
    assert(!state.stopping && state.batch.document);
    state.batch.jobs.push_back({1, state.batch.document, 1, "test", "[]"});
    state.response = 1;
    state.request.clear();
    state.changed.notify_one();
    state.changed.wait(lock, [&] { return state.stopping || state.request == "barrier"; });
    assert(!state.stopping);
  }
  assert(emoon_node_env_shutdown(env.handle).status == EMOON_OK);
  g_platform.release();
}

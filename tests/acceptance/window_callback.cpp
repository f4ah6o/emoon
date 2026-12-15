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
  WindowCalls calls{&state, {}};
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
        : it->second.Get(args.GetIsolate())->StrictEquals(args[1]));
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
}  // namespace

NODE_MODULE_INIT() {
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
  g_platform.release();
}

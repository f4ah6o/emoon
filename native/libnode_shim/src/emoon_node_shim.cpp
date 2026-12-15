#include "emoon_node_shim.h"

#include <atomic>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <string>
#include <thread>
#include <unordered_map>
#include <vector>

#ifdef EMOON_HAS_LIBNODE
#include <node.h>
#include <uv.h>
#include <v8.h>
#endif

namespace {

EmoonOwnedBuf alloc_owned_string(const std::string& s) {
  if (s.empty()) {
    return EmoonOwnedBuf{nullptr, 0};
  }
  auto* buf = static_cast<uint8_t*>(std::malloc(s.size()));
  if (!buf) {
    return EmoonOwnedBuf{nullptr, 0};
  }
  std::memcpy(buf, s.data(), s.size());
  return EmoonOwnedBuf{buf, s.size()};
}

EmoonResult make_ok(uint64_t handle = 0) {
  return EmoonResult{EMOON_OK, handle, EmoonOwnedBuf{nullptr, 0}};
}

EmoonResult make_err(EmoonStatus code, const std::string& msg) {
  return EmoonResult{static_cast<int32_t>(code), 0, alloc_owned_string(msg)};
}

std::atomic<uint64_t> g_next_handle{1};
std::mutex g_state_mu;
bool g_platform_initialized = false;

#ifdef EMOON_HAS_LIBNODE
std::unique_ptr<node::MultiIsolatePlatform> g_platform;
std::shared_ptr<node::InitializationResult> g_init_result;

struct NodeEnvState {
  EmoonNodeEnvConfig config{};
  std::thread worker;
  uv_loop_t* loop = nullptr;
  uv_async_t wakeup{};
  std::mutex queue_mu;
  std::vector<std::pair<std::string, std::string>> inbox;
  std::atomic<bool> stopping{false};
  node::Environment* env = nullptr;
};

struct V8IsolateState {
  v8::Isolate* isolate = nullptr;
  v8::ArrayBuffer::Allocator* allocator = nullptr;
};

struct V8ContextState {
  uint64_t isolate_handle = 0;
  v8::Isolate* isolate = nullptr;
  v8::Global<v8::Context> context;
  int32_t kind = 0;
  bool revoked = false;
  EmoonHostCallFn host_dispatch = nullptr;
  void* user_data = nullptr;
};

std::unordered_map<uint64_t, std::unique_ptr<NodeEnvState>> g_node_envs;
std::unordered_map<uint64_t, std::unique_ptr<V8IsolateState>> g_isolates;
std::unordered_map<uint64_t, std::unique_ptr<V8ContextState>> g_contexts;

#else

struct StubNodeEnv {
  EmoonNodeEnvConfig config{};
  std::string entry;
  bool stopping = false;
};

struct StubIsolate {
  uint64_t id = 0;
};

struct StubContext {
  uint64_t isolate_handle = 0;
  int32_t kind = 0;
  bool revoked = false;
};

std::unordered_map<uint64_t, std::unique_ptr<StubNodeEnv>> g_stub_envs;
std::unordered_map<uint64_t, std::unique_ptr<StubIsolate>> g_stub_isolates;
std::unordered_map<uint64_t, std::unique_ptr<StubContext>> g_stub_contexts;

#endif

}  // namespace

extern "C" {

void emoon_buf_free(EmoonOwnedBuf buf) {
  if (buf.ptr != nullptr) {
    std::free(buf.ptr);
  }
}

int32_t emoon_should_run_as_node(void) {
  const char* val = std::getenv("ELECTRON_RUN_AS_NODE");
  if (val == nullptr || val[0] == '\0' || std::strcmp(val, "0") == 0) {
    return 0;
  }
  return 1;
}

int32_t emoon_run_as_node_cli(int argc, char** argv) {
#ifdef EMOON_HAS_LIBNODE
  // Strip Electron-only launcher variable before passing into child Node mode
  // so grandchildren do not accidentally inherit ELECTRON_RUN_AS_NODE unless
  // explicitly set by the caller.
  unsetenv("ELECTRON_RUN_AS_NODE");
  return node::Start(argc, argv);
#else
  (void)argc;
  (void)argv;
  return 127;
#endif
}

EmoonResult emoon_node_platform_init(int32_t thread_pool_size) {
  try {
    std::lock_guard<std::mutex> lock(g_state_mu);
    if (g_platform_initialized) {
      return make_err(EMOON_ERR_ALREADY_INITIALIZED, "libnode platform already initialized");
    }
    if (thread_pool_size <= 0) {
      thread_pool_size = 4;
    }
#ifdef EMOON_HAS_LIBNODE
    std::vector<std::string> args = {"emoon"};
    g_init_result = node::InitializeOncePerProcess(
        args,
        {node::ProcessInitializationFlags::kNoInitializeV8,
         node::ProcessInitializationFlags::kNoInitializeNodeV8Platform});
    if (g_init_result->early_return()) {
      return make_err(EMOON_ERR_INTERNAL, "node::InitializeOncePerProcess early return");
    }
    g_platform = node::MultiIsolatePlatform::Create(thread_pool_size);
    v8::V8::InitializePlatform(g_platform.get());
    v8::V8::Initialize();
#endif
    g_platform_initialized = true;
    return make_ok(1);
  } catch (const std::exception& e) {
    return make_err(EMOON_ERR_INTERNAL, e.what());
  } catch (...) {
    return make_err(EMOON_ERR_INTERNAL, "unknown C++ exception in emoon_node_platform_init");
  }
}

EmoonResult emoon_node_platform_shutdown(void) {
  try {
    std::lock_guard<std::mutex> lock(g_state_mu);
    if (!g_platform_initialized) {
      return make_ok(0);
    }
#ifdef EMOON_HAS_LIBNODE
    g_contexts.clear();
    g_isolates.clear();
    g_node_envs.clear();
    v8::V8::Dispose();
    v8::V8::DisposePlatform();
    g_platform.reset();
    node::TearDownOncePerProcess();
#else
    g_stub_contexts.clear();
    g_stub_isolates.clear();
    g_stub_envs.clear();
#endif
    g_platform_initialized = false;
    return make_ok(0);
  } catch (const std::exception& e) {
    return make_err(EMOON_ERR_INTERNAL, e.what());
  } catch (...) {
    return make_err(EMOON_ERR_INTERNAL, "unknown C++ exception in emoon_node_platform_shutdown");
  }
}

EmoonResult emoon_node_env_start(const EmoonNodeEnvConfig* config) {
  try {
    if (config == nullptr || config->entry_specifier.ptr == nullptr) {
      return make_err(EMOON_ERR_INVALID_ARG, "null config or entry_specifier");
    }
    std::lock_guard<std::mutex> lock(g_state_mu);
    if (!g_platform_initialized) {
      return make_err(EMOON_ERR_NOT_INITIALIZED, "call emoon_node_platform_init first");
    }
    uint64_t handle = g_next_handle.fetch_add(1);
#ifdef EMOON_HAS_LIBNODE
    auto state = std::make_unique<NodeEnvState>();
    state->config = *config;
    std::string exec_path(
        reinterpret_cast<const char*>(config->exec_path.ptr),
        config->exec_path.len);
    std::string entry(
        reinterpret_cast<const char*>(config->entry_specifier.ptr),
        config->entry_specifier.len);
    NodeEnvState* raw = state.get();
    state->worker = std::thread([raw, exec_path, entry]() {
      std::vector<std::string> errors;
      std::vector<std::string> args = {exec_path.empty() ? "emoon" : exec_path};
      std::vector<std::string> exec_args;
      auto setup = node::CommonEnvironmentSetup::Create(
          g_platform.get(), &errors, args, exec_args);
      if (!setup) {
        return;
      }
      raw->loop = setup->event_loop();
      raw->env = setup->env();
      uv_async_init(raw->loop, &raw->wakeup, [](uv_async_t* h) {
        auto* s = static_cast<NodeEnvState*>(h->data);
        if (s->stopping.load()) {
          node::Stop(s->env);
        }
      });
      raw->wakeup.data = raw;
      {
        v8::Isolate* iso = setup->isolate();
        v8::Locker locker(iso);
        v8::Isolate::Scope iso_scope(iso);
        v8::HandleScope handle_scope(iso);
        v8::Context::Scope ctx_scope(setup->context());
        std::string bootstrap =
            "const mod = require('node:module');\n"
            "globalThis.__emoonEntry = " + std::string("'") + entry + "';\n";
        (void)node::LoadEnvironment(setup->env(), bootstrap.c_str());
        (void)node::SpinEventLoop(setup->env());
      }
      uv_close(reinterpret_cast<uv_handle_t*>(&raw->wakeup), nullptr);
      uv_run(raw->loop, UV_RUN_NOWAIT);
    });
    g_node_envs.emplace(handle, std::move(state));
    return make_ok(handle);
#else
    auto state = std::make_unique<StubNodeEnv>();
    state->config = *config;
    state->entry.assign(
        reinterpret_cast<const char*>(config->entry_specifier.ptr),
        config->entry_specifier.len);
    g_stub_envs.emplace(handle, std::move(state));
    return make_err(
        EMOON_ERR_NOT_INITIALIZED,
        "libnode static library not linked (build via moon run scripts/build_libnode.mbtx --target native)");
#endif
  } catch (const std::exception& e) {
    return make_err(EMOON_ERR_INTERNAL, e.what());
  } catch (...) {
    return make_err(EMOON_ERR_INTERNAL, "unknown C++ exception in emoon_node_env_start");
  }
}

EmoonResult emoon_node_env_post_message(
    EmoonNodeEnvHandle env,
    EmoonSlice channel,
    EmoonSlice payload) {
  try {
    std::lock_guard<std::mutex> lock(g_state_mu);
#ifdef EMOON_HAS_LIBNODE
    auto it = g_node_envs.find(env);
    if (it == g_node_envs.end()) {
      return make_err(EMOON_ERR_HANDLE_REVOKED, "invalid NodeEnv handle");
    }
    if (it->second->stopping.load()) {
      return make_err(EMOON_ERR_SHUTDOWN_IN_PROGRESS, "NodeEnv is shutting down");
    }
    {
      std::lock_guard<std::mutex> q_lock(it->second->queue_mu);
      it->second->inbox.emplace_back(
          std::string(reinterpret_cast<const char*>(channel.ptr), channel.len),
          std::string(reinterpret_cast<const char*>(payload.ptr), payload.len));
    }
    if (it->second->loop != nullptr) {
      uv_async_send(&it->second->wakeup);
    }
    return make_ok(env);
#else
    (void)channel;
    (void)payload;
    if (g_stub_envs.find(env) == g_stub_envs.end()) {
      return make_err(EMOON_ERR_HANDLE_REVOKED, "invalid NodeEnv handle");
    }
    return make_ok(env);
#endif
  } catch (const std::exception& e) {
    return make_err(EMOON_ERR_INTERNAL, e.what());
  } catch (...) {
    return make_err(EMOON_ERR_INTERNAL, "unknown C++ exception in emoon_node_env_post_message");
  }
}

EmoonResult emoon_node_env_shutdown(EmoonNodeEnvHandle env) {
  try {
#ifdef EMOON_HAS_LIBNODE
    std::unique_ptr<NodeEnvState> owned;
    {
      std::lock_guard<std::mutex> lock(g_state_mu);
      auto it = g_node_envs.find(env);
      if (it == g_node_envs.end()) {
        return make_ok(0);
      }
      owned = std::move(it->second);
      g_node_envs.erase(it);
    }
    owned->stopping.store(true);
    if (owned->loop != nullptr) {
      uv_async_send(&owned->wakeup);
    }
    if (owned->worker.joinable()) {
      owned->worker.join();
    }
    return make_ok(0);
#else
    std::lock_guard<std::mutex> lock(g_state_mu);
    g_stub_envs.erase(env);
    return make_ok(0);
#endif
  } catch (const std::exception& e) {
    return make_err(EMOON_ERR_INTERNAL, e.what());
  } catch (...) {
    return make_err(EMOON_ERR_INTERNAL, "unknown C++ exception in emoon_node_env_shutdown");
  }
}

EmoonResult emoon_v8_isolate_create(void) {
  try {
    std::lock_guard<std::mutex> lock(g_state_mu);
    if (!g_platform_initialized) {
      return make_err(EMOON_ERR_NOT_INITIALIZED, "call emoon_node_platform_init first");
    }
    uint64_t handle = g_next_handle.fetch_add(1);
#ifdef EMOON_HAS_LIBNODE
    auto state = std::make_unique<V8IsolateState>();
    state->allocator = v8::ArrayBuffer::Allocator::NewDefaultAllocator();
    v8::Isolate::CreateParams params;
    params.array_buffer_allocator = state->allocator;
    state->isolate = v8::Isolate::New(params);
    g_isolates.emplace(handle, std::move(state));
#else
    auto state = std::make_unique<StubIsolate>();
    state->id = handle;
    g_stub_isolates.emplace(handle, std::move(state));
#endif
    return make_ok(handle);
  } catch (const std::exception& e) {
    return make_err(EMOON_ERR_INTERNAL, e.what());
  } catch (...) {
    return make_err(EMOON_ERR_INTERNAL, "unknown C++ exception in emoon_v8_isolate_create");
  }
}

EmoonResult emoon_v8_isolate_destroy(EmoonV8IsolateHandle iso) {
  try {
    std::lock_guard<std::mutex> lock(g_state_mu);
#ifdef EMOON_HAS_LIBNODE
    auto it = g_isolates.find(iso);
    if (it == g_isolates.end()) {
      return make_ok(0);
    }
    for (auto cit = g_contexts.begin(); cit != g_contexts.end();) {
      if (cit->second->isolate_handle == iso) {
        cit->second->context.Reset();
        cit = g_contexts.erase(cit);
      } else {
        ++cit;
      }
    }
    it->second->isolate->Dispose();
    delete it->second->allocator;
    g_isolates.erase(it);
#else
    g_stub_isolates.erase(iso);
#endif
    return make_ok(0);
  } catch (const std::exception& e) {
    return make_err(EMOON_ERR_INTERNAL, e.what());
  } catch (...) {
    return make_err(EMOON_ERR_INTERNAL, "unknown C++ exception in emoon_v8_isolate_destroy");
  }
}

EmoonResult emoon_v8_context_create(
    EmoonV8IsolateHandle iso,
    int32_t kind,
    EmoonHostCallFn host_dispatch,
    void* user_data) {
  try {
    std::lock_guard<std::mutex> lock(g_state_mu);
    uint64_t handle = g_next_handle.fetch_add(1);
#ifdef EMOON_HAS_LIBNODE
    auto it = g_isolates.find(iso);
    if (it == g_isolates.end()) {
      return make_err(EMOON_ERR_HANDLE_REVOKED, "invalid V8 isolate handle");
    }
    v8::Isolate* v8_iso = it->second->isolate;
    v8::Locker locker(v8_iso);
    v8::Isolate::Scope iso_scope(v8_iso);
    v8::HandleScope hs(v8_iso);
    v8::Local<v8::Context> ctx = v8::Context::New(v8_iso);
    auto state = std::make_unique<V8ContextState>();
    state->isolate_handle = iso;
    state->isolate = v8_iso;
    state->context.Reset(v8_iso, ctx);
    state->kind = kind;
    state->host_dispatch = host_dispatch;
    state->user_data = user_data;
    g_contexts.emplace(handle, std::move(state));
#else
    (void)host_dispatch;
    (void)user_data;
    if (g_stub_isolates.find(iso) == g_stub_isolates.end()) {
      return make_err(EMOON_ERR_HANDLE_REVOKED, "invalid V8 isolate handle");
    }
    auto state = std::make_unique<StubContext>();
    state->isolate_handle = iso;
    state->kind = kind;
    g_stub_contexts.emplace(handle, std::move(state));
#endif
    return make_ok(handle);
  } catch (const std::exception& e) {
    return make_err(EMOON_ERR_INTERNAL, e.what());
  } catch (...) {
    return make_err(EMOON_ERR_INTERNAL, "unknown C++ exception in emoon_v8_context_create");
  }
}

EmoonResult emoon_v8_context_revoke_handles(EmoonV8ContextHandle ctx) {
  std::lock_guard<std::mutex> lock(g_state_mu);
#ifdef EMOON_HAS_LIBNODE
  auto it = g_contexts.find(ctx);
  if (it != g_contexts.end()) {
    it->second->revoked = true;
  }
#else
  auto it = g_stub_contexts.find(ctx);
  if (it != g_stub_contexts.end()) {
    it->second->revoked = true;
  }
#endif
  return make_ok(0);
}

EmoonResult emoon_v8_context_destroy(EmoonV8ContextHandle ctx) {
  std::lock_guard<std::mutex> lock(g_state_mu);
#ifdef EMOON_HAS_LIBNODE
  auto it = g_contexts.find(ctx);
  if (it != g_contexts.end()) {
    it->second->context.Reset();
    g_contexts.erase(it);
  }
#else
  g_stub_contexts.erase(ctx);
#endif
  return make_ok(0);
}

EmoonResult emoon_v8_eval_script(
    EmoonV8ContextHandle ctx,
    EmoonSlice source,
    EmoonSlice filename,
    EmoonOwnedBuf* out_json) {
  try {
    if (out_json != nullptr) {
      *out_json = EmoonOwnedBuf{nullptr, 0};
    }
    std::lock_guard<std::mutex> lock(g_state_mu);
#ifdef EMOON_HAS_LIBNODE
    auto it = g_contexts.find(ctx);
    if (it == g_contexts.end() || it->second->revoked) {
      return make_err(EMOON_ERR_HANDLE_REVOKED, "context revoked or invalid");
    }
    v8::Isolate* iso = it->second->isolate;
    v8::Locker locker(iso);
    v8::Isolate::Scope iso_scope(iso);
    v8::HandleScope hs(iso);
    v8::Local<v8::Context> local_ctx = it->second->context.Get(iso);
    v8::Context::Scope ctx_scope(local_ctx);
    v8::TryCatch try_catch(iso);

    v8::Local<v8::String> src =
        v8::String::NewFromUtf8(
            iso,
            reinterpret_cast<const char*>(source.ptr),
            v8::NewStringType::kNormal,
            static_cast<int>(source.len))
            .ToLocalChecked();
    v8::Local<v8::String> name =
        v8::String::NewFromUtf8(
            iso,
            reinterpret_cast<const char*>(filename.ptr),
            v8::NewStringType::kNormal,
            static_cast<int>(filename.len))
            .ToLocalChecked();
    v8::ScriptOrigin origin(name);
    v8::Local<v8::Script> script;
    if (!v8::Script::Compile(local_ctx, src, &origin).ToLocal(&script)) {
      v8::String::Utf8Value err(iso, try_catch.Exception());
      return make_err(EMOON_ERR_JS_EXCEPTION, *err ? *err : "compile error");
    }
    v8::Local<v8::Value> res;
    if (!script->Run(local_ctx).ToLocal(&res)) {
      v8::String::Utf8Value err(iso, try_catch.Exception());
      return make_err(EMOON_ERR_JS_EXCEPTION, *err ? *err : "runtime error");
    }
    if (out_json != nullptr && !res->IsUndefined()) {
      v8::Local<v8::String> json_str;
      if (v8::JSON::Stringify(local_ctx, res).ToLocal(&json_str)) {
        v8::String::Utf8Value utf8(iso, json_str);
        if (*utf8) {
          *out_json = alloc_owned_string(std::string(*utf8, utf8.length()));
        }
      }
    }
    return make_ok(0);
#else
    (void)source;
    (void)filename;
    auto it = g_stub_contexts.find(ctx);
    if (it == g_stub_contexts.end() || it->second->revoked) {
      return make_err(EMOON_ERR_HANDLE_REVOKED, "context revoked or invalid");
    }
    return make_err(
        EMOON_ERR_NOT_INITIALIZED,
        "libnode static library not linked (build via moon run scripts/build_libnode.mbtx --target native)");
#endif
  } catch (const std::exception& e) {
    return make_err(EMOON_ERR_INTERNAL, e.what());
  } catch (...) {
    return make_err(EMOON_ERR_INTERNAL, "unknown C++ exception in emoon_v8_eval_script");
  }
}

EmoonResult emoon_v8_eval_module(
    EmoonV8ContextHandle ctx,
    EmoonSlice source,
    EmoonSlice specifier,
    EmoonOwnedBuf* out_json) {
  return emoon_v8_eval_script(ctx, source, specifier, out_json);
}

EmoonResult emoon_v8_context_bridge_expose(
    EmoonV8ContextHandle preload_ctx,
    EmoonV8ContextHandle renderer_ctx,
    EmoonSlice api_key,
    EmoonSlice descriptor_json) {
  try {
    std::lock_guard<std::mutex> lock(g_state_mu);
#ifdef EMOON_HAS_LIBNODE
    auto pit = g_contexts.find(preload_ctx);
    auto rit = g_contexts.find(renderer_ctx);
    if (pit == g_contexts.end() || rit == g_contexts.end() ||
        pit->second->revoked || rit->second->revoked) {
      return make_err(EMOON_ERR_HANDLE_REVOKED, "preload or renderer context invalid/revoked");
    }
    v8::Isolate* iso = rit->second->isolate;
    v8::Locker locker(iso);
    v8::Isolate::Scope iso_scope(iso);
    v8::HandleScope hs(iso);
    v8::Local<v8::Context> r_ctx = rit->second->context.Get(iso);
    v8::Context::Scope ctx_scope(r_ctx);
    v8::TryCatch try_catch(iso);

    std::string key(reinterpret_cast<const char*>(api_key.ptr), api_key.len);
    std::string desc(reinterpret_cast<const char*>(descriptor_json.ptr), descriptor_json.len);
    v8::Local<v8::String> json_v8 =
        v8::String::NewFromUtf8(iso, desc.data(), v8::NewStringType::kNormal, static_cast<int>(desc.size()))
            .ToLocalChecked();
    v8::Local<v8::Value> parsed;
    if (!v8::JSON::Parse(r_ctx, json_v8).ToLocal(&parsed)) {
      v8::String::Utf8Value err(iso, try_catch.Exception());
      return make_err(EMOON_ERR_JS_EXCEPTION, *err ? *err : "invalid contextBridge descriptor JSON");
    }
    // Deep-freeze the cloned object inside the Renderer Realm so no prototype/reference leaks.
    const char* freeze_src =
        "(function deepFreeze(v){if(v&&typeof v==='object'){Object.freeze(v);"
        "for(const k of Object.keys(v))deepFreeze(v[k]);}return v;})";
    v8::Local<v8::String> fn_str =
        v8::String::NewFromUtf8(iso, freeze_src).ToLocalChecked();
    v8::Local<v8::Script> fn_script = v8::Script::Compile(r_ctx, fn_str).ToLocalChecked();
    v8::Local<v8::Function> freeze_fn = fn_script->Run(r_ctx).ToLocalChecked().As<v8::Function>();
    v8::Local<v8::Value> argv[1] = {parsed};
    v8::Local<v8::Value> frozen;
    if (!freeze_fn->Call(r_ctx, v8::Undefined(iso), 1, argv).ToLocal(&frozen)) {
      v8::String::Utf8Value err(iso, try_catch.Exception());
      return make_err(EMOON_ERR_JS_EXCEPTION, *err ? *err : "contextBridge freeze failed");
    }
    v8::Local<v8::String> key_v8 =
        v8::String::NewFromUtf8(iso, key.data(), v8::NewStringType::kNormal, static_cast<int>(key.size()))
            .ToLocalChecked();
    if (!r_ctx->Global()->Set(r_ctx, key_v8, frozen).FromMaybe(false)) {
      return make_err(EMOON_ERR_JS_EXCEPTION, "failed to define exposed API on Renderer global");
    }
    return make_ok(0);
#else
    (void)api_key;
    (void)descriptor_json;
    if (g_stub_contexts.find(preload_ctx) == g_stub_contexts.end() ||
        g_stub_contexts.find(renderer_ctx) == g_stub_contexts.end()) {
      return make_err(EMOON_ERR_HANDLE_REVOKED, "preload or renderer context invalid");
    }
    return make_ok(0);
#endif
  } catch (const std::exception& e) {
    return make_err(EMOON_ERR_INTERNAL, e.what());
  } catch (...) {
    return make_err(EMOON_ERR_INTERNAL, "unknown C++ exception in emoon_v8_context_bridge_expose");
  }
}

EmoonResult emoon_v8_perform_microtask_checkpoint(EmoonV8IsolateHandle iso) {
  std::lock_guard<std::mutex> lock(g_state_mu);
#ifdef EMOON_HAS_LIBNODE
  auto it = g_isolates.find(iso);
  if (it == g_isolates.end()) {
    return make_err(EMOON_ERR_HANDLE_REVOKED, "invalid V8 isolate handle");
  }
  v8::Isolate* v8_iso = it->second->isolate;
  v8::Locker locker(v8_iso);
  v8::Isolate::Scope iso_scope(v8_iso);
  v8_iso->PerformMicrotaskCheckpoint();
#else
  if (g_stub_isolates.find(iso) == g_stub_isolates.end()) {
    return make_err(EMOON_ERR_HANDLE_REVOKED, "invalid V8 isolate handle");
  }
#endif
  return make_ok(0);
}

EmoonSlice emoon_node_shim_version(void) {
#ifdef EMOON_HAS_LIBNODE
  static const char kVer[] = "libnode:24.22.3";
#else
  static const char kVer[] = "shim-stub:24.22.3";
#endif
  return EmoonSlice{reinterpret_cast<const uint8_t*>(kVer), sizeof(kVer) - 1};
}

}  // extern "C"

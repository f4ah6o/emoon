#include "emoon_node_shim.h"

#include <array>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdlib>
#include <cstring>
#include <list>
#include <memory>
#include <mutex>
#include <new>
#include <optional>
#include <string>
#include <string_view>
#include <iterator>
#include <limits>
#include <thread>
#include <unordered_map>
#include <vector>

#ifdef EMOON_HAS_LIBNODE
#include <node.h>
#include <node_version.h>
#include <uv.h>
#include <v8.h>
#include "local_modules.h"
#include "web_random.h"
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

v8::Isolate* context_isolate(v8::Local<v8::Context> context) {
  if (context.IsEmpty()) return nullptr;
#if NODE_MAJOR_VERSION >= 26
  // V8 >= 15 removed Context::GetIsolate. These entry points execute inside
  // an entered isolate; callers also check the context's owner/state.
  return v8::Isolate::GetCurrent();
#else
  return context->GetIsolate();
#endif
}

struct Invoke {
  int32_t window;
  uint64_t document, request;
  std::string channel, args;
};

enum class OwnerJobKind { Invoke, WindowClose, MenuQuit };

// Posted by the owner after startup. Document invokes are checked against the
// live document map before entering Main; window-close and menu-quit jobs carry
// only an opaque native window ID and never depend on an IPC document.
struct OwnerJob {
  OwnerJobKind kind = OwnerJobKind::Invoke;
  int32_t window = 0;
  uint64_t document = 0, request = 0;
  uint64_t native_window_id = 0;
  std::string channel, args;
};

constexpr uint64_t max_safe_js_integer = (uint64_t{1} << 53) - 1;

// Main-to-owner one-way event. The worker resolves the target document at
// enqueue time; the owner rechecks it before entering the preload realm.
struct Notification {
  int32_t window;
  uint64_t document;
  uint64_t send_id;
  std::string channel, args;
};

// Only this value may travel from a producer to the recipient.
struct InvokeReply {
  int32_t window;
  uint64_t document, request;
  std::string bytes;
  bool success = false;
};

// Caller serializes access (queue_mu for dispatch). Neither side waits for
// the other to consume or produce. A full queue leaves the reply with its
// producer. The recipient must still check document authority after dequeue.
template <size_t Capacity>
class InvokeReplyQueue {
  static_assert(Capacity > 0);
  std::array<std::optional<InvokeReply>, Capacity> slots;
  size_t head = 0, count = 0;

 public:
  void discard_window(int32_t window) noexcept {
    for (size_t remaining = count; remaining; --remaining) {
      auto reply = try_pop();
      if (reply->window != window) try_push(std::move(*reply));
    }
  }

  bool empty() const noexcept { return count == 0; }

  bool try_push(InvokeReply&& reply) noexcept {
    if (count == Capacity) return false;
    slots[(head + count) % Capacity].emplace(std::move(reply));
    ++count;
    return true;
  }

  std::optional<InvokeReply> try_pop() noexcept {
    if (empty()) return {};
    auto reply = std::move(slots[head]);
    slots[head].reset();
    head = (head + 1) % Capacity;
    --count;
    return reply;
  }
};

// One per native load token. No V8 handles cross threads. Serialize the
// final recipient turn with Main cancellation, never under queue_mu.
// Recipient turns must not wait on Main or pump application microtasks.
struct DocumentAuthority {
  enum Phase { Loading, Live, Revoked };
  std::recursive_mutex mu;  // Resolver hooks may reenter on the owner.
  Phase phase = Loading;
  void commit() {
    std::lock_guard lock(mu);
    if (phase == Loading) phase = Live;
  }
  void revoke() {
    std::lock_guard lock(mu);
    phase = Revoked;
  }
};

// Handed to the owner only while window_call sleeps on the reply.
struct LoadBatch {
  // A synchronous test-driver reply belongs to one owner dispatch. Never
  // retain handles or share V8 objects across the two isolates.
  std::string test_json;
  int32_t window = 0;
  uint64_t document = 0;
  size_t capacity = 0;
  std::list<Invoke> jobs;
  std::shared_ptr<DocumentAuthority> authority;
};
struct NodeEnvState;
thread_local LoadBatch* current_load = nullptr;
thread_local NodeEnvState* current_owner_env = nullptr;

struct NodeEnvState {
  LoadBatch batch;
  InvokeReplyQueue<64> replies;
  bool capture_replies = false;  // Published by the first load response.
  bool overflow = false;
  // One synchronous caller (Main JS), one consumer (the runtime owner).
  std::condition_variable changed;
  std::string request;
  int32_t response = 0;
  int exit_code = 1;
  std::optional<int> requested_exit;  // Main worker only; Stop makes SpinEventLoop empty.
  std::thread worker;
  uv_loop_t* loop = nullptr;
  uv_async_t wakeup{};
  std::mutex queue_mu;
  std::vector<std::pair<std::string, std::string>> inbox;
  std::vector<OwnerJob> owner_jobs;
  std::list<Notification> notifications;
  struct SyncIpcRequest {
    bool pending = false;
    bool done = false;
    int32_t window = 0;
    std::string channel;
    std::string args_json;
    bool ok = false;
    std::string reply_json;
  };
  SyncIpcRequest sync_ipc;
  std::condition_variable sync_changed;
  std::atomic<bool> stopping{false};
  node::Environment* env = nullptr;
};

// Lives on the Node worker stack, never in the shared environment registry.
// Each load has its own enqueue function, also used as its revocation token.
struct WindowCalls {
  NodeEnvState* state;
  struct Document {
    uint64_t token;
    v8::Global<v8::Function> enqueue;
    std::shared_ptr<DocumentAuthority> authority{};
    uint64_t last_observed = 0;
    struct Observed {
      v8::Global<v8::Promise> promise;
      bool resource;
    };
    std::unordered_map<uint64_t, Observed> observed{};
  };
  std::unordered_map<int32_t, Document> documents;
  std::list<Invoke> ready;
  bool draining = false;
  uv_timer_t reply_timer{};
  uv_loop_t* reply_loop = nullptr;
  bool reply_timer_initialized = false;
  bool reply_timer_running = false;

  const std::thread::id owner = std::this_thread::get_id();
  v8::Isolate* worker_isolate = v8::Isolate::GetCurrent();

  bool on_worker() const {
    return owner == std::this_thread::get_id() && worker_isolate &&
           worker_isolate == v8::Isolate::GetCurrent();
  }

  // Bind once in native dispatch order. The caller handles rejection as in
  // drain. No JS continuation holds a pointer to this stack or the recipient.
  bool owns_sampled_promise(v8::Local<v8::Promise> promise) const {
    if (!on_worker() || promise.IsEmpty()) return false;
#if NODE_MAJOR_VERSION >= 26
    // These private consumers only see Promises returned by a Call in the
    // worker's Node context or reloaded from that isolate's Globals.
    return true;
#else
    return promise->GetIsolate() == worker_isolate;
#endif
  }

  bool observe(const Invoke& job, v8::Local<v8::Promise> promise) {
    if (!owns_sampled_promise(promise) || state->stopping.load() ||
        job.window <= 0 || !job.document)
      return false;
    auto it = documents.find(job.window);
    if (it == documents.end() || it->second.token != job.document) return false;
    auto& doc = it->second;
    if (job.request <= doc.last_observed || doc.observed.size() >= 64) return false;
    doc.observed.emplace(job.request, decltype(doc.observed)::mapped_type{
        v8::Global<v8::Promise>(worker_isolate, promise),
        job.channel == "emoon:internal:renderer-resource"});
    doc.last_observed = job.request;
    return true;
  }

  std::optional<InvokeReply> take_reply(const Invoke& job) {
    if (!on_worker() || state->stopping.load()) return {};
    auto it = documents.find(job.window);
    if (it == documents.end() || it->second.token != job.document) return {};
    auto& observed = it->second.observed;
    auto slot = observed.find(job.request);
    if (slot == observed.end()) return {};
    v8::HandleScope scope(worker_isolate);
    auto promise = slot->second.promise.Get(worker_isolate);
    const bool resource = slot->second.resource;
    if (promise->State() == v8::Promise::kPending) return {};
    observed.erase(slot);
    return snapshot(job, promise, resource);
  }

  void revoke(int32_t id) {
    auto it = documents.find(id);
    if (it != documents.end() && it->second.authority)
      it->second.authority->revoke();
    {
      std::lock_guard lock(state->queue_mu);
      state->replies.discard_window(id);
    }
    documents.erase(id);
    ready.remove_if([id](const Invoke& job) { return job.window == id; });
    if (ready.empty() && state->loop)
      uv_unref(reinterpret_cast<uv_handle_t*>(&state->wakeup));
  }

  void service_sync_ipc() {
    if (!on_worker() || state->stopping.load()) return;
    int32_t win_id = 0;
    std::string channel;
    std::string args_json;
    {
      std::lock_guard lock(state->queue_mu);
      if (!state->sync_ipc.pending) return;
      win_id = state->sync_ipc.window;
      channel = state->sync_ipc.channel;
      args_json = state->sync_ipc.args_json;
    }
    bool ok = false;
    std::string reply_json = "undefined";
    {
      v8::HandleScope scope(worker_isolate);
      auto ctx = worker_isolate->GetCurrentContext();
      if (!ctx.IsEmpty()) {
        v8::TryCatch caught(worker_isolate);
        v8::Local<v8::Value> handler_val;
        v8::Local<v8::String> ch_str;
        v8::Local<v8::String> args_str;
        if (ctx->Global()->Get(ctx, v8::String::NewFromUtf8Literal(
                worker_isolate, "__emoonHandleSyncIpc")).ToLocal(&handler_val) &&
            handler_val->IsFunction() &&
            decode(worker_isolate, channel, 256, &ch_str) &&
            decode(worker_isolate, args_json, 65536, &args_str)) {
          v8::Local<v8::Value> argv[3] = {
            v8::Int32::New(worker_isolate, win_id),
            ch_str,
            args_str,
          };
          v8::Local<v8::Value> res;
          if (handler_val.As<v8::Function>()->Call(
                  ctx, v8::Undefined(worker_isolate), 3, argv).ToLocal(&res) &&
              !caught.HasCaught() && res->IsString() &&
              res.As<v8::String>()->Length() <= 1024 * 1024) {
            v8::String::Utf8Value utf8(worker_isolate, res);
            if (*utf8) {
              reply_json.assign(*utf8, utf8.length());
              ok = true;
            }
          }
        }
      }
    }
    {
      std::lock_guard lock(state->queue_mu);
      state->sync_ipc.ok = ok;
      state->sync_ipc.reply_json = std::move(reply_json);
      state->sync_ipc.pending = false;
      state->sync_ipc.done = true;
    }
    state->sync_changed.notify_one();
  }

  // V8 replaces malformed UTF-8. Never turn invalid bytes into another channel.
  static bool decode(v8::Isolate* iso, const std::string& bytes, int limit,
                     v8::Local<v8::String>* out) {
    if (!v8::String::NewFromUtf8(iso, bytes.data(), v8::NewStringType::kNormal,
                                 bytes.size()).ToLocal(out) || (*out)->Length() > limit)
      return false;
    v8::String::Utf8Value encoded(iso, *out);
    return *encoded && static_cast<size_t>(encoded.length()) == bytes.size() &&
           std::memcmp(*encoded, bytes.data(), bytes.size()) == 0;
  }

  // Worker only. The caller owns the Promise and handles rejection. Never
  // inspect a rejection reason, coerce an object or retain a V8 handle here.
  std::optional<InvokeReply> snapshot(const Invoke& job,
                                      v8::Local<v8::Promise> promise, bool resource) const {
    if (!owns_sampled_promise(promise)) return {};
    auto it = documents.find(job.window);
    if (state->stopping.load() || job.window <= 0 || !job.document || !job.request ||
        it == documents.end() || it->second.token != job.document ||
        promise->State() == v8::Promise::kPending) return std::nullopt;
    InvokeReply reply{job.window, job.document, job.request, {}};
    if (promise->State() == v8::Promise::kRejected) return reply;
    auto value = promise->Result();
    // Only the reserved asset channel carries base64 bodies up to 8 MiB.
    const int limit = resource ? 12 * 1024 * 1024 : 65536;
    if (!value->IsString() || value.As<v8::String>()->Length() > limit) return reply;
    auto* iso = v8::Isolate::GetCurrent();
    v8::String::Utf8Value bytes(iso, value);
    if (!*bytes || bytes.length() > (resource ? limit : 3 * limit)) return reply;
    try {
      std::string payload(*bytes, bytes.length());
      // Reject lone surrogates instead of silently replacing them.
      v8::Local<v8::String> decoded;
      if (decode(iso, payload, limit, &decoded) && decoded->StrictEquals(value)) {
        reply.bytes = std::move(payload);
        reply.success = true;
      }
    } catch (const std::bad_alloc&) {
      return reply;
    }
    return reply;
  }

  void publish_reply(InvokeReply&& reply) {
    std::lock_guard lock(state->queue_mu);
    if (state->stopping.load()) return;
    if (!state->replies.try_push(std::move(reply))) state->overflow = true;
    state->changed.notify_one();
  }

  void start_reply_timer() {
    if (reply_timer_running || !reply_timer_initialized) return;
    if (uv_timer_start(
            &reply_timer,
            [](uv_timer_t* handle) {
              static_cast<WindowCalls*>(handle->data)->poll_replies();
            },
            2, 2) == 0) {
      reply_timer_running = true;
      uv_unref(reinterpret_cast<uv_handle_t*>(&reply_timer));
    }
  }

  // Worker loop only. Poll pending enqueue Promises; publish each settled
  // result once. This is driven by a libuv timer, never by the owner thread.
  void poll_replies() {
    if (!on_worker() || state->stopping.load()) return;
    for (auto& entry : documents) {
      auto& doc = entry.second;
      std::vector<uint64_t> pending_ids;
      pending_ids.reserve(doc.observed.size());
      for (auto& observed : doc.observed) pending_ids.push_back(observed.first);
      for (uint64_t request : pending_ids) {
        if (state->stopping.load()) return;
        Invoke probe{entry.first, doc.token, request, {}, {}};
        auto reply = take_reply(probe);
        if (reply) publish_reply(std::move(*reply));
      }
    }
    bool any_pending = false;
    for (auto& entry : documents) {
      if (!entry.second.observed.empty()) {
        any_pending = true;
        break;
      }
    }
    if (!any_pending && reply_timer_running) {
      uv_timer_stop(&reply_timer);
      reply_timer_running = false;
    }
  }

  void finish_invoke(const Invoke& job, v8::Global<v8::Promise>& sampled) {
    if (sampled.IsEmpty() || !state->capture_replies) return;
    auto reply = snapshot(job, sampled.Get(worker_isolate),
                          job.channel == "emoon:internal:renderer-resource");
    if (reply) {
      publish_reply(std::move(*reply));
      return;
    }
    if (observe(job, sampled.Get(worker_isolate))) {
      start_reply_timer();
      return;
    }
    auto it = documents.find(job.window);
    if (it != documents.end() && it->second.token == job.document)
      publish_reply(InvokeReply{job.window, job.document, job.request, {}, false});
  }

  bool invoke_job(const Invoke& job) {
    auto* iso = v8::Isolate::GetCurrent();
    if (!iso || state->stopping.load()) return false;
    v8::HandleScope handles(iso);
    v8::Global<v8::Promise> sampled;
    {
      auto ctx = iso->GetCurrentContext();
      node::CallbackScope scope(state->env, ctx->Global(), {0, 0});
      v8::TryCatch caught(iso);
      auto it = documents.find(job.window);
      if (it == documents.end() || it->second.token != job.document) return false;
      auto fn = it->second.enqueue.Get(iso);
      v8::Local<v8::String> channel, args;
      if (!decode(iso, job.channel, 256, &channel) ||
          !decode(iso, job.args, 65536, &args)) return false;
      v8::Local<v8::Value> argv[] = {channel, args,
          v8::BigInt::NewFromUnsigned(iso, job.document),
          v8::BigInt::NewFromUnsigned(iso, job.request)};
      v8::Local<v8::Value> result;
      // No lock or map iterator is needed across reentrant Main calls.
      if (state->stopping.load() ||
          !fn->Call(ctx, ctx->Global(), 4, argv).ToLocal(&result)) return false;
      if (result->IsPromise()) {
        if (state->capture_replies) sampled.Reset(iso, result.As<v8::Promise>());
        v8::Local<v8::Function> discard;
        if (v8::Function::New(ctx, [](const v8::FunctionCallbackInfo<v8::Value>&) {})
                .ToLocal(&discard))
          (void)result.As<v8::Promise>()->Catch(ctx, discard).IsEmpty();
      }
    }  // CallbackScope runs Main microtasks. Never retain a pending root.
    finish_invoke(job, sampled);
    return true;
  }

  void drain() {
    auto* iso = v8::Isolate::GetCurrent();
    if (!iso) return;
    // Reentrant loads can refill the queue. Yield to libuv after one batch.
    size_t budget = ready.size();
    draining = true;
    while (budget && !ready.empty() && !state->stopping.load()) {
      --budget;
      auto job = std::move(ready.front());
      ready.pop_front();
      invoke_job(job);
    }
    draining = false;
    if (!ready.empty() && !state->stopping.load() &&
        uv_async_send(&state->wakeup) == 0) return;
    ready.clear();
    uv_unref(reinterpret_cast<uv_handle_t*>(&state->wakeup));
  }

  // Worker loop only. Resolve the trusted close entry point in the Main
  // context at delivery time, pass the exact opaque ID as a JS safe integer,
  // and never wait for a result. A Promise result is observed only to prevent
  // an unhandled rejection; close delivery remains fire-and-forget.
  bool invoke_window_close(uint64_t id) {
    auto* iso = v8::Isolate::GetCurrent();
    if (!iso || !on_worker() || !state->env || state->stopping.load() || !id ||
        id > max_safe_js_integer)
      return false;
    v8::HandleScope handles(iso);
    auto ctx = node::GetMainContext(state->env);
    if (context_isolate(ctx) != iso || node::GetCurrentEnvironment(ctx) != state->env) return false;
    v8::Context::Scope context_scope(ctx);
    node::CallbackScope scope(state->env, ctx->Global(), {0, 0});
    v8::TryCatch caught(iso);
    v8::Local<v8::Value> close_value;
    if (!ctx->Global()
             ->Get(ctx, v8::String::NewFromUtf8Literal(iso, "__emoonCloseWindow"))
             .ToLocal(&close_value) ||
        !close_value->IsFunction())
      return false;
    v8::Local<v8::Value> argv[] = {
        v8::Number::New(iso, static_cast<double>(id))};
    v8::Local<v8::Value> result;
    if (state->stopping.load() ||
        !close_value.As<v8::Function>()
             ->Call(ctx, ctx->Global(), 1, argv)
             .ToLocal(&result))
      return false;
    if (result->IsPromise()) {
      v8::Local<v8::Function> discard;
      if (v8::Function::New(ctx, [](const v8::FunctionCallbackInfo<v8::Value>&) {})
              .ToLocal(&discard))
        (void)result.As<v8::Promise>()->Catch(ctx, discard).IsEmpty();
    }
    return true;
  }

  // Worker loop only. Resolve the trusted menu-quit entry point in the Main
  // context at delivery time, pass the exact opaque native window ID as a JS
  // safe integer, and never wait for a result. A Promise result is observed
  // only to prevent an unhandled rejection; delivery remains fire-and-forget.
  bool invoke_menu_quit(uint64_t id) {
    auto* iso = v8::Isolate::GetCurrent();
    if (!iso || !on_worker() || !state->env || state->stopping.load() || !id ||
        id > max_safe_js_integer)
      return false;
    v8::HandleScope handles(iso);
    auto ctx = node::GetMainContext(state->env);
    if (context_isolate(ctx) != iso || node::GetCurrentEnvironment(ctx) != state->env) return false;
    v8::Context::Scope context_scope(ctx);
    node::CallbackScope scope(state->env, ctx->Global(), {0, 0});
    v8::TryCatch caught(iso);
    v8::Local<v8::Value> quit_value;
    if (!ctx->Global()
             ->Get(ctx, v8::String::NewFromUtf8Literal(iso, "__emoonMenuQuit"))
             .ToLocal(&quit_value) ||
        !quit_value->IsFunction())
      return false;
    v8::Local<v8::Value> argv[] = {
        v8::Number::New(iso, static_cast<double>(id))};
    v8::Local<v8::Value> result;
    if (state->stopping.load() ||
        !quit_value.As<v8::Function>()
             ->Call(ctx, ctx->Global(), 1, argv)
             .ToLocal(&result))
      return false;
    if (result->IsPromise()) {
      v8::Local<v8::Function> discard;
      if (v8::Function::New(ctx, [](const v8::FunctionCallbackInfo<v8::Value>&) {})
              .ToLocal(&discard))
        (void)result.As<v8::Promise>()->Catch(ctx, discard).IsEmpty();
    }
    return true;
  }

  void drain_owner() {
    std::vector<OwnerJob> jobs;
    {
      std::lock_guard lock(state->queue_mu);
      jobs.swap(state->owner_jobs);
    }
    for (auto& queued : jobs) {
      if (state->stopping.load()) break;
      if (queued.kind == OwnerJobKind::WindowClose) {
        invoke_window_close(queued.native_window_id);
        continue;
      }
      if (queued.kind == OwnerJobKind::MenuQuit) {
        invoke_menu_quit(queued.native_window_id);
        continue;
      }
      Invoke job{queued.window, queued.document, queued.request,
                 std::move(queued.channel), std::move(queued.args)};
      invoke_job(job);
    }
  }

  // Worker thread only. Called by the Main binding before the synchronous
  // window_call can be reentered. Returns false for no committed document,
  // invalid bytes, shutdown, or a full bounded queue.
  bool enqueue_notification(int32_t window, const std::string& channel,
                            const std::string& args, uint64_t send_id) {
    auto* iso = worker_isolate;
    if (!on_worker() || state->stopping.load()) return false;
    auto it = documents.find(window);
    if (it == documents.end()) return false;
    v8::HandleScope handles(iso);
    v8::Local<v8::String> c, a;
    if (!decode(iso, channel, 256, &c) || !decode(iso, args, 65536, &a))
      return false;
    std::lock_guard lock(state->queue_mu);
    if (state->stopping.load()) return false;
    if (state->notifications.size() >= 256) return false;
    state->notifications.push_back(
        Notification{window, it->second.token, send_id, channel, args});
    state->changed.notify_one();
    return true;
  }
};

int32_t load_window(v8::Isolate* iso, v8::Local<v8::String> json) {
  v8::TryCatch caught(iso);
  auto ctx = iso->GetCurrentContext();
  v8::Local<v8::Value> value, op, id, path, preload;
  if (!v8::JSON::Parse(ctx, json).ToLocal(&value) || !value->IsArray()) return 0;
  auto a = value.As<v8::Array>();
  uint32_t length = a->Length();
  if (!a->Get(ctx, 0).ToLocal(&op) || !op->IsString() ||
      !a->Get(ctx, 1).ToLocal(&id) || !id->IsInt32()) return 0;
  if (op->StrictEquals(v8::String::NewFromUtf8Literal(iso, "loadFile"))) {
    if ((length != 4 && length != 6 && length != 7) ||
        !a->Get(ctx, 2).ToLocal(&path) || !path->IsString() ||
        !a->Get(ctx, 3).ToLocal(&preload) ||
        !(preload->IsNull() || preload->IsString() || preload->IsArray())) return 0;
    if (length == 7) {
      v8::Local<v8::Value> location;
      if (!a->Get(ctx, 6).ToLocal(&location) || !location->IsArray() ||
          location.As<v8::Array>()->Length() != 4) return 0;
    }
    if (length >= 6) {
      v8::Local<v8::Value> extra, platform;
      if (!a->Get(ctx, 4).ToLocal(&extra) || !extra->IsArray() ||
          !a->Get(ctx, 5).ToLocal(&platform) || !platform->IsString()) return 0;
    }
    return id.As<v8::Int32>()->Value();
  }
  if (op->StrictEquals(v8::String::NewFromUtf8Literal(iso, "loadURL"))) {
    v8::Local<v8::Value> generation, bundle;
    if ((length != 5 && length != 7) ||
        !a->Get(ctx, 2).ToLocal(&generation) || !generation->IsNumber() ||
        !a->Get(ctx, 3).ToLocal(&bundle) || !bundle->IsObject() ||
        !a->Get(ctx, 4).ToLocal(&preload) ||
        !(preload->IsNull() || preload->IsString() || preload->IsArray())) return 0;
    if (length == 7) {
      v8::Local<v8::Value> extra, platform;
      if (!a->Get(ctx, 5).ToLocal(&extra) || !extra->IsArray() ||
          !a->Get(ctx, 6).ToLocal(&platform) || !platform->IsString()) return 0;
    }
    return id.As<v8::Int32>()->Value();
  }
  return 0;
}

void window_call(const v8::FunctionCallbackInfo<v8::Value>& args) {
  auto* iso = args.GetIsolate();
  auto* calls = static_cast<WindowCalls*>(args.Data().As<v8::External>()->Value());
  auto* state = calls->state;
  args.GetReturnValue().Set(0);
  // Private worker-local invalidation. A stale cancel cannot erase a new load.
  if (args[0]->IsInt32() && args[1]->IsFunction()) {
    auto it = calls->documents.find(args[0].As<v8::Int32>()->Value());
    if (it != calls->documents.end() && it->second.enqueue == args[1].As<v8::Function>())
      calls->revoke(it->first);
    return;
  }
  if (!args[0]->IsString()) return;
  const int32_t id = load_window(iso, args[0].As<v8::String>());
  if (id > 0) calls->revoke(id);
  v8::String::Utf8Value json(iso, args[0]);
  if (!*json || !json.length()) return;
  try {
    std::unique_lock lock(state->queue_mu);
    if (state->stopping.load()) return;
    auto& batch = state->batch;
    batch = {};
    if (id > 0 && args[1]->IsFunction()) {
      batch.authority = std::make_shared<DocumentAuthority>();
      batch.window = id;
      batch.document = g_next_handle.fetch_add(1);
      // The owner drains previously published replies before dispatch.
      // Reserve one more slot for the job that reentered window_call.
      batch.capacity = 64 - calls->ready.size();
      if (state->capture_replies && calls->draining && batch.capacity)
        --batch.capacity;
    }
    state->request.assign(*json, json.length());
    state->changed.notify_one();
    while (!state->request.empty() && !state->stopping.load()) {
      if (state->sync_ipc.pending) {
        lock.unlock();
        calls->service_sync_ipc();
        lock.lock();
        continue;
      }
      state->changed.wait(lock, [&] {
        return state->request.empty() || state->sync_ipc.pending || state->stopping.load();
      });
    }
    if (state->stopping.load()) return;
    const auto reply = state->response;
    lock.unlock();
    // The callback argument stays rooted by V8 throughout synchronous dispatch.
    if (batch.document && reply == id) {
      calls->documents.emplace(id, WindowCalls::Document{batch.document,
          v8::Global<v8::Function>(iso, args[1].As<v8::Function>()), batch.authority});
      batch.authority->commit();
      if (!batch.jobs.empty() && uv_async_send(&state->wakeup) == 0) {
        calls->ready.splice(calls->ready.end(), batch.jobs);
        uv_ref(reinterpret_cast<uv_handle_t*>(&state->wakeup));
      }
    } else if (batch.authority) {
      batch.authority->revoke();
    }
    batch.jobs.clear();
    if (!batch.test_json.empty() && reply == 0) {
      v8::Local<v8::String> value;
      if (v8::String::NewFromUtf8(iso, batch.test_json.data(),
                                  v8::NewStringType::kNormal,
                                  static_cast<int>(batch.test_json.size())).ToLocal(&value))
        args.GetReturnValue().Set(value);
      return;
    }
    args.GetReturnValue().Set(reply);
  } catch (...) {
    // Zero indicates an unavailable host.
  }
}

// Main-side one-way binding installed as globalThis.__emoonSendIpc. It never
// wakes or waits for the owner: it copies the already serialized message into
// the bounded notification queue and returns.
void send_ipc(const v8::FunctionCallbackInfo<v8::Value>& args) {
  auto* iso = args.GetIsolate();
  auto* calls = static_cast<WindowCalls*>(args.Data().As<v8::External>()->Value());
  args.GetReturnValue().Set(false);
  if (!calls || !calls->on_worker() || calls->state->stopping.load() ||
      args.Length() < 4 || !args[0]->IsInt32() || !args[1]->IsString() ||
      !args[2]->IsString())
    return;
  int32_t window = args[0].As<v8::Int32>()->Value();
  if (window <= 0) return;
  uint64_t send_id = 0;
  if (args[3]->IsBigInt()) {
    bool lossless = false;
    send_id = args[3].As<v8::BigInt>()->Uint64Value(&lossless);
    if (!lossless) return;
  } else if (args[3]->IsNumber()) {
    double value = args[3].As<v8::Number>()->Value();
    if (!(value > 0) || value > 9007199254740991.0 ||
        value != static_cast<double>(static_cast<uint64_t>(value)))
      return;
    send_id = static_cast<uint64_t>(value);
  } else {
    return;
  }
  v8::String::Utf8Value channel(iso, args[1]);
  v8::String::Utf8Value body(iso, args[2]);
  if (!*channel || !*body) return;
  std::string channel_text(*channel, channel.length());
  std::string args_text(*body, body.length());
  args.GetReturnValue().Set(calls->enqueue_notification(
      window, channel_text, args_text, send_id));
}

struct V8IsolateState;
struct BridgeFnBinding {
  V8IsolateState* owner = nullptr;
  std::shared_ptr<std::atomic<bool>> revoked;
  v8::Global<v8::Context> source_ctx;
  v8::Global<v8::Function> target_fn;
};

struct V8IsolateState {
  // External callback data must outlive every proxy in this isolate.
  std::vector<std::unique_ptr<BridgeFnBinding>> bridges;
  v8::Isolate* isolate = nullptr;
  v8::ArrayBuffer::Allocator* allocator = nullptr;
  uv_loop_t loop{};
  bool loop_initialized = false;
};

struct ModuleRecord {
  std::string source;
  v8::Global<v8::Module> module;
};

struct V8ContextState {
  uint64_t isolate_handle = 0;
  v8::Isolate* isolate = nullptr;
  v8::Global<v8::Context> context;
  int32_t kind = 0;
  // Bridge proxies can be invoked while the caller holds the registry lock.
  // Share revocation state without retaining the registry entry.
  std::shared_ptr<std::atomic<bool>> revoked =
      std::make_shared<std::atomic<bool>>(false);
  EmoonHostCallFn host_dispatch = nullptr;
  void* user_data = nullptr;
  std::shared_ptr<void> layout_owner;
  EmoonMeasureFn measure = nullptr;

  // One recipient context per document. Only the owner may register or
  // settle. Request IDs come from stage_invoke in increasing order.
  const std::thread::id owner = std::this_thread::get_id();
  int32_t source_window = 0;
  uint64_t document = 0, last_request = 0;
  using Policy = bool (*)(int32_t, uint64_t, std::string_view) noexcept;
  struct Pending {
    v8::Global<v8::Promise::Resolver> resolver;
    std::string channel;
  };
  std::unordered_map<uint64_t, Pending> pending;
  std::shared_ptr<DocumentAuthority> authority;
  Policy policy = nullptr;
  // Trusted owner-registered module graph. Keys are canonical resource URLs;
  // edges are parent URL + newline + exact import specifier.
  std::unordered_map<std::string, ModuleRecord> modules;
  std::unordered_map<std::string, std::string> module_edges;
  std::string module_root;
  size_t local_source_bytes = 0;
  // Bounded cache of compiled UnboundScripts for small hot polling expressions
  // (e.g. <timers>, <ipc-outbox>, <renderer-resource-outbox>).
  std::unordered_map<std::string, v8::Global<v8::UnboundScript>> script_cache;

  void revoke() {
    revoked->store(true);
    pending.clear();
    script_cache.clear();
  }

  bool active() const {
    return owner == std::this_thread::get_id() && !revoked->load() &&
           isolate && isolate == v8::Isolate::GetCurrent() && !context.IsEmpty();
  }

  // Bind before evaluating a fresh recipient. Only the trusted owner can
  // supply a policy. The channel is copied from the actual staged job.
  bool bind_load(Policy allow = nullptr) {
    if (!active() || document || !current_load || !current_load->authority)
      return false;
    source_window = current_load->window;
    document = current_load->document;
    authority = current_load->authority;
    policy = allow;
    return true;
  }

  v8::MaybeLocal<v8::Promise> stage(EmoonSlice channel, EmoonSlice args) {
    if (!active() || !authority || !current_load ||
        current_load->authority != authority || !policy || pending.size() >= 64 ||
        !channel.ptr || !channel.len || channel.len > 256 * 3) return {};
    std::string name(reinterpret_cast<const char*>(channel.ptr), channel.len);
    v8::Local<v8::String> decoded;
    if (!WindowCalls::decode(isolate, name, 256, &decoded) ||
        !policy(source_window, document, name)) return {};
    auto id = emoon_node_stage_invoke(document, channel, args);
    if (!id) return {};
    auto& jobs = current_load->jobs;
    auto job = std::prev(jobs.end());
    auto promise = register_request(source_window, document, id, std::move(name));
    if (promise.IsEmpty()) jobs.erase(job);
    return promise;
  }

  v8::MaybeLocal<v8::Promise> track(int32_t window, uint64_t token, uint64_t request) {
    if (authority) return {};
    return register_request(window, token, request, {});
  }

 private:
  v8::MaybeLocal<v8::Promise> register_request(
      int32_t window, uint64_t token, uint64_t request, std::string channel) {
    auto eligible = [&] {
      return active() && (authority ? !channel.empty() : channel.empty()) &&
             window > 0 && (!source_window || window == source_window) &&
             token && (!document || document == token) &&
             request > last_request && pending.size() < 64;
    };
    if (!eligible()) return {};
    auto ctx = context.Get(isolate);
    v8::Context::Scope scope(ctx);
    v8::Local<v8::Promise::Resolver> resolver;
    // Promise initialization hooks can reenter the embedder.
    if (!v8::Promise::Resolver::New(ctx).ToLocal(&resolver) || !eligible()) return {};
    source_window = window;
    document = token;
    last_request = request;
    pending.emplace(request, Pending{v8::Global<v8::Promise::Resolver>(isolate, resolver),
                                     std::move(channel)});
    return resolver->GetPromise();
  }

 public:
  // Called outside the registry lock. Authorization belongs to the trusted
  // recipient, never the wire. Resolve only primitive text to avoid thenables.
  bool settle(InvokeReply reply, bool authorized = false) {
    if (!active() || reply.window != source_window || !document ||
        reply.document != document) return false;
    std::unique_lock<std::recursive_mutex> turn;
    if (authority) {
      turn = std::unique_lock(authority->mu);
      if (authority->phase == DocumentAuthority::Loading) return false;
      if (authority->phase == DocumentAuthority::Revoked) {
        pending.clear();
        return false;
      }
    }
    auto slot = pending.extract(reply.request);
    if (slot.empty()) return false;
    if (authority)
      authorized = policy && policy(source_window, document, slot.mapped().channel);
    v8::HandleScope handles(isolate);
    auto ctx = context.Get(isolate);
    v8::Context::Scope scope(ctx);
    v8::MicrotasksScope defer(ctx, v8::MicrotasksScope::kDoNotRunMicrotasks);
    auto resolver = slot.mapped().resolver.Get(isolate);
    slot.mapped().resolver.Reset();
    v8::Local<v8::String> value;
    bool ok = authorized && reply.success && reply.bytes.size() <= 3 * 65536 &&
              WindowCalls::decode(isolate, reply.bytes, 65536, &value);
    if (!active()) return false;
    if (ok) return resolver->Resolve(ctx, value).FromMaybe(false);
    return resolver->Reject(ctx, v8::String::NewFromUtf8Literal(
        isolate, "emoon: invoke failed")).FromMaybe(false);
  }
};

std::string module_edge_key(const std::string& parent, const std::string& specifier) {
  std::string key(parent);
  key.push_back('\n');
  key += specifier;
  return key;
}

v8::Local<v8::Private> module_state_key(v8::Isolate* iso) {
  return v8::Private::ForApi(
      iso, v8::String::NewFromUtf8Literal(iso, "emoon.module-state"));
}

V8ContextState* module_state_from_context(v8::Local<v8::Context> ctx) {
  auto* iso = context_isolate(ctx);
  if (!iso) return nullptr;
  v8::Local<v8::Value> raw;
  if (!ctx->Global()->GetPrivate(ctx, module_state_key(iso)).ToLocal(&raw) ||
      !raw->IsExternal()) return nullptr;
  auto* state = static_cast<V8ContextState*>(raw.As<v8::External>()->Value());
  return state && state->isolate == iso && state->owner == std::this_thread::get_id() &&
                 !state->context.IsEmpty() && state->context.Get(iso) == ctx
             ? state : nullptr;
}

std::string utf8_value(v8::Isolate* iso, v8::Local<v8::Value> value) {
  v8::String::Utf8Value text(iso, value);
  if (!*text) return {};
  return std::string(*text, static_cast<size_t>(text.length()));
}

v8::MaybeLocal<v8::Module> compile_registered_module(
    V8ContextState* state, v8::Local<v8::Context> ctx, const std::string& url) {
  auto* iso = context_isolate(ctx);
  if (!iso || !state || state->isolate != iso || state->owner != std::this_thread::get_id() ||
      state->context.IsEmpty() || state->context.Get(iso) != ctx || state->revoked->load()) return {};
  auto it = state->modules.find(url);
  if (it == state->modules.end()) {
    iso->ThrowException(v8::Exception::Error(v8::String::NewFromUtf8Literal(
        iso, "emoon: module resolution failed")));
    return {};
  }
  if (!it->second.module.IsEmpty()) return it->second.module.Get(iso);
  v8::Local<v8::String> source_text;
  if (!v8::String::NewFromUtf8(iso, it->second.source.data(),
                               v8::NewStringType::kNormal,
                               static_cast<int>(it->second.source.size()))
           .ToLocal(&source_text)) {
    iso->ThrowException(v8::Exception::Error(v8::String::NewFromUtf8Literal(
        iso, "emoon: invalid module source")));
    return {};
  }
  v8::Local<v8::String> resource_name;
  if (!v8::String::NewFromUtf8(iso, url.data(), v8::NewStringType::kNormal,
                               static_cast<int>(url.size()))
           .ToLocal(&resource_name)) {
    iso->ThrowException(v8::Exception::Error(v8::String::NewFromUtf8Literal(
        iso, "emoon: invalid module resource name")));
    return {};
  }
  v8::ScriptOrigin origin(resource_name, 0, 0, false, -1, v8::Local<v8::Value>(),
                          false, false, true);
  v8::ScriptCompiler::Source source(source_text, origin);
  v8::Local<v8::Module> module;
  if (!v8::ScriptCompiler::CompileModule(iso, &source).ToLocal(&module)) return {};
  it->second.module.Reset(iso, module);
  // Source text is no longer needed once V8 has compiled the module.
  std::string().swap(it->second.source);
  return module;
}

std::optional<std::string> resolve_module_edge(V8ContextState* state,
    const std::string& parent, const std::string& spec) {
  const auto edge = state->module_edges.find(module_edge_key(parent, spec));
  if (edge != state->module_edges.end()) return edge->second;
  if (state->module_root.empty() || !state->active() ||
      state->modules.find(parent) == state->modules.end()) return {};
  auto key = emoon_local::resolve(parent, spec);
  if (!key) return {};
  if (state->modules.find(*key) == state->modules.end()) {
    if (state->modules.size() >= 4096) return {};
    auto source = emoon_local::read_source(state->module_root, *key,
        emoon_local::kMaxSources - state->local_source_bytes);
    if (!source) return {};
    state->local_source_bytes += source->size();
    state->modules[*key].source = std::move(*source);
  }
  return key;
}

void initialize_import_meta(v8::Local<v8::Context> ctx, v8::Local<v8::Module> mod,
                            v8::Local<v8::Object> meta) {
  auto* state = module_state_from_context(ctx);
  if (!state || !state->active()) return;
  auto* iso = state->isolate;
  for (const auto& [name, entry] : state->modules) {
    if (entry.module.IsEmpty() || entry.module.Get(iso) != mod) continue;
    const auto url = state->module_root.empty() ? name :
        emoon_local::file_url(state->module_root + "/" + name);
    v8::Local<v8::String> value;
    if (v8::String::NewFromUtf8(iso, url.c_str()).ToLocal(&value))
      (void)meta->CreateDataProperty(ctx, v8::String::NewFromUtf8Literal(iso, "url"),
                                     value).FromMaybe(false);
    break;
  }
}

v8::MaybeLocal<v8::Module> resolve_registered_module(
    v8::Local<v8::Context> context, v8::Local<v8::String> specifier,
    v8::Local<v8::FixedArray> import_attributes, v8::Local<v8::Module> referrer) {
  (void)import_attributes;
  auto* iso = context_isolate(context);
  if (!iso) return {};
  auto* state = module_state_from_context(context);
  if (!state || state->revoked->load()) {
    iso->ThrowException(v8::Exception::Error(v8::String::NewFromUtf8Literal(
        iso, "emoon: module context revoked")));
    return {};
  }
  std::string parent;
  for (const auto& [url, entry] : state->modules) {
    if (!entry.module.IsEmpty() && entry.module.Get(iso) == referrer) {
      parent = url;
      break;
    }
  }
  const std::string exact = utf8_value(iso, specifier);
  auto target = resolve_module_edge(state, parent, exact);
  if (!target) {
    iso->ThrowException(v8::Exception::Error(v8::String::NewFromUtf8Literal(
        iso, "emoon: module resolution failed")));
    return {};
  }
  return compile_registered_module(state, context, *target);
}

struct DynamicImportState {
  std::shared_ptr<std::atomic<bool>> revoked;
  v8::Global<v8::Module> module;
  v8::Global<v8::Promise::Resolver> resolver;
};

void finish_dynamic_import(DynamicImportState* state) {
  state->module.Reset();
  state->resolver.Reset();
  delete state;
}

void dynamic_import_fulfilled(const v8::FunctionCallbackInfo<v8::Value>& info) {
  auto* iso = info.GetIsolate();
  v8::HandleScope handles(iso);
  auto* state = static_cast<DynamicImportState*>(
      info.Data().As<v8::External>()->Value());
  auto context = iso->GetCurrentContext();
  auto resolver = state->resolver.Get(iso);
  if (state->revoked->load()) {
    (void)resolver->Reject(
        context,
        v8::String::NewFromUtf8Literal(iso, "emoon: module context revoked"));
  } else {
    (void)resolver->Resolve(
        context, state->module.Get(iso)->GetModuleNamespace());
  }
  finish_dynamic_import(state);
}

void dynamic_import_rejected(const v8::FunctionCallbackInfo<v8::Value>& info) {
  auto* iso = info.GetIsolate();
  v8::HandleScope handles(iso);
  auto* state = static_cast<DynamicImportState*>(
      info.Data().As<v8::External>()->Value());
  auto context = iso->GetCurrentContext();
  auto resolver = state->resolver.Get(iso);
  v8::Local<v8::Value> reason = info.Length() > 0
      ? info[0]
      : v8::String::NewFromUtf8Literal(iso, "emoon: module evaluation failed").As<v8::Value>();
  if (state->revoked->load()) {
    reason = v8::String::NewFromUtf8Literal(iso, "emoon: module context revoked");
  }
  (void)resolver->Reject(context, reason);
  finish_dynamic_import(state);
}

v8::MaybeLocal<v8::Promise> import_registered_module_dynamically(
    v8::Local<v8::Context> context, v8::Local<v8::Data> host_defined_options,
    v8::Local<v8::Value> resource_name, v8::Local<v8::String> specifier,
    v8::Local<v8::FixedArray> import_attributes) {
  (void)host_defined_options;
  (void)import_attributes;
  auto* iso = context_isolate(context);
  if (!iso) return {};
  v8::EscapableHandleScope escape(iso);
  v8::Local<v8::Promise::Resolver> resolver;
  if (!v8::Promise::Resolver::New(context).ToLocal(&resolver)) return {};
  auto promise = resolver->GetPromise();
  auto reject_text = [&](const char* text) {
    (void)resolver->Reject(context, v8::String::NewFromUtf8(iso, text).ToLocalChecked());
    return escape.Escape(promise);
  };
  auto* state = module_state_from_context(context);
  if (!state || state->revoked->load()) {
    return reject_text("emoon: module context revoked");
  }
  const std::string parent = utf8_value(iso, resource_name);
  const std::string exact = utf8_value(iso, specifier);
  auto target = resolve_module_edge(state, parent, exact);
  if (!target) {
    return reject_text("emoon: module resolution failed");
  }
  v8::TryCatch caught(iso);
  v8::Local<v8::Module> module;
  if (!compile_registered_module(state, context, *target).ToLocal(&module)) {
    v8::Local<v8::Value> reason = caught.HasCaught()
        ? caught.Exception()
        : v8::String::NewFromUtf8Literal(iso, "emoon: module compilation failed").As<v8::Value>();
    caught.Reset();
    (void)resolver->Reject(context, reason);
    return escape.Escape(promise);
  }
  if (module->GetStatus() == v8::Module::kUninstantiated &&
      !module->InstantiateModule(context, resolve_registered_module).FromMaybe(false)) {
    v8::Local<v8::Value> reason = caught.HasCaught()
        ? caught.Exception()
        : v8::String::NewFromUtf8Literal(iso, "emoon: module instantiation failed").As<v8::Value>();
    caught.Reset();
    (void)resolver->Reject(context, reason);
    return escape.Escape(promise);
  }
  if (module->GetStatus() == v8::Module::kErrored) {
    (void)resolver->Reject(context, module->GetException());
    return escape.Escape(promise);
  }
  if (module->GetStatus() == v8::Module::kEvaluating) {
    return reject_text("emoon: cyclic dynamic module import is unsupported");
  }
  if (module->GetStatus() == v8::Module::kInstantiated) {
    v8::Local<v8::Value> evaluated;
    if (!module->Evaluate(context).ToLocal(&evaluated)) {
      v8::Local<v8::Value> reason = caught.HasCaught()
          ? caught.Exception()
          : v8::String::NewFromUtf8Literal(iso, "emoon: module evaluation failed").As<v8::Value>();
      caught.Reset();
      (void)resolver->Reject(context, reason);
      return escape.Escape(promise);
    }
    if (evaluated->IsPromise()) {
      auto evaluation = evaluated.As<v8::Promise>();
      if (evaluation->State() == v8::Promise::kRejected) {
        (void)resolver->Reject(context, evaluation->Result());
        return escape.Escape(promise);
      }
      if (evaluation->State() == v8::Promise::kPending) {
        auto* continuation = new DynamicImportState();
        continuation->revoked = state->revoked;
        continuation->module.Reset(iso, module);
        continuation->resolver.Reset(iso, resolver);
        auto external = v8::External::New(iso, continuation);
        v8::Local<v8::Function> on_fulfilled;
        v8::Local<v8::Function> on_rejected;
        if (!v8::Function::New(context, dynamic_import_fulfilled, external)
                 .ToLocal(&on_fulfilled) ||
            !v8::Function::New(context, dynamic_import_rejected, external)
                 .ToLocal(&on_rejected)) {
          finish_dynamic_import(continuation);
          return reject_text("emoon: dynamic module continuation failed");
        }
        v8::Local<v8::Promise> chained;
        if (!evaluation->Then(context, on_fulfilled, on_rejected).ToLocal(&chained)) {
          finish_dynamic_import(continuation);
          return reject_text("emoon: dynamic module continuation failed");
        }
        return escape.Escape(promise);
      }
    }
  }
  (void)resolver->Resolve(context, module->GetModuleNamespace());
  return escape.Escape(promise);
}

void throw_data_clone_error(v8::Isolate* isolate, v8::Local<v8::String> message) {
  auto exception = v8::Exception::Error(message);
  if (exception->IsObject()) {
    auto ctx = isolate->GetCurrentContext();
    (void)exception.As<v8::Object>()
        ->DefineOwnProperty(ctx, v8::String::NewFromUtf8Literal(isolate, "name"),
                            v8::String::NewFromUtf8Literal(isolate, "DataCloneError"),
                            v8::DontEnum)
        .FromMaybe(false);
  }
  isolate->ThrowException(exception);
}

struct StructuredCloneSharedArrayBuffer {
  v8::Global<v8::SharedArrayBuffer> source;
  v8::Global<v8::SharedArrayBuffer> clone;
};

struct StructuredCloneWasmModule {
  v8::Global<v8::WasmModuleObject> source;
  v8::Global<v8::WasmModuleObject> clone;
  std::unique_ptr<v8::CompiledWasmModule> compiled;
};

struct StructuredCloneSharedState {
  std::vector<std::unique_ptr<StructuredCloneSharedArrayBuffer>> shared_array_buffers;
  std::vector<std::unique_ptr<StructuredCloneWasmModule>> wasm_modules;
};

class StructuredCloneSerializerDelegate final : public v8::ValueSerializer::Delegate {
 public:
  StructuredCloneSerializerDelegate(v8::Isolate* isolate,
                                    StructuredCloneSharedState* shared)
      : isolate_(isolate), shared_(shared) {}

  void ThrowDataCloneError(v8::Local<v8::String> message) override {
    throw_data_clone_error(isolate_, message);
  }

  v8::Maybe<bool> WriteHostObject(v8::Isolate* isolate,
                                  v8::Local<v8::Object> object) override {
    (void)object;
    ThrowDataCloneError(v8::String::NewFromUtf8Literal(
        isolate, "structuredClone unsupported type"));
    return v8::Nothing<bool>();
  }

  v8::Maybe<uint32_t> GetSharedArrayBufferId(
      v8::Isolate* isolate,
      v8::Local<v8::SharedArrayBuffer> shared_array_buffer) override {
    for (size_t i = 0; i < shared_->shared_array_buffers.size(); ++i) {
      if (shared_->shared_array_buffers[i]->source.Get(isolate) == shared_array_buffer)
        return v8::Just(static_cast<uint32_t>(i));
    }
    if (shared_->shared_array_buffers.size() > std::numeric_limits<uint32_t>::max()) {
      ThrowDataCloneError(v8::String::NewFromUtf8Literal(
          isolate, "too many shared array buffers"));
      return v8::Nothing<uint32_t>();
    }
    try {
      const uint32_t id = static_cast<uint32_t>(shared_->shared_array_buffers.size());
      auto entry = std::make_unique<StructuredCloneSharedArrayBuffer>();
      entry->source.Reset(isolate, shared_array_buffer);
      shared_->shared_array_buffers.push_back(std::move(entry));
      return v8::Just(id);
    } catch (const std::bad_alloc&) {
      ThrowDataCloneError(v8::String::NewFromUtf8Literal(
          isolate, "structuredClone allocation failed"));
      return v8::Nothing<uint32_t>();
    }
  }

  v8::Maybe<uint32_t> GetWasmModuleTransferId(
      v8::Isolate* isolate, v8::Local<v8::WasmModuleObject> module) override {
    for (size_t i = 0; i < shared_->wasm_modules.size(); ++i) {
      if (shared_->wasm_modules[i]->source.Get(isolate) == module)
        return v8::Just(static_cast<uint32_t>(i));
    }
    if (shared_->wasm_modules.size() > std::numeric_limits<uint32_t>::max()) {
      ThrowDataCloneError(v8::String::NewFromUtf8Literal(
          isolate, "too many WebAssembly modules"));
      return v8::Nothing<uint32_t>();
    }
    try {
      const uint32_t id = static_cast<uint32_t>(shared_->wasm_modules.size());
      auto entry = std::make_unique<StructuredCloneWasmModule>();
      entry->source.Reset(isolate, module);
      entry->compiled = std::make_unique<v8::CompiledWasmModule>(module->GetCompiledModule());
      shared_->wasm_modules.push_back(std::move(entry));
      return v8::Just(id);
    } catch (const std::bad_alloc&) {
      ThrowDataCloneError(v8::String::NewFromUtf8Literal(
          isolate, "structuredClone allocation failed"));
      return v8::Nothing<uint32_t>();
    }
  }

  bool AdoptSharedValueConveyor(v8::Isolate* isolate,
                                v8::SharedValueConveyor&& conveyor) override {
    (void)conveyor;
    ThrowDataCloneError(v8::String::NewFromUtf8Literal(
        isolate, "shared objects are not supported"));
    return false;
  }

 private:
  v8::Isolate* isolate_;
  StructuredCloneSharedState* shared_;
};

class StructuredCloneDeserializerDelegate final : public v8::ValueDeserializer::Delegate {
 public:
  explicit StructuredCloneDeserializerDelegate(StructuredCloneSharedState* shared)
      : shared_(shared) {}

  v8::MaybeLocal<v8::Object> ReadHostObject(v8::Isolate* isolate) override {
    throw_data_clone_error(isolate, v8::String::NewFromUtf8Literal(
        isolate, "structuredClone unsupported type"));
    return {};
  }

  v8::MaybeLocal<v8::SharedArrayBuffer> GetSharedArrayBufferFromId(
      v8::Isolate* isolate, uint32_t clone_id) override {
    if (clone_id >= shared_->shared_array_buffers.size()) return {};
    auto& entry = shared_->shared_array_buffers[clone_id];
    if (entry->clone.IsEmpty()) {
      auto source = entry->source.Get(isolate);
      auto clone = v8::SharedArrayBuffer::New(isolate, source->GetBackingStore());
      if (clone.IsEmpty()) return {};
      entry->clone.Reset(isolate, clone);
    }
    return entry->clone.Get(isolate);
  }

  v8::MaybeLocal<v8::WasmModuleObject> GetWasmModuleFromId(
      v8::Isolate* isolate, uint32_t transfer_id) override {
    if (transfer_id >= shared_->wasm_modules.size()) return {};
    auto& entry = shared_->wasm_modules[transfer_id];
    if (!entry->compiled) return {};
    if (entry->clone.IsEmpty()) {
      v8::Local<v8::WasmModuleObject> clone;
      if (!v8::WasmModuleObject::FromCompiledModule(isolate, *entry->compiled)
               .ToLocal(&clone))
        return {};
      entry->clone.Reset(isolate, clone);
    }
    return entry->clone.Get(isolate);
  }

 private:
  StructuredCloneSharedState* shared_;
};

struct StructuredCloneBuffer {
  v8::ValueSerializer::Delegate* delegate = nullptr;
  uint8_t* data = nullptr;

  ~StructuredCloneBuffer() {
    if (data) delegate->FreeBufferMemory(data);
  }
};

bool structured_clone_transfer_accepted(
    const v8::FunctionCallbackInfo<v8::Value>& info,
    v8::Local<v8::Context> ctx) {
  auto* isolate = info.GetIsolate();
  if (info.Length() < 2 || info[1]->IsUndefined() || info[1]->IsNull()) return true;
  if (!info[1]->IsObject()) {
    isolate->ThrowException(v8::Exception::TypeError(v8::String::NewFromUtf8Literal(
        isolate, "structuredClone options must be an object")));
    return false;
  }
  v8::Local<v8::Value> transfer;
  if (!info[1].As<v8::Object>()
           ->Get(ctx, v8::String::NewFromUtf8Literal(isolate, "transfer"))
           .ToLocal(&transfer))
    return false;
  if (transfer->IsUndefined() || transfer->IsNull() ||
      (transfer->IsArray() && transfer.As<v8::Array>()->Length() == 0))
    return true;
  throw_data_clone_error(isolate, v8::String::NewFromUtf8Literal(
      isolate, "structuredClone transfer is unsupported"));
  return false;
}

void throw_structured_clone_failure(v8::Isolate* isolate, const char* stage) {
  if (std::strcmp(stage, "serialization") == 0) {
    throw_data_clone_error(isolate, v8::String::NewFromUtf8Literal(
        isolate, "structuredClone serialization failed"));
  } else {
    throw_data_clone_error(isolate, v8::String::NewFromUtf8Literal(
        isolate, "structuredClone deserialization failed"));
  }
}

void rethrow_structured_clone_exception(v8::TryCatch* caught) {
  if (caught->HasCaught()) (void)caught->ReThrow();
}

void structured_clone_callback(const v8::FunctionCallbackInfo<v8::Value>& info) {
  auto* isolate = info.GetIsolate();
  v8::HandleScope handles(isolate);
  auto ctx = isolate->GetCurrentContext();
  v8::TryCatch caught(isolate);
  if (!structured_clone_transfer_accepted(info, ctx)) {
    rethrow_structured_clone_exception(&caught);
    return;
  }

  v8::Local<v8::Value> input = info.Length() > 0
      ? info[0]
      : v8::Undefined(isolate).As<v8::Value>();
  StructuredCloneSharedState shared;
  StructuredCloneSerializerDelegate serializer_delegate(isolate, &shared);
  v8::ValueSerializer serializer(isolate, &serializer_delegate);
  serializer.WriteHeader();
  if (!serializer.WriteValue(ctx, input).FromMaybe(false)) {
    if (!caught.HasCaught()) throw_structured_clone_failure(isolate, "serialization");
    rethrow_structured_clone_exception(&caught);
    return;
  }
  if (caught.HasCaught()) {
    rethrow_structured_clone_exception(&caught);
    return;
  }

  const auto released = serializer.Release();
  StructuredCloneBuffer buffer{&serializer_delegate, released.first};
  if (!released.first || !released.second) {
    throw_structured_clone_failure(isolate, "serialization");
    rethrow_structured_clone_exception(&caught);
    return;
  }

  v8::Local<v8::Value> cloned;
  {
    StructuredCloneDeserializerDelegate deserializer_delegate(&shared);
    v8::ValueDeserializer deserializer(isolate, released.first, released.second,
                                       &deserializer_delegate);
    if (!deserializer.ReadHeader(ctx).FromMaybe(false)) {
      if (!caught.HasCaught()) throw_structured_clone_failure(isolate, "deserialization");
      rethrow_structured_clone_exception(&caught);
      return;
    }
    if (!deserializer.ReadValue(ctx).ToLocal(&cloned)) {
      if (!caught.HasCaught()) throw_structured_clone_failure(isolate, "deserialization");
      rethrow_structured_clone_exception(&caught);
      return;
    }
  }
  if (caught.HasCaught()) {
    rethrow_structured_clone_exception(&caught);
    return;
  }
  info.GetReturnValue().Set(cloned);
}

bool install_structured_clone(v8::Isolate* isolate, v8::Local<v8::Context> ctx) {
  auto name = v8::String::NewFromUtf8Literal(isolate, "structuredClone");
  auto function_template = v8::FunctionTemplate::New(
      isolate, structured_clone_callback, v8::Local<v8::Value>(),
      v8::Local<v8::Signature>(), 1, v8::ConstructorBehavior::kThrow);
  function_template->SetLength(1);
  v8::Local<v8::Function> function;
  if (!function_template->GetFunction(ctx).ToLocal(&function)) return false;
  function->SetName(name);
  return ctx->Global()
      ->DefineOwnProperty(ctx, name, function, v8::DontEnum)
      .FromMaybe(false);
}

std::unordered_map<uint64_t, std::unique_ptr<NodeEnvState>> g_node_envs;
std::unordered_map<uint64_t, std::unique_ptr<V8IsolateState>> g_isolates;
std::unordered_map<uint64_t, std::unique_ptr<V8ContextState>> g_contexts;

#else

struct StubIsolate {
  uint64_t id = 0;
};

struct StubContext {
  uint64_t isolate_handle = 0;
  int32_t kind = 0;
  bool revoked = false;
};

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
        {node::ProcessInitializationFlags::kDisableNodeOptionsEnv,
         node::ProcessInitializationFlags::kNoInitializeV8,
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
#ifdef EMOON_HAS_LIBNODE
    uint64_t handle = g_next_handle.fetch_add(1);
    auto state = std::make_unique<NodeEnvState>();
    if (!config->bootstrap.ptr || !config->bootstrap.len) {
      return make_err(EMOON_ERR_INVALID_ARG, "missing embedded loader");
    }
    std::string exec_path = config->exec_path.len
        ? std::string(reinterpret_cast<const char*>(config->exec_path.ptr), config->exec_path.len)
        : "emoon";
    std::string bootstrap(reinterpret_cast<const char*>(config->bootstrap.ptr),
                          config->bootstrap.len);
    NodeEnvState* raw = state.get();
    state->worker = std::thread([raw, exec_path, bootstrap = std::move(bootstrap)]() {
      // Also wake the owner on setup failures before the loop is published.
      struct Completion {
        NodeEnvState* state;
        ~Completion() {
          std::lock_guard lock(state->queue_mu);
          state->stopping.store(true);
          state->changed.notify_all();
        }
      } completion{raw};
      std::vector<std::string> errors;
      std::vector<std::string> args = {exec_path};
      std::vector<std::string> exec_args;
      // Keep External data valid through setup destruction, but drop all V8
      // handles inside the isolate scope below.
      WindowCalls calls{raw, {}, {}};
      auto setup = node::CommonEnvironmentSetup::Create(
          g_platform.get(), &errors, args, exec_args);
      if (!setup) {
        return;
      }
      auto* loop = setup->event_loop();
      raw->env = setup->env();
      calls.reply_loop = loop;
      // An uncaught JS error must not tear down the whole embedding process.
      node::SetProcessExitHandler(raw->env, [raw](node::Environment* env, int code) {
        raw->requested_exit = code;
        node::Stop(env);
      });
      if (uv_async_init(loop, &raw->wakeup, [](uv_async_t* h) {
            auto* callbacks = static_cast<WindowCalls*>(h->data);
            auto* s = callbacks->state;
            if (s->stopping.load()) node::Stop(s->env);
            else {
              callbacks->service_sync_ipc();
              if (!callbacks->ready.empty()) callbacks->drain();
              callbacks->drain_owner();
            }
          }) != 0) return;
      raw->wakeup.data = &calls;
      if (uv_timer_init(loop, &calls.reply_timer) != 0) return;
      calls.reply_timer.data = &calls;
      calls.reply_timer_initialized = true;
      uv_unref(reinterpret_cast<uv_handle_t*>(&calls.reply_timer));
      // Only application work should keep the loop alive. Publish the wakeup
      // under the same lock used by senders and withdraw it before uv_close.
      uv_unref(reinterpret_cast<uv_handle_t*>(&raw->wakeup));
      {
        std::lock_guard<std::mutex> lock(raw->queue_mu);
        raw->loop = loop;
      }
      {
        v8::Isolate* iso = setup->isolate();
        calls.worker_isolate = iso;
        v8::Locker locker(iso);
        v8::Isolate::Scope iso_scope(iso);
        v8::HandleScope handle_scope(iso);
        v8::Context::Scope ctx_scope(setup->context());
        v8::TryCatch caught(iso);
        auto ctx = setup->context();
        v8::Local<v8::Function> call;
        v8::Local<v8::Function> send;
        if (!raw->stopping.load() &&
            v8::Function::New(ctx, window_call, v8::External::New(iso, &calls)).ToLocal(&call) &&
            v8::Function::New(ctx, send_ipc, v8::External::New(iso, &calls)).ToLocal(&send) &&
            ctx->Global()->Set(ctx, v8::String::NewFromUtf8Literal(iso, "__emoonWindowCall"),
                               call).FromMaybe(false) &&
            ctx->Global()->Set(ctx, v8::String::NewFromUtf8Literal(iso, "__emoonSendIpc"),
                               send).FromMaybe(false) &&
            !node::LoadEnvironment(raw->env, bootstrap.c_str()).IsEmpty()) {
          raw->exit_code = node::SpinEventLoop(raw->env).FromMaybe(1);
        }
        if (raw->requested_exit) raw->exit_code = *raw->requested_exit;
        if (caught.HasCaught() && !caught.HasTerminated()) raw->exit_code = 1;
        for (auto& [id, doc] : calls.documents)
          doc.authority->revoke();
        {
          std::lock_guard<std::mutex> lock(raw->queue_mu);
          raw->loop = nullptr;
          raw->stopping.store(true);
        }
        raw->sync_changed.notify_all();
        calls.ready.clear();
        calls.documents.clear();
        {
          std::lock_guard<std::mutex> lock(raw->queue_mu);
          raw->owner_jobs.clear();
          raw->notifications.clear();
        }
        if (calls.reply_timer_running) {
          uv_timer_stop(&calls.reply_timer);
          calls.reply_timer_running = false;
        }
        if (calls.reply_timer_initialized) {
          uv_close(reinterpret_cast<uv_handle_t*>(&calls.reply_timer), nullptr);
          calls.reply_timer_initialized = false;
        }
        uv_close(reinterpret_cast<uv_handle_t*>(&raw->wakeup), nullptr);
        uv_run(loop, UV_RUN_NOWAIT);
      }
    });
    g_node_envs.emplace(handle, std::move(state));
    return make_ok(handle);
#else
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
      if (it->second->loop) uv_async_send(&it->second->wakeup);
    }
    return make_ok(env);
#else
    (void)channel;
    (void)payload;
    (void)env;
    return make_err(EMOON_ERR_HANDLE_REVOKED, "invalid NodeEnv handle");
#endif
  } catch (const std::exception& e) {
    return make_err(EMOON_ERR_INTERNAL, e.what());
  } catch (...) {
    return make_err(EMOON_ERR_INTERNAL, "unknown C++ exception in emoon_node_env_post_message");
  }
}

uint64_t emoon_node_current_document(void) {
#ifdef EMOON_HAS_LIBNODE
  if (current_load) return current_load->document;
#endif
  return 0;
}

int32_t emoon_node_test_reply(const uint8_t* data, int32_t len) {
#ifdef EMOON_HAS_LIBNODE
  if (!current_load || current_load->document || !current_load->test_json.empty() ||
      !data || len <= 0 || len > (4 << 20)) return -1;
  try {
    current_load->test_json.assign(reinterpret_cast<const char*>(data), len);
    return 0;
  } catch (...) {
    return -1;
  }
#else
  (void)data;
  (void)len;
  return -1;
#endif
}

uint64_t emoon_node_stage_invoke(uint64_t document, EmoonSlice channel, EmoonSlice args) {
#ifdef EMOON_HAS_LIBNODE
  auto* batch = current_load;
  if (!document || !batch || document != batch->document ||
      batch->jobs.size() >= batch->capacity || !channel.ptr || !channel.len ||
      channel.len > 256 * 3 || !args.ptr || !args.len || args.len > 65536 * 3) return 0;
  try {
    auto request = g_next_handle.fetch_add(1);
    batch->jobs.push_back({batch->window, document, request,
        std::string(reinterpret_cast<const char*>(channel.ptr), channel.len),
        std::string(reinterpret_cast<const char*>(args.ptr), args.len)});
    return request;
  } catch (...) {
    return 0;
  }
#else
  return 0;
#endif
}

uint64_t emoon_node_stage_live_invoke(int32_t window, uint64_t document,
                                      EmoonSlice channel, EmoonSlice args) {
#ifdef EMOON_HAS_LIBNODE
  auto* state = current_owner_env;
  // Live staging is only for an already committed document on the owner.
  if (!state || state->stopping.load() || current_load) return 0;
  if (window <= 0 || !document || !channel.ptr || !channel.len ||
      channel.len > 256 * 3 || !args.ptr || !args.len || args.len > 65536 * 3)
    return 0;
  try {
    auto request = g_next_handle.fetch_add(1);
    OwnerJob job{OwnerJobKind::Invoke, window, document, request, 0,
        std::string(reinterpret_cast<const char*>(channel.ptr), channel.len),
        std::string(reinterpret_cast<const char*>(args.ptr), args.len)};
    std::lock_guard lock(state->queue_mu);
    if (state->stopping.load()) return 0;
    state->owner_jobs.push_back(std::move(job));
    if (state->loop) uv_async_send(&state->wakeup);
    return request;
  } catch (...) {
    return 0;
  }
#else
  (void)window;
  (void)document;
  (void)channel;
  (void)args;
  return 0;
#endif
}

int32_t emoon_node_post_window_close(uint64_t id) {
#ifdef EMOON_HAS_LIBNODE
  auto* state = current_owner_env;
  // Close posting is scoped to the owner pump for one Node environment. It is
  // never valid inside synchronous load dispatch or outside an owner wait.
  if (!state || state->stopping.load() || current_load) return 0;
  if (!id || id > max_safe_js_integer) return 0;
  try {
    OwnerJob job{};
    job.kind = OwnerJobKind::WindowClose;
    job.native_window_id = id;
    std::lock_guard lock(state->queue_mu);
    if (state->stopping.load()) return 0;
    state->owner_jobs.push_back(std::move(job));
    if (state->loop) uv_async_send(&state->wakeup);
    return 1;
  } catch (...) {
    return 0;
  }
#else
  (void)id;
  return 0;
#endif
}

int32_t emoon_node_post_menu_quit(uint64_t id) {
#ifdef EMOON_HAS_LIBNODE
  auto* state = current_owner_env;
  // Menu-quit posting is scoped to the owner pump for one Node environment. It
  // is never valid inside synchronous load dispatch or outside an owner wait.
  if (!state || state->stopping.load() || current_load) return 0;
  if (!id || id > max_safe_js_integer) return 0;
  try {
    OwnerJob job{};
    job.kind = OwnerJobKind::MenuQuit;
    job.native_window_id = id;
    std::lock_guard lock(state->queue_mu);
    if (state->stopping.load()) return 0;
    state->owner_jobs.push_back(std::move(job));
    if (state->loop) uv_async_send(&state->wakeup);
    return 1;
  } catch (...) {
    return 0;
  }
#else
  (void)id;
  return 0;
#endif
}

static EmoonResult finish_node_env(EmoonNodeEnvHandle env, bool cancel,
                                   EmoonWindowDispatch dispatch = nullptr,
                                   void* context = nullptr,
                                   EmoonInvokeReplyDispatch on_reply = nullptr,
                                   EmoonOwnerPump pump = nullptr,
                                   EmoonNotificationDispatch on_notification = nullptr) {
  try {
#ifdef EMOON_HAS_LIBNODE
    std::unique_ptr<NodeEnvState> owned;
    {
      std::lock_guard<std::mutex> lock(g_state_mu);
      auto it = g_node_envs.find(env);
      if (it == g_node_envs.end()) {
        return cancel ? make_ok(0) : make_err(EMOON_ERR_HANDLE_REVOKED, "invalid worker");
      }
      owned = std::move(it->second);
      g_node_envs.erase(it);
    }
    bool callback_failed = false;
    struct OwnerEnvGuard {
      NodeEnvState* previous;
      explicit OwnerEnvGuard(NodeEnvState* env) : previous(current_owner_env) {
        current_owner_env = env;
      }
      ~OwnerEnvGuard() { current_owner_env = previous; }
    } owner_env_guard(owned.get());
    if (cancel) {
      std::lock_guard<std::mutex> lock(owned->queue_mu);
      owned->stopping.store(true);
      owned->changed.notify_all();
      if (owned->loop) uv_async_send(&owned->wakeup);
    } else {
      std::unique_lock lock(owned->queue_mu);
      owned->capture_replies = on_reply != nullptr;

      while (true) {
        auto ready = [&] {
          return owned->stopping.load() || !owned->request.empty() ||
                 !owned->replies.empty() || !owned->notifications.empty();
        };
        if (!pump) {
          owned->changed.wait(lock, ready);
        } else {
          bool signaled = owned->changed.wait_for(lock, std::chrono::milliseconds(8), ready);
          if (!signaled) {
            lock.unlock();
            auto* previous = current_load;
            current_load = nullptr;
            try {
              pump(context);
            } catch (...) {
              callback_failed = true;
            }
            current_load = previous;
            lock.lock();
            continue;
          }
        }
        if (owned->stopping.load()) break;
        // A later synchronous request must not overtake published replies.
        if (auto reply = owned->replies.try_pop()) {
          lock.unlock();
          auto* previous = current_load;
          current_load = nullptr;
          try {
            on_reply(context, reply->window, reply->document, reply->request,
                     reply->success, {reinterpret_cast<const uint8_t*>(reply->bytes.data()),
                                      reply->bytes.size()});
          } catch (...) {
            callback_failed = true;
          }
          current_load = previous;
          lock.lock();
          continue;
        }
        if (!owned->request.empty()) {
          // The worker cannot change the request until it receives the reply.
          // Never hold a registry or queue lock while entering MoonBit.
          EmoonSlice request{reinterpret_cast<const uint8_t*>(owned->request.data()),
                             owned->request.size()};
          lock.unlock();
          int32_t result = 0;
          auto* previous = current_load;
          current_load = &owned->batch;
          try {
            if (dispatch) result = dispatch(context, request);
          } catch (...) {
            // Always release the waiting JS caller, even for a broken host.
            result = -1;
          }
          current_load = previous;
          lock.lock();
          owned->response = result;
          owned->request.clear();
          owned->changed.notify_one();
          continue;
        }
        if (on_notification && !owned->notifications.empty()) {
          auto notification = std::move(owned->notifications.front());
          owned->notifications.pop_front();
          EmoonSlice channel{reinterpret_cast<const uint8_t*>(notification.channel.data()),
                             notification.channel.size()};
          EmoonSlice body{reinterpret_cast<const uint8_t*>(notification.args.data()),
                          notification.args.size()};
          lock.unlock();
          auto* previous = current_load;
          current_load = nullptr;
          try {
            on_notification(context, notification.window, notification.document,
                            notification.send_id, channel, body);
          } catch (...) {
            callback_failed = true;
          }
          current_load = previous;
          lock.lock();
          continue;
        }
        continue;
      }
    }
    if (owned->worker.joinable()) {
      owned->worker.join();
    }
    if (callback_failed || owned->overflow)
      return make_err(EMOON_ERR_INTERNAL, "invoke reply dispatch failed");
    if (!cancel && owned->exit_code != 0)
      return make_err(EMOON_ERR_JS_EXCEPTION, "embedded main failed");
    return make_ok(0);
#else
    if (!cancel) return make_err(EMOON_ERR_NOT_INITIALIZED, "no libnode");
    (void)env;
    return make_ok(0);
#endif
  } catch (const std::exception& e) {
    return make_err(EMOON_ERR_INTERNAL, e.what());
  } catch (...) {
    return make_err(EMOON_ERR_INTERNAL, "unknown C++ exception in emoon_node_env_shutdown");
  }
}

EmoonResult emoon_node_env_wait_dispatch_replies(
    EmoonNodeEnvHandle env, EmoonWindowDispatch dispatch,
    EmoonInvokeReplyDispatch on_reply, void* context) {
  return finish_node_env(env, false, dispatch, context, on_reply);
}

EmoonResult emoon_node_env_wait_dispatch(
    EmoonNodeEnvHandle env, EmoonWindowDispatch dispatch, void* context) {
  return finish_node_env(env, false, dispatch, context);
}

EmoonResult emoon_node_env_wait_dispatch_pump(
    EmoonNodeEnvHandle env, EmoonWindowDispatch dispatch, EmoonOwnerPump pump,
    void* context) {
  return finish_node_env(env, false, dispatch, context, nullptr, pump);
}

EmoonResult emoon_node_env_wait_dispatch_pump_replies(
    EmoonNodeEnvHandle env, EmoonWindowDispatch dispatch,
    EmoonInvokeReplyDispatch on_reply, EmoonOwnerPump pump, void* context) {
  return finish_node_env(env, false, dispatch, context, on_reply, pump);
}

EmoonResult emoon_node_env_wait_dispatch_notify(
    EmoonNodeEnvHandle env, EmoonWindowDispatch dispatch,
    EmoonInvokeReplyDispatch on_reply,
    EmoonNotificationDispatch on_notification, EmoonOwnerPump pump,
    void* context) {
  return finish_node_env(env, false, dispatch, context, on_reply, pump,
                         on_notification);
}

EmoonResult emoon_node_env_wait(EmoonNodeEnvHandle env) {
  return finish_node_env(env, false);
}

EmoonResult emoon_node_env_shutdown(EmoonNodeEnvHandle env) {
  return finish_node_env(env, true);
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
    uv_loop_init(&state->loop);
    state->loop_initialized = true;
    state->allocator = v8::ArrayBuffer::Allocator::NewDefaultAllocator();
    v8::Isolate::CreateParams params;
    params.array_buffer_allocator = state->allocator;
    state->isolate = v8::Isolate::Allocate();
    g_platform->RegisterIsolate(state->isolate, &state->loop);
    v8::Isolate::Initialize(state->isolate, params);
    state->isolate->SetHostImportModuleDynamicallyCallback(
        import_registered_module_dynamically);
    state->isolate->SetHostInitializeImportMetaObjectCallback(initialize_import_meta);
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
        cit->second->revoke();
        cit->second->context.Reset();
        cit = g_contexts.erase(cit);
      } else {
        ++cit;
      }
    }
    v8::Isolate* v8_iso = it->second->isolate;
    it->second->bridges.clear();
    g_platform->DisposeIsolate(v8_iso);
    if (it->second->loop_initialized) {
      uv_run(&it->second->loop, UV_RUN_DEFAULT);
      uv_loop_close(&it->second->loop);
    }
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
    v8::Context::Scope context_scope(ctx);
    if (!install_web_random(v8_iso, ctx)) {
      return make_err(EMOON_ERR_INTERNAL, "failed to install crypto");
    }
    if (!install_structured_clone(v8_iso, ctx)) {
      return make_err(EMOON_ERR_INTERNAL, "failed to install structuredClone");
    }
    if (!ctx->Global()
             ->SetPrivate(ctx, module_state_key(v8_iso),
                          v8::External::New(v8_iso, state.get()))
             .FromMaybe(false)) {
      return make_err(EMOON_ERR_INTERNAL, "failed to attach module state");
    }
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

int32_t emoon_v8_install_module_root(EmoonV8ContextHandle id, const uint8_t* root,
                                     int32_t length) {
#ifdef EMOON_HAS_LIBNODE
  try {
    if (!root || length <= 0 || length > 4096 || root[0] != '/' ||
        std::memchr(root, 0, static_cast<size_t>(length))) return -1;
    std::lock_guard<std::mutex> lock(g_state_mu);
    auto it = g_contexts.find(id);
    if (it == g_contexts.end()) return -1;
    auto& state = *it->second;
    if (state.kind != EMOON_CTX_RENDERER || state.revoked->load() ||
        state.owner != std::this_thread::get_id() || !state.module_root.empty() ||
        !state.modules.empty()) return -1;
    state.module_root.assign(reinterpret_cast<const char*>(root), static_cast<size_t>(length));
    return 0;
  } catch (...) { return -1; }
#else
  (void)id; (void)root; (void)length;
  return -1;
#endif
}

int32_t emoon_v8_install_measure(EmoonV8ContextHandle id, void* user,
    EmoonMeasureFn measure, void (*release)(void*)) {
#ifdef EMOON_HAS_LIBNODE
  try {
    std::shared_ptr<void> owner(user, release);
    std::lock_guard<std::mutex> lock(g_state_mu);
    auto it = g_contexts.find(id);
    if (it == g_contexts.end()) return -1;
    auto& state = *it->second;
    if (state.kind != EMOON_CTX_RENDERER || state.revoked->load() ||
        state.owner != std::this_thread::get_id() || state.measure) return -1;
    auto* iso = state.isolate;
    v8::Locker locker(iso);
    v8::Isolate::Scope scope(iso);
    v8::HandleScope handles(iso);
    auto ctx = state.context.Get(iso);
    v8::Context::Scope context_scope(ctx);
    v8::Local<v8::Function> fn;
    auto callback = [](const v8::FunctionCallbackInfo<v8::Value>& args) {
      // Script execution already holds the registry lock. Resolve by handle
      // rather than keeping a pointer alive in a cross-context proxy.
      auto entry = g_contexts.find(args.Data().As<v8::BigInt>()->Uint64Value());
      if (entry == g_contexts.end() || args.Length() != 1 || !args[0]->IsString()) return;
      auto& s = *entry->second;
      if (s.revoked->load() || !s.measure || s.owner != std::this_thread::get_id() ||
          args[0].As<v8::String>()->Length() > 8 * 1024 * 1024) return;
      v8::String::Utf8Value input(args.GetIsolate(), args[0]);
      if (!*input) return;
      char result[512];
      const size_t len = s.measure(s.layout_owner.get(),
          {reinterpret_cast<const uint8_t*>(*input), static_cast<size_t>(input.length())},
          result, sizeof(result));
      v8::Local<v8::String> value;
      if (len && len <= sizeof(result) && v8::String::NewFromUtf8(args.GetIsolate(),
          result, v8::NewStringType::kNormal, static_cast<int>(len)).ToLocal(&value))
        args.GetReturnValue().Set(value);
    };
    if (!v8::Function::New(ctx, callback, v8::BigInt::NewFromUnsigned(iso, id)).ToLocal(&fn) ||
        !ctx->Global()->CreateDataProperty(ctx, v8::String::NewFromUtf8Literal(iso,
            "__emoonMeasureSnapshot"), fn).FromMaybe(false)) return -1;
    state.layout_owner = std::move(owner);
    state.measure = measure;
    return 0;
  } catch (...) { return -1; }
#else
  (void)id;
  (void)measure;
  release(user);
  return -1;
#endif
}

int32_t emoon_v8_install_send_sync(EmoonV8ContextHandle id, int32_t window_id) {
#ifdef EMOON_HAS_LIBNODE
  try {
    std::lock_guard<std::mutex> lock(g_state_mu);
    auto it = g_contexts.find(id);
    if (it == g_contexts.end()) return -1;
    auto& state = *it->second;
    if (state.kind != EMOON_CTX_PRELOAD || state.revoked->load() ||
        state.owner != std::this_thread::get_id() || window_id <= 0) return -1;
    auto* iso = state.isolate;
    v8::Locker locker(iso);
    v8::Isolate::Scope scope(iso);
    v8::HandleScope handles(iso);
    auto ctx = state.context.Get(iso);
    v8::Context::Scope context_scope(ctx);
    v8::Local<v8::Function> fn;
    auto callback = [](const v8::FunctionCallbackInfo<v8::Value>& args) {
      auto* isolate = args.GetIsolate();
      if (args.Length() != 2 || !args[0]->IsString() || !args[1]->IsString()) return;
      auto* env_state = current_owner_env;
      if (!env_state || env_state->stopping.load()) return;
      if (args[0].As<v8::String>()->Length() > 256 ||
          args[1].As<v8::String>()->Length() > 65536) return;
      v8::String::Utf8Value ch(isolate, args[0]);
      v8::String::Utf8Value payload(isolate, args[1]);
      if (!*ch || !*payload) return;
      const int32_t win = args.Data().As<v8::Int32>()->Value();
      std::string reply_json;
      bool ok = false;
      {
        std::unique_lock<std::mutex> lk(env_state->queue_mu);
        if (env_state->stopping.load()) return;
        env_state->sync_ipc.window = win;
        env_state->sync_ipc.channel.assign(*ch, ch.length());
        env_state->sync_ipc.args_json.assign(*payload, payload.length());
        env_state->sync_ipc.ok = false;
        env_state->sync_ipc.reply_json.clear();
        env_state->sync_ipc.done = false;
        env_state->sync_ipc.pending = true;
        env_state->changed.notify_one();
        if (env_state->loop) {
          uv_async_send(&env_state->wakeup);
        }
        env_state->sync_changed.wait(lk, [&] {
          return env_state->sync_ipc.done || env_state->stopping.load();
        });
        if (!env_state->stopping.load() && env_state->sync_ipc.ok) {
          ok = true;
          reply_json = std::move(env_state->sync_ipc.reply_json);
        }
      }
      if (ok) {
        v8::Local<v8::String> value;
        if (v8::String::NewFromUtf8(isolate, reply_json.data(),
                v8::NewStringType::kNormal, static_cast<int>(reply_json.size())).ToLocal(&value)) {
          args.GetReturnValue().Set(value);
        }
      }
    };
    if (!v8::Function::New(ctx, callback, v8::Int32::New(iso, window_id)).ToLocal(&fn) ||
        !ctx->Global()->CreateDataProperty(ctx, v8::String::NewFromUtf8Literal(iso,
            "__emoonSendSync"), fn).FromMaybe(false)) return -1;
    return 0;
  } catch (...) { return -1; }
#else
  (void)id;
  (void)window_id;
  return 0;
#endif
}

EmoonResult emoon_v8_context_revoke_handles(EmoonV8ContextHandle ctx) {
  std::lock_guard<std::mutex> lock(g_state_mu);
#ifdef EMOON_HAS_LIBNODE
  auto it = g_contexts.find(ctx);
  if (it != g_contexts.end()) {
    it->second->revoke();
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
    it->second->revoke();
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
    if (it == g_contexts.end() || it->second->revoked->load()) {
      return make_err(EMOON_ERR_HANDLE_REVOKED, "context revoked or invalid");
    }
    v8::Isolate* iso = it->second->isolate;
    v8::Locker locker(iso);
    v8::Isolate::Scope iso_scope(iso);
    v8::HandleScope hs(iso);
    v8::Local<v8::Context> local_ctx = it->second->context.Get(iso);
    v8::Context::Scope ctx_scope(local_ctx);
    v8::TryCatch try_catch(iso);

    v8::Local<v8::Script> script;
    const bool cacheable = source.len > 0 && source.len <= 256 && filename.len <= 128;
    std::string cache_key;
    if (cacheable) {
      const std::string len_prefix = std::to_string(filename.len);
      cache_key.reserve(len_prefix.size() + 1 + filename.len + source.len);
      cache_key.append(len_prefix);
      cache_key.push_back(':');
      if (filename.len > 0) {
        cache_key.append(reinterpret_cast<const char*>(filename.ptr), filename.len);
      }
      cache_key.append(reinterpret_cast<const char*>(source.ptr), source.len);
      auto cached = it->second->script_cache.find(cache_key);
      if (cached != it->second->script_cache.end()) {
        script = cached->second.Get(iso)->BindToCurrentContext();
      }
    }
    if (script.IsEmpty()) {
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
      if (!v8::Script::Compile(local_ctx, src, &origin).ToLocal(&script)) {
        v8::String::Utf8Value err(iso, try_catch.Exception());
        return make_err(EMOON_ERR_JS_EXCEPTION, *err ? *err : "compile error");
      }
      if (cacheable && it->second->script_cache.size() < 64) {
        it->second->script_cache.emplace(
            std::move(cache_key),
            v8::Global<v8::UnboundScript>(iso, script->GetUnboundScript()));
      }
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

EmoonResult emoon_node_module_register(
    EmoonV8ContextHandle ctx,
    EmoonSlice parent_url,
    EmoonSlice specifier,
    EmoonSlice url,
    EmoonSlice source) {
  try {
    if ((parent_url.ptr == nullptr && parent_url.len != 0) ||
        (specifier.ptr == nullptr && specifier.len != 0) ||
        url.ptr == nullptr || url.len == 0 || url.len > 4096 ||
        parent_url.len > 4096 || specifier.len > 4096 ||
        (source.ptr == nullptr && source.len != 0) || source.len > 8 * 1024 * 1024) {
      return make_err(EMOON_ERR_INVALID_ARG, "invalid module registration");
    }
    std::lock_guard<std::mutex> lock(g_state_mu);
#ifdef EMOON_HAS_LIBNODE
    auto it = g_contexts.find(ctx);
    if (it == g_contexts.end() || it->second->revoked->load()) {
      return make_err(EMOON_ERR_HANDLE_REVOKED, "context revoked or invalid");
    }
    const std::string parent = parent_url.len
        ? std::string(reinterpret_cast<const char*>(parent_url.ptr), parent_url.len)
        : std::string();
    const std::string exact = specifier.len
        ? std::string(reinterpret_cast<const char*>(specifier.ptr), specifier.len)
        : std::string();
    const std::string canonical(reinterpret_cast<const char*>(url.ptr), url.len);
    const std::string text = source.len
        ? std::string(reinterpret_cast<const char*>(source.ptr), source.len)
        : std::string();
    auto& record = it->second->modules[canonical];
    if (record.module.IsEmpty()) record.source = text;
    if (!parent.empty() && !exact.empty()) {
      it->second->module_edges[module_edge_key(parent, exact)] = canonical;
    }
    return make_ok(0);
#else
    auto it = g_stub_contexts.find(ctx);
    if (it == g_stub_contexts.end() || it->second->revoked) {
      return make_err(EMOON_ERR_HANDLE_REVOKED, "context revoked or invalid");
    }
    return make_err(EMOON_ERR_NOT_INITIALIZED, "libnode module support unavailable");
#endif
  } catch (const std::exception& e) {
    return make_err(EMOON_ERR_INTERNAL, e.what());
  } catch (...) {
    return make_err(EMOON_ERR_INTERNAL, "unknown C++ exception in emoon_node_module_register");
  }
}

EmoonResult emoon_v8_eval_module(
    EmoonV8ContextHandle ctx,
    EmoonSlice source,
    EmoonSlice specifier,
    EmoonOwnedBuf* out_json) {
  try {
    if (out_json != nullptr) {
      *out_json = EmoonOwnedBuf{nullptr, 0};
    }
    std::lock_guard<std::mutex> lock(g_state_mu);
#ifdef EMOON_HAS_LIBNODE
    auto it = g_contexts.find(ctx);
    if (it == g_contexts.end() || it->second->revoked->load()) {
      return make_err(EMOON_ERR_HANDLE_REVOKED, "context revoked or invalid");
    }
    v8::Isolate* iso = it->second->isolate;
    v8::Locker locker(iso);
    v8::Isolate::Scope iso_scope(iso);
    v8::HandleScope hs(iso);
    v8::Local<v8::Context> local_ctx = it->second->context.Get(iso);
    v8::Context::Scope ctx_scope(local_ctx);
    v8::TryCatch try_catch(iso);

    const std::string url = specifier.len
        ? std::string(reinterpret_cast<const char*>(specifier.ptr), specifier.len)
        : std::string();
    const std::string text = source.len
        ? std::string(reinterpret_cast<const char*>(source.ptr), source.len)
        : std::string();
    auto& record = it->second->modules[url];
    if (record.module.IsEmpty()) record.source = text;
    v8::Local<v8::Module> module;
    if (!compile_registered_module(it->second.get(), local_ctx, url).ToLocal(&module)) {
      v8::String::Utf8Value err(iso, try_catch.Exception());
      return make_err(EMOON_ERR_JS_EXCEPTION, *err ? *err : "module compile error");
    }
    if (module->GetStatus() == v8::Module::kUninstantiated &&
        !module->InstantiateModule(local_ctx, resolve_registered_module).FromMaybe(false)) {
      v8::String::Utf8Value err(iso, try_catch.Exception());
      return make_err(EMOON_ERR_JS_EXCEPTION, *err ? *err : "module instantiation error");
    }
    if (module->GetStatus() == v8::Module::kErrored) {
      v8::String::Utf8Value err(iso, module->GetException());
      return make_err(EMOON_ERR_JS_EXCEPTION, *err ? *err : "module evaluation error");
    }
    v8::Local<v8::Value> res = v8::Undefined(iso);
    if (module->GetStatus() == v8::Module::kInstantiated) {
      if (!module->Evaluate(local_ctx).ToLocal(&res)) {
        v8::String::Utf8Value err(iso, try_catch.Exception());
        return make_err(EMOON_ERR_JS_EXCEPTION, *err ? *err : "module evaluation error");
      }
      if (res->IsPromise()) {
        auto evaluation = res.As<v8::Promise>();
        if (evaluation->State() == v8::Promise::kRejected) {
          v8::String::Utf8Value err(iso, evaluation->Result());
          return make_err(EMOON_ERR_JS_EXCEPTION, *err ? *err : "module evaluation rejected");
        }
        if (evaluation->State() == v8::Promise::kFulfilled) {
          res = evaluation->Result();
        } else {
          res = v8::Undefined(iso);
        }
      }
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
    (void)specifier;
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
    return make_err(EMOON_ERR_INTERNAL, "unknown C++ exception in emoon_v8_eval_module");
  }
}

#ifdef EMOON_HAS_LIBNODE
namespace {

static v8::Local<v8::Value> clone_value_across_realms(
    v8::Isolate* iso,
    V8IsolateState* owner, const std::shared_ptr<std::atomic<bool>>& revoked,
    v8::Local<v8::Context> src_ctx,
    v8::Local<v8::Context> dst_ctx,
    v8::Local<v8::Value> val,
    int depth);

static void bridge_proxy_callback(const v8::FunctionCallbackInfo<v8::Value>& info) {
  v8::Isolate* iso = info.GetIsolate();
  v8::HandleScope hs(iso);
  auto* binding = reinterpret_cast<BridgeFnBinding*>(
      info.Data().As<v8::External>()->Value());
  v8::Local<v8::Context> caller_ctx = iso->GetCurrentContext();

  // V8 can reenter this callback while an outer eval or checkpoint owns
  // g_state_mu. Do not touch the registry here.
  if (binding->revoked->load()) {
    iso->ThrowException(v8::Exception::Error(
        v8::String::NewFromUtf8Literal(iso, "emoon: contextBridge handle revoked")));
    return;
  }

  v8::Local<v8::Context> src_ctx = binding->source_ctx.Get(iso);
  v8::Local<v8::Function> fn = binding->target_fn.Get(iso);

  // Clone arguments from caller_ctx into src_ctx (including callback functions!)
  std::vector<v8::Local<v8::Value>> args;
  args.reserve(static_cast<size_t>(info.Length()));
  for (int i = 0; i < info.Length(); ++i) {
    args.push_back(clone_value_across_realms(
        iso, binding->owner, binding->revoked, caller_ctx, src_ctx, info[i], 0));
  }

  v8::Local<v8::Value> raw_ret;
  std::string err_msg;
  bool threw = false;
  {
    v8::Context::Scope src_scope(src_ctx);
    v8::TryCatch tc(iso);
    if (!fn->Call(src_ctx, v8::Undefined(iso), static_cast<int>(args.size()),
                  args.empty() ? nullptr : args.data())
             .ToLocal(&raw_ret)) {
      threw = true;
      v8::String::Utf8Value utf8(iso, tc.Exception());
      err_msg = *utf8 ? *utf8 : "contextBridge invocation failed";
    }
  }

  // Reconstruct thrown exceptions inside the caller's Realm (zero prototype leakage)
  if (threw) {
    v8::Local<v8::String> msg_v8 =
        v8::String::NewFromUtf8(iso, err_msg.data(), v8::NewStringType::kNormal,
                                static_cast<int>(err_msg.size()))
            .ToLocalChecked();
    iso->ThrowException(v8::Exception::Error(msg_v8));
    return;
  }

  // Bridge Promises across Realms via caller-Realm Promise::Resolver
  if (raw_ret->IsPromise()) {
    v8::Local<v8::Promise::Resolver> resolver =
        v8::Promise::Resolver::New(caller_ctx).ToLocalChecked();
    v8::Local<v8::Promise> src_promise = raw_ret.As<v8::Promise>();

    v8::Context::Scope src_scope(src_ctx);
    // Attach minimal pass-through fulfillment/rejection forwarding
    auto on_ok = v8::Function::New(
        caller_ctx,
        [](const v8::FunctionCallbackInfo<v8::Value>& cb_info) {
          v8::Isolate* i = cb_info.GetIsolate();
          auto r = cb_info.Data().As<v8::Promise::Resolver>();
          v8::Local<v8::Context> c = i->GetCurrentContext();
          v8::Local<v8::Value> v = cb_info.Length() > 0 ? cb_info[0] : v8::Undefined(i).As<v8::Value>();
          (void)r->Resolve(c, v).FromMaybe(false);
        },
        resolver)
        .ToLocalChecked();
    auto on_err = v8::Function::New(
        caller_ctx,
        [](const v8::FunctionCallbackInfo<v8::Value>& cb_info) {
          v8::Isolate* i = cb_info.GetIsolate();
          auto r = cb_info.Data().As<v8::Promise::Resolver>();
          v8::Local<v8::Context> c = i->GetCurrentContext();
          v8::String::Utf8Value utf8(i, cb_info.Length() > 0 ? cb_info[0] : v8::Undefined(i).As<v8::Value>());
          std::string m = *utf8 ? *utf8 : "contextBridge promise rejected";
          v8::Local<v8::String> ms =
              v8::String::NewFromUtf8(i, m.data(), v8::NewStringType::kNormal, static_cast<int>(m.size()))
                  .ToLocalChecked();
          (void)r->Reject(c, v8::Exception::Error(ms)).FromMaybe(false);
        },
        resolver)
        .ToLocalChecked();
    (void)src_promise->Then(src_ctx, on_ok, on_err).IsEmpty();
    info.GetReturnValue().Set(resolver->GetPromise());
    return;
  }

  info.GetReturnValue().Set(clone_value_across_realms(
      iso, binding->owner, binding->revoked, src_ctx, caller_ctx, raw_ret, 0));
}

static v8::Local<v8::Value> clone_value_across_realms(
    v8::Isolate* iso,
    V8IsolateState* owner, const std::shared_ptr<std::atomic<bool>>& revoked,
    v8::Local<v8::Context> src_ctx,
    v8::Local<v8::Context> dst_ctx,
    v8::Local<v8::Value> val,
    int depth) {
  if (depth > 32 || val.IsEmpty() || val->IsUndefined() || val->IsNull()) {
    return v8::Undefined(iso);
  }
  if (val->IsBoolean() || val->IsNumber() || val->IsString() || val->IsBigInt()) {
    return val;
  }
  if (val->IsFunction()) {
    auto* binding = owner->bridges.emplace_back(std::make_unique<BridgeFnBinding>()).get();
    binding->owner = owner;
    binding->revoked = revoked;
    binding->source_ctx.Reset(iso, src_ctx);
    binding->target_fn.Reset(iso, val.As<v8::Function>());
    v8::Context::Scope dst_scope(dst_ctx);
    return v8::Function::New(dst_ctx, bridge_proxy_callback,
                             v8::External::New(iso, binding))
        .ToLocalChecked();
  }
  if (val->IsArray()) {
    v8::Local<v8::Array> src_arr = val.As<v8::Array>();
    uint32_t len = src_arr->Length();
    v8::Context::Scope dst_scope(dst_ctx);
    v8::Local<v8::Array> dst_arr = v8::Array::New(iso, static_cast<int>(len));
    for (uint32_t i = 0; i < len; ++i) {
      v8::Local<v8::Value> elem;
      if (src_arr->Get(src_ctx, i).ToLocal(&elem)) {
        v8::Local<v8::Value> cloned =
            clone_value_across_realms(iso, owner, revoked, src_ctx, dst_ctx, elem, depth + 1);
        (void)dst_arr->Set(dst_ctx, i, cloned).FromMaybe(false);
      }
    }
    (void)dst_arr->SetIntegrityLevel(dst_ctx, v8::IntegrityLevel::kFrozen).FromMaybe(false);
    return dst_arr;
  }
  if (val->IsObject()) {
    v8::Local<v8::Object> src_obj = val.As<v8::Object>();
    v8::Local<v8::Array> keys;
    if (!src_obj->GetOwnPropertyNames(src_ctx).ToLocal(&keys)) {
      return v8::Object::New(iso);
    }
    v8::Context::Scope dst_scope(dst_ctx);
    v8::Local<v8::Object> dst_obj = v8::Object::New(iso);
    for (uint32_t i = 0; i < keys->Length(); ++i) {
      v8::Local<v8::Value> k;
      v8::Local<v8::Value> v;
      if (keys->Get(src_ctx, i).ToLocal(&k) && src_obj->Get(src_ctx, k).ToLocal(&v)) {
        v8::Local<v8::Value> cloned =
            clone_value_across_realms(iso, owner, revoked, src_ctx, dst_ctx, v, depth + 1);
        (void)dst_obj->Set(dst_ctx, k, cloned).FromMaybe(false);
      }
    }
    (void)dst_obj->SetIntegrityLevel(dst_ctx, v8::IntegrityLevel::kFrozen).FromMaybe(false);
    return dst_obj;
  }
  return v8::Undefined(iso);
}

}  // namespace
#endif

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
        pit->second->isolate_handle != rit->second->isolate_handle ||
        pit->second->revoked->load() || rit->second->revoked->load()) {
      return make_err(EMOON_ERR_HANDLE_REVOKED, "preload or renderer context invalid/revoked");
    }
    v8::Isolate* iso = rit->second->isolate;
    v8::Locker locker(iso);
    v8::Isolate::Scope iso_scope(iso);
    v8::HandleScope hs(iso);
    v8::Local<v8::Context> p_ctx = pit->second->context.Get(iso);
    v8::Local<v8::Context> r_ctx = rit->second->context.Get(iso);

    std::string key(reinterpret_cast<const char*>(api_key.ptr), api_key.len);
    std::string desc(reinterpret_cast<const char*>(descriptor_json.ptr), descriptor_json.len);

    // Evaluate descriptor expression in Preload Context (supports both JSON objects
    // AND real Preload objects containing functions, closures, Promises, callbacks).
    v8::Local<v8::Value> preload_val;
    {
      v8::Context::Scope p_scope(p_ctx);
      v8::TryCatch tc(iso);
      std::string expr = "(" + desc + ")";
      v8::Local<v8::String> expr_v8 =
          v8::String::NewFromUtf8(iso, expr.data(), v8::NewStringType::kNormal,
                                  static_cast<int>(expr.size()))
              .ToLocalChecked();
      v8::Local<v8::Script> script;
      if (!v8::Script::Compile(p_ctx, expr_v8).ToLocal(&script) ||
          !script->Run(p_ctx).ToLocal(&preload_val)) {
        v8::String::Utf8Value err(iso, tc.Exception());
        return make_err(EMOON_ERR_JS_EXCEPTION, *err ? *err : "invalid contextBridge descriptor");
      }
    }

    // Recursively clone & freeze data AND wrap functions as revocable cross-Realm proxies
    v8::Local<v8::Value> exposed =
        clone_value_across_realms(iso, g_isolates.at(pit->second->isolate_handle).get(),
                                  pit->second->revoked, p_ctx, r_ctx, preload_val, 0);

    v8::Context::Scope r_scope(r_ctx);
    v8::Local<v8::String> key_v8 =
        v8::String::NewFromUtf8(iso, key.data(), v8::NewStringType::kNormal, static_cast<int>(key.size()))
            .ToLocalChecked();
    if (!r_ctx->Global()->Set(r_ctx, key_v8, exposed).FromMaybe(false)) {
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
  static const char kVer[] = "libnode:" NODE_VERSION_STRING;
#else
  static const char kVer[] = "shim-stub:24.22.3";
#endif
  return EmoonSlice{reinterpret_cast<const uint8_t*>(kVer), sizeof(kVer) - 1};
}

}  // extern "C"

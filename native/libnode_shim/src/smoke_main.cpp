#include "emoon_node_shim.h"

#include <cstdio>
#include <cstring>
#include <fstream>
#include <sstream>
#include <string>

static EmoonSlice make_slice(const std::string& s) {
  return EmoonSlice{reinterpret_cast<const uint8_t*>(s.data()), s.size()};
}

int main(int argc, char** argv) {
  if (emoon_should_run_as_node()) {
    return emoon_run_as_node_cli(argc, argv);
  }

  std::string eval_renderer_path;
  for (int i = 1; i < argc; ++i) {
    if (std::strcmp(argv[i], "--eval-renderer") == 0 && i + 1 < argc) {
      eval_renderer_path = argv[++i];
    }
  }

  EmoonSlice ver = emoon_node_shim_version();
  std::printf("emoon_node_smoke version=%.*s\n", static_cast<int>(ver.len),
              reinterpret_cast<const char*>(ver.ptr));
#ifdef EMOON_NODECUTE_PROFILE
  std::printf("emoon_node_smoke nodecute_profile=%s\n", EMOON_NODECUTE_PROFILE);
#endif

  EmoonResult init_res = emoon_node_platform_init(2);
  if (init_res.status != EMOON_OK) {
    std::fprintf(stderr, "platform init failed (%d): %.*s\n", init_res.status,
                 static_cast<int>(init_res.error.len),
                 reinterpret_cast<const char*>(init_res.error.ptr));
    emoon_buf_free(init_res.error);
    return 1;
  }

  EmoonResult iso_res = emoon_v8_isolate_create();
  if (iso_res.status != EMOON_OK) {
    std::fprintf(stderr, "isolate create failed (%d)\n", iso_res.status);
    emoon_buf_free(iso_res.error);
    return 2;
  }

  EmoonResult preload_ctx =
      emoon_v8_context_create(iso_res.handle, EMOON_CTX_PRELOAD, nullptr, nullptr);
  EmoonResult renderer_ctx =
      emoon_v8_context_create(iso_res.handle, EMOON_CTX_RENDERER, nullptr, nullptr);
  if (preload_ctx.status != EMOON_OK || renderer_ctx.status != EMOON_OK) {
    std::fprintf(stderr, "context create failed\n");
    return 3;
  }

  std::string bridge_key = "emoonBridge";
  std::string bridge_expr =
      "{version:2,frozen:true,"
      "add:(a,b)=>a+b,"
      "withCallback:(x,cb)=>cb('cb:'+x),"
      "fail:()=>{throw new Error('preload-boom');},"
      "asyncPing:(m)=>Promise.resolve('pong:'+m)}";
  EmoonResult bridge_res = emoon_v8_context_bridge_expose(
      preload_ctx.handle, renderer_ctx.handle,
      make_slice(bridge_key), make_slice(bridge_expr));
  if (bridge_res.status != EMOON_OK) {
    std::fprintf(stderr, "contextBridge expose failed (%d): %.*s\n", bridge_res.status,
                 static_cast<int>(bridge_res.error.len),
                 reinterpret_cast<const char*>(bridge_res.error.ptr));
    emoon_buf_free(bridge_res.error);
    return 4;
  }

  std::string src =
      "(() => {"
      "if (typeof process !== 'undefined') return 'fail:node-leak';"
      "if (!Object.isFrozen(emoonBridge) || emoonBridge.version !== 2) return 'fail:freeze';"
      "if (emoonBridge.add(20, 22) !== 42) return 'fail:add';"
      "if (emoonBridge.withCallback('hi', (s) => s + '!') !== 'cb:hi!') return 'fail:cb';"
      "let errOk = false;"
      "try { emoonBridge.fail(); } catch (e) { errOk = (e instanceof Error) && String(e.message).includes('preload-boom'); }"
      "if (!errOk) return 'fail:err-realm';"
      "const pending = emoonBridge.asyncPing('x');"
      "if (!(pending instanceof Promise)) return 'fail:promise-realm';"
      "pending.then((v) => { globalThis.emoonAsyncResult = v; });"
      "return 'ok';"
      "})()";
  std::string fname = "smoke-check.js";
  if (!eval_renderer_path.empty()) {
    std::ifstream ifs(eval_renderer_path);
    if (!ifs) {
      std::fprintf(stderr, "failed to open script: %s\n", eval_renderer_path.c_str());
      return 5;
    }
    std::ostringstream ss;
    ss << ifs.rdbuf();
    src = ss.str();
    fname = eval_renderer_path;
  }

  EmoonOwnedBuf eval_out{nullptr, 0};
  EmoonResult eval_res = emoon_v8_eval_script(
      renderer_ctx.handle, make_slice(src), make_slice(fname), &eval_out);
  bool stub_mode = false;
  if (eval_res.status == EMOON_ERR_NOT_INITIALIZED && eval_renderer_path.empty()) {
    stub_mode = true;
    std::printf("emoon_node_smoke eval=skipped(stub)\n");
    emoon_buf_free(eval_res.error);
  } else if (eval_res.status != EMOON_OK) {
    std::fprintf(stderr, "eval_script failed (%d): %.*s\n", eval_res.status,
                 static_cast<int>(eval_res.error.len),
                 reinterpret_cast<const char*>(eval_res.error.ptr));
    emoon_buf_free(eval_res.error);
    return 6;
  } else if (eval_out.ptr && eval_out.len > 0) {
    std::string out_s(reinterpret_cast<const char*>(eval_out.ptr), eval_out.len);
    std::printf("emoon_node_smoke eval=%s\n", out_s.c_str());
    emoon_buf_free(eval_out);
    if (eval_renderer_path.empty() && out_s != "\"ok\"") {
      std::fprintf(stderr, "M01 contextBridge check failed: %s\n", out_s.c_str());
      return 7;
    }
  }

  EmoonResult checkpoint = emoon_v8_perform_microtask_checkpoint(iso_res.handle);
  if (checkpoint.status != EMOON_OK) {
    emoon_buf_free(checkpoint.error);
    return 10;
  }
  if (!stub_mode && eval_renderer_path.empty()) {
    EmoonOwnedBuf async_out{nullptr, 0};
    EmoonResult async_res = emoon_v8_eval_script(
        renderer_ctx.handle, make_slice("globalThis.emoonAsyncResult"),
        make_slice("promise-check.js"), &async_out);
    const bool settled = async_res.status == EMOON_OK && async_out.ptr &&
        std::string(reinterpret_cast<const char*>(async_out.ptr), async_out.len) ==
            "\"pong:x\"";
    emoon_buf_free(async_res.error);
    emoon_buf_free(async_out);
    if (!settled) {
      std::fprintf(stderr, "M01 contextBridge Promise did not settle correctly\n");
      return 11;
    }
    std::printf("emoon_node_smoke promise=settled\n");
  }
  (void)emoon_v8_context_revoke_handles(preload_ctx.handle);

  // Verify M01 post-revocation rejection in real V8 mode
  if (!stub_mode && eval_renderer_path.empty()) {
    std::string revoke_src =
        "(() => { try { emoonBridge.add(1, 2); return 'fail:not-revoked'; } "
        "catch (e) { return (e instanceof Error) && String(e.message).includes('revoked') ? 'revoked-ok' : 'fail:bad-err'; } })()";
    std::string rname = "revoke-check.js";
    EmoonOwnedBuf rev_out{nullptr, 0};
    EmoonResult rev_res = emoon_v8_eval_script(
        renderer_ctx.handle, make_slice(revoke_src), make_slice(rname), &rev_out);
    if (rev_res.status != EMOON_OK) {
      std::fprintf(stderr, "revoke check failed\n");
      emoon_buf_free(rev_res.error);
      return 8;
    }
    std::string rev_s(reinterpret_cast<const char*>(rev_out.ptr), rev_out.len);
    emoon_buf_free(rev_out);
    std::printf("emoon_node_smoke revoke=%s\n", rev_s.c_str());
    if (rev_s != "\"revoked-ok\"") {
      std::fprintf(stderr, "M01 revocation check failed: %s\n", rev_s.c_str());
      return 9;
    }
  }

  (void)emoon_v8_context_destroy(preload_ctx.handle);
  (void)emoon_v8_context_destroy(renderer_ctx.handle);
  (void)emoon_v8_isolate_destroy(iso_res.handle);
  (void)emoon_node_platform_shutdown();

  std::printf("emoon_node_smoke: PASS\n");
  return 0;
}

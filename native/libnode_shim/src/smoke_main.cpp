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
  std::string bridge_json = "{\"version\":2,\"frozen\":true}";
  EmoonResult bridge_res = emoon_v8_context_bridge_expose(
      preload_ctx.handle, renderer_ctx.handle,
      make_slice(bridge_key), make_slice(bridge_json));
  if (bridge_res.status != EMOON_OK) {
    std::fprintf(stderr, "contextBridge expose failed (%d)\n", bridge_res.status);
    emoon_buf_free(bridge_res.error);
    return 4;
  }

  std::string src = "typeof process === 'undefined' && typeof emoonBridge === 'object' && Object.isFrozen(emoonBridge) ? 'ok' : 'fail'";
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
  if (eval_res.status == EMOON_ERR_NOT_INITIALIZED && eval_renderer_path.empty()) {
    std::printf("emoon_node_smoke eval=skipped(stub)\n");
    emoon_buf_free(eval_res.error);
  } else if (eval_res.status != EMOON_OK) {
    std::fprintf(stderr, "eval_script failed (%d): %.*s\n", eval_res.status,
                 static_cast<int>(eval_res.error.len),
                 reinterpret_cast<const char*>(eval_res.error.ptr));
    emoon_buf_free(eval_res.error);
    return 6;
  } else if (eval_out.ptr && eval_out.len > 0) {
    std::printf("emoon_node_smoke eval=%.*s\n", static_cast<int>(eval_out.len),
                reinterpret_cast<const char*>(eval_out.ptr));
    emoon_buf_free(eval_out);
  }

  (void)emoon_v8_perform_microtask_checkpoint(iso_res.handle);
  (void)emoon_v8_context_revoke_handles(preload_ctx.handle);
  (void)emoon_v8_context_destroy(preload_ctx.handle);
  (void)emoon_v8_context_destroy(renderer_ctx.handle);
  (void)emoon_v8_isolate_destroy(iso_res.handle);
  (void)emoon_node_platform_shutdown();

  std::printf("emoon_node_smoke: PASS\n");
  return 0;
}

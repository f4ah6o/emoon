#include "emoon_node_shim.h"

#include <cstdio>
#include <cstring>
#include <string>

int main(int argc, char** argv) {
  if (emoon_should_run_as_node()) {
    return emoon_run_as_node_cli(argc, argv);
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

  (void)emoon_v8_perform_microtask_checkpoint(iso_res.handle);
  (void)emoon_v8_context_revoke_handles(preload_ctx.handle);
  (void)emoon_v8_context_destroy(preload_ctx.handle);
  (void)emoon_v8_context_destroy(renderer_ctx.handle);
  (void)emoon_v8_isolate_destroy(iso_res.handle);
  (void)emoon_node_platform_shutdown();

  std::printf("emoon_node_smoke: PASS\n");
  return 0;
}

#include "emoon_node_shim.h"
#include <assert.h>

EmoonResult __wrap_emoon_node_env_wait_dispatch_replies(
    EmoonNodeEnvHandle env, EmoonWindowDispatch dispatch,
    EmoonInvokeReplyDispatch reply, void* context) {
  assert(env == 42 && dispatch && reply);
  uint8_t data[] = {'a', 0, 'b'};
  assert(dispatch(context, (EmoonSlice){data, 1}) == -8);
  reply(context, 7, UINT64_MAX, 0x100000002ULL, 1, (EmoonSlice){data, 3});
  data[0] = 'z';
  reply(context, 8, 4, 5, 0, (EmoonSlice){0});
  assert(dispatch(context, (EmoonSlice){data, 1}) == -8);
  return (EmoonResult){.status = EMOON_ERR_INTERNAL};
}

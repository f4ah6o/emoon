#include "emoon_unpack.h"

#include <csignal>
#include <cstdio>

int main() {
  std::signal(SIGXFSZ, SIG_IGN);
  char root[EMOON_UNPACK_ROOT_CAPACITY] = {};
  const int result = emoon_unpack_self(root, sizeof(root));
  if (result == 1) {
    std::puts(root);
    return 0;
  }
  std::fprintf(stderr, "emoon_unpack_self=%d\n", result);
  return result == 0 ? 2 : 3;
}

#include <moonbit.h>
#include <string.h>
#include "../../native/packed/emoon_unpack.h"

moonbit_bytes_t emoon_distribution_root(void) {
  char path[EMOON_UNPACK_ROOT_CAPACITY] = {0};
  int result = emoon_unpack_self(path, sizeof path);
  if (!result) return moonbit_make_bytes(0, 0);
  if (result != 1 || path[0] != '/') return moonbit_make_bytes(1, 0);
  size_t length = strlen(path);
  moonbit_bytes_t root = moonbit_make_bytes(length, 0);
  memcpy(root, path, length);
  return root;
}

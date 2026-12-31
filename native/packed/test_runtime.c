#include "emoon_unpack.h"

#include <signal.h>
#include <stdio.h>
#include <string.h>

int main(int argc, char** argv) {
  signal(SIGXFSZ, SIG_IGN);
  if (argc == 3 && strcmp(argv[1], "--read-entry") == 0) {
    unsigned char buf[65536];
    size_t out_len = 0;
    int rc = emoon_packed_read_entry(argv[2], buf, sizeof(buf), &out_len);
    if (rc == 1) {
      if (out_len > 0 && fwrite(buf, 1, out_len, stdout) != out_len) {
        return 3;
      }
      return 0;
    }
    fprintf(stderr, "emoon_packed_read_entry=%d\n", rc);
    return rc == 0 ? 2 : 3;
  }

  char root[EMOON_UNPACK_ROOT_CAPACITY];
  root[0] = '\0';
  int result = emoon_unpack_self(root, sizeof(root));
  if (result == 1) {
    puts(root);
    return 0;
  }
  fprintf(stderr, "emoon_unpack_self=%d\n", result);
  return result == 0 ? 2 : 3;
}

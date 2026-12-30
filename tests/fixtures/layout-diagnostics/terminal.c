#define _POSIX_C_SOURCE 200809L
#include "../../../cmd/emoon/layout_diagnostics.h"
#include <stdlib.h>
#include <string.h>

int main(int argc, char **argv) {
  static char buffer[4096];
  static const unsigned char line[] =
      "emoon: ipc preload-settled window=1 document=25 request=448 js_id=420 channel=\"ipc:chain-report\" ok=true type=string";
  if (argc != 2 || setvbuf(stdout, buffer, _IOFBF, sizeof buffer)) abort();
  if (!strcmp(argv[1], "old")) {
    // Model MoonBit's old stdout println: fwrite with terminal LF, no
    // explicit flush. Keep the process alive after this write.
    if (fwrite(line, 1, sizeof line - 1, stdout) != sizeof line - 1 ||
        fputc('\n', stdout) == EOF) abort();
  } else if (!strcmp(argv[1], "flush")) {
    if (!emoon_write_diagnostic_line(stdout,line,sizeof line-1)) abort();
  } else abort();
  if (fputs("ready\n", stderr) == EOF || fflush(stderr)) abort();
  if (getchar() != 'q') abort();
  return 0;
}

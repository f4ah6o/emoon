#ifndef EMOON_LAYOUT_DIAGNOSTICS_H
#define EMOON_LAYOUT_DIAGNOSTICS_H
#include <stdio.h>
#include <stddef.h>

// MoonBit println writes UTF-8 in multiple ~1 KiB fwrite calls. Two
// renderer threads can therefore interleave a JSON record. Hold the same
// stdio lock over the complete line (and flush), including against other
// stdio users of this stream. This is a same-process stream guarantee.
static inline int emoon_write_diagnostic_line(FILE *stream,
    const unsigned char *data, size_t length) {
  flockfile(stream);
  int ok = fwrite(data, 1, length, stream) == length &&
      fputc('\n', stream) != EOF && fflush(stream) == 0;
  funlockfile(stream);
  return ok;
}
#endif

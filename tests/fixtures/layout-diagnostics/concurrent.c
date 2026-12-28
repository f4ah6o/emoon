#define _POSIX_C_SOURCE 200809L
#include "../../../cmd/emoon/layout_diagnostics.h"
#include <pthread.h>
#include <stdlib.h>
#include <string.h>

enum { WRITERS = 4, RECORDS = 60, PAYLOAD = 32768 };
static void *writer(void *arg) {
  const int index = *(int *)arg;
  char line[PAYLOAD + 128];
  for (int seq = 0; seq < RECORDS; seq++) {
    int n = snprintf(line, sizeof line, "emoon: layout [{\"writer\":%d,\"seq\":%d,\"text\":\"", index, seq);
    if (n < 0 || n > 100) abort();
    memset(line + n, 'a' + index, PAYLOAD);
    memcpy(line + n + PAYLOAD, "\"}]", 3);
    if (!emoon_write_diagnostic_line(stdout, (unsigned char *)line, n + PAYLOAD + 3)) abort();
  }
  return NULL;
}
int main(void) {
  pthread_t threads[WRITERS];
  int indexes[WRITERS];
  for (int i = 0; i < WRITERS; i++) {
    indexes[i] = i;
    if (pthread_create(&threads[i], NULL, writer, indexes + i)) abort();
  }
  for (int i = 0; i < WRITERS; i++)
    if (pthread_join(threads[i], NULL)) abort();
}

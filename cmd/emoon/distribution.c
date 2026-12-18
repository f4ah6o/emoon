#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <moonbit.h>
#include <fcntl.h>
#include <limits.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <unistd.h>
#include <string.h>
#if defined(__APPLE__)
#include <mach-o/dyld.h>
#endif
#include "../../native/packed/emoon_unpack.h"

// The directory is supplied by the host. Resolve each relative component
// against an open directory, never following an untrusted symbolic link.
moonbit_bytes_t emoon_read_icon(moonbit_bytes_t root, moonbit_bytes_t path) {
  char name[1024];
  size_t n = Moonbit_array_length(path);
  if (!n || n >= sizeof name || memchr(path, 0, n)) return moonbit_make_bytes(0, 0);
  memcpy(name, path, n);
  name[n] = 0;
  int fd = open((const char *)root, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
  for (char *part = name; fd >= 0;) {
    char *slash = strchr(part, '/');
    if (slash) *slash = 0;
    int next = -1;
    if (*part && strcmp(part, "..") && strcmp(part, ".")) {
      next = openat(fd, part, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK |
                    (slash ? O_DIRECTORY : 0));
    }
    close(fd);
    fd = next;
    if (!slash) break;
    part = slash + 1;
  }
  if (fd < 0) return moonbit_make_bytes(0, 0);
  struct stat st;
  char bytes[32769];
  size_t used = 0;
  if (!fstat(fd, &st) && S_ISREG(st.st_mode) && st.st_size > 0 &&
      (size_t)st.st_size < sizeof bytes) {
    while (used < sizeof bytes) {
      ssize_t got = read(fd, bytes + used, sizeof bytes - used);
      if (got < 0) { used = 0; break; }
      if (!got) break;
      used += got;
    }
  }
  close(fd);
  if (used == sizeof bytes) used = 0;
  moonbit_bytes_t result = moonbit_make_bytes(used, 0);
  memcpy(result, bytes, used);
  return result;
}

moonbit_bytes_t emoon_distribution_root(void) {
#if defined(__APPLE__)
  // Darwin starts with --app-dir. The Linux ELF self-extractor is not linked.
  return moonbit_make_bytes(0, 0);
#else
  char path[EMOON_UNPACK_ROOT_CAPACITY] = {0};
  int result = emoon_unpack_self(path, sizeof path);
  if (!result) return moonbit_make_bytes(0, 0);
  if (result != 1 || path[0] != '/') return moonbit_make_bytes(1, 0);
  size_t length = strlen(path);
  moonbit_bytes_t root = moonbit_make_bytes(length, 0);
  memcpy(root, path, length);
  return root;
#endif
}

// Return the canonical path of the running executable. On Darwin
// _NSGetExecutablePath can yield a relative, non-canonical, or symlinked path;
// realpath resolves it before the extractor opens the final component with
// O_NOFOLLOW. Any failure returns empty bytes so the caller fails closed
// instead of treating an unresolved executable as a bare carrier.
moonbit_bytes_t emoon_executable_real_path(void) {
  char *resolved = NULL;
#if defined(__APPLE__)
  uint32_t capacity = (uint32_t)PATH_MAX;
  char *raw = (char *)malloc((size_t)capacity);
  if (raw == NULL) return moonbit_make_bytes(0, 0);
  if (_NSGetExecutablePath(raw, &capacity) != 0) {
    char *grown = (char *)realloc(raw, (size_t)capacity);
    if (grown == NULL) {
      free(raw);
      return moonbit_make_bytes(0, 0);
    }
    raw = grown;
    if (_NSGetExecutablePath(raw, &capacity) != 0) {
      free(raw);
      return moonbit_make_bytes(0, 0);
    }
  }
  resolved = realpath(raw, NULL);
  free(raw);
#elif defined(__linux__)
  char raw[PATH_MAX];
  ssize_t length = readlink("/proc/self/exe", raw, sizeof(raw) - 1u);
  if (length > 0) {
    raw[length] = '\0';
    resolved = realpath(raw, NULL);
  }
#else
  (void)resolved;
#endif
  if (resolved == NULL) return moonbit_make_bytes(0, 0);
  size_t length = strlen(resolved);
  if (length > (size_t)INT32_MAX) {
    free(resolved);
    return moonbit_make_bytes(0, 0);
  }
  moonbit_bytes_t result = moonbit_make_bytes((int32_t)length, 0);
  if (length > 0) memcpy(result, resolved, length);
  free(resolved);
  return result;
}

#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <moonbit.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#if defined(__APPLE__)
#include <CommonCrypto/CommonDigest.h>
#include <limits.h>
#include <mach-o/dyld.h>

// Single-binary macOS runtime links gpui.mbt's native Objective-C backend
// directly into the main Mach-O executable. Point GPUI_MACOS_LIBRARY at the
// running executable when unset so gpui's loader dlopen()s our own image.
__attribute__((constructor)) static void emoon_init_macos_gpui_self(void) {
  const char *existing = getenv("GPUI_MACOS_LIBRARY");
  if (existing && existing[0] != '\0') return;
  char path[PATH_MAX];
  uint32_t size = (uint32_t)sizeof(path);
  if (_NSGetExecutablePath(path, &size) == 0 && path[0] != '\0') {
    setenv("GPUI_MACOS_LIBRARY", path, 1);
  }
}
#else
#include <openssl/evp.h>
#endif
#include "../../native/packed/emoon_unpack.h"
#include "layout_diagnostics.h"
#include "test_driver_fd.h"

int emoon_test_driver_fd_valid(void) {
  return emoon_prepare_test_channel(3);
}

void emoon_write_layout_line(moonbit_bytes_t line) {
  if (!emoon_write_diagnostic_line(stdout, line, Moonbit_array_length(line))) {
    fputs("emoon: layout diagnostic write failed\n", stderr);
  }
}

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
  if (!fstat(fd, &st) && S_ISREG(st.st_mode) && st.st_size > 0 && st.st_size < sizeof bytes) {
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

// Read the authenticated packed child-runtime policy directly from /proc/self/exe.
// Returns:
// - empty bytes: bare runtime or packed archive without resources/emoon-child-runtime.json (A/C)
// - single NUL byte: corrupt/unreadable packed container or policy entry (fail-closed)
// - non-empty JSON bytes: authenticated packed policy embedded in /proc/self/exe (B/D)
moonbit_bytes_t emoon_packed_child_runtime_config(void) {
#if defined(__APPLE__)
  return moonbit_make_bytes(0, 0);
#else
  unsigned char buf[65536];
  size_t out_len = 0;
  int rc = emoon_packed_read_entry(
      "resources/emoon-child-runtime.json", buf, sizeof buf, &out_len);
  if (rc == 0) return moonbit_make_bytes(0, 0);
  if (rc != 1 || out_len == 0) return moonbit_make_bytes(1, 0);
  moonbit_bytes_t result = moonbit_make_bytes(out_len, 0);
  memcpy(result, buf, out_len);
  return result;
#endif
}

// Compute lowercase hex SHA-256 of a regular executable file (refusing symlinks).
// Returns 64 ASCII hex bytes on success, or empty bytes on any error.
moonbit_bytes_t emoon_sha256_executable(moonbit_bytes_t path) {
  size_t n = Moonbit_array_length(path);
  if (n == 0 || n >= 4096 || memchr(path, 0, n) != NULL) {
    return moonbit_make_bytes(0, 0);
  }
  char cpath[4096];
  memcpy(cpath, path, n);
  cpath[n] = '\0';
  int fd = open(cpath, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
  if (fd < 0) return moonbit_make_bytes(0, 0);
  struct stat st;
  if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || (st.st_mode & 0111) == 0) {
    close(fd);
    return moonbit_make_bytes(0, 0);
  }
  unsigned char digest[32];
  unsigned char buf[65536];
  int ok = 1;
#if defined(__APPLE__)
  CC_SHA256_CTX ctx;
  CC_SHA256_Init(&ctx);
  for (;;) {
    ssize_t got = read(fd, buf, sizeof buf);
    if (got < 0) {
      if (errno == EINTR) continue;
      ok = 0;
      break;
    }
    if (got == 0) break;
    CC_SHA256_Update(&ctx, buf, (CC_LONG)got);
  }
  if (ok) CC_SHA256_Final(digest, &ctx);
#else
  EVP_MD_CTX *ctx = EVP_MD_CTX_new();
  if (!ctx || EVP_DigestInit_ex(ctx, EVP_sha256(), NULL) != 1) {
    ok = 0;
  }
  while (ok) {
    ssize_t got = read(fd, buf, sizeof buf);
    if (got < 0) {
      if (errno == EINTR) continue;
      ok = 0;
      break;
    }
    if (got == 0) break;
    if (EVP_DigestUpdate(ctx, buf, (size_t)got) != 1) {
      ok = 0;
      break;
    }
  }
  unsigned int dlen = 0;
  if (ok && (EVP_DigestFinal_ex(ctx, digest, &dlen) != 1 || dlen != 32)) {
    ok = 0;
  }
  if (ctx) EVP_MD_CTX_free(ctx);
#endif
  close(fd);
  if (!ok) return moonbit_make_bytes(0, 0);
  static const char hex[] = "0123456789abcdef";
  moonbit_bytes_t out = moonbit_make_bytes(64, 0);
  for (int i = 0; i < 32; ++i) {
    out[i * 2] = (uint8_t)hex[(digest[i] >> 4) & 0xF];
    out[i * 2 + 1] = (uint8_t)hex[digest[i] & 0xF];
  }
  return out;
}

// Replace the current process image via execv, preserving empty-string args and
// inherited IPC file descriptors. Only returns on failure (with exit code 127).
int32_t emoon_execv_handoff(
    moonbit_bytes_t helper_path,
    moonbit_bytes_t packed_argv,
    int32_t packed_len,
    int32_t argc) {
  size_t hlen = Moonbit_array_length(helper_path);
  if (hlen == 0 || hlen >= 4096 || memchr(helper_path, 0, hlen) != NULL ||
      argc <= 0 || packed_len <= 0) {
    fprintf(stderr, "emoon: child runtime handoff failed (fail-closed): invalid exec arguments\n");
    return 127;
  }
  char helper[4096];
  memcpy(helper, helper_path, hlen);
  helper[hlen] = '\0';

  char *copy = (char *)malloc((size_t)packed_len + 1);
  if (!copy) return 127;
  memcpy(copy, packed_argv, (size_t)packed_len);
  copy[packed_len] = '\0';

  char **argv = (char **)calloc((size_t)argc + 1, sizeof(char *));
  if (!argv) {
    free(copy);
    return 127;
  }
  int32_t idx = 0;
  char *cur = copy;
  char *end = copy + packed_len;
  while (idx < argc && cur <= end) {
    argv[idx++] = cur;
    char *nul = (char *)memchr(cur, '\0', (size_t)(end - cur));
    if (!nul) break;
    cur = nul + 1;
  }
  argv[idx] = NULL;

  execv(helper, argv);
  fprintf(stderr, "emoon: child runtime execv failed (fail-closed) for %s: %s\n",
          helper, strerror(errno));
  free(argv);
  free(copy);
  return 127;
}

// Set an environment variable only if not already set (overwrite = 0).
void emoon_setenv_if_unset(moonbit_bytes_t name, moonbit_bytes_t value) {
  size_t nlen = Moonbit_array_length(name);
  size_t vlen = Moonbit_array_length(value);
  if (nlen == 0 || nlen >= 256 || vlen >= 4096 ||
      memchr(name, 0, nlen) != NULL || memchr(value, 0, vlen) != NULL) {
    return;
  }
  char nbuf[256];
  char vbuf[4096];
  memcpy(nbuf, name, nlen);
  nbuf[nlen] = '\0';
  memcpy(vbuf, value, vlen);
  vbuf[vlen] = '\0';
  setenv(nbuf, vbuf, 0);
}

static size_t emoon_json_escape_copy(
    char *dst, size_t dst_cap, const unsigned char *src, size_t src_len) {
  size_t out = 0;
  if (dst_cap == 0) return 0;
  for (size_t i = 0; i < src_len; ++i) {
    unsigned char ch = src[i];
    const char *esc = NULL;
    char hex_buf[7];
    if (ch == '"') esc = "\\\"";
    else if (ch == '\\') esc = "\\\\";
    else if (ch == '\n') esc = "\\n";
    else if (ch == '\r') esc = "\\r";
    else if (ch == '\t') esc = "\\t";
    else if (ch < 0x20) {
      snprintf(hex_buf, sizeof(hex_buf), "\\u%04x", (unsigned int)ch);
      esc = hex_buf;
    }
    if (esc != NULL) {
      size_t elen = strlen(esc);
      if (out + elen >= dst_cap) break;
      memcpy(dst + out, esc, elen);
      out += elen;
    } else {
      if (out + 1 >= dst_cap) break;
      dst[out++] = (char)ch;
    }
  }
  dst[out] = '\0';
  return out;
}

// Opt-in monotonic JSONL performance trace event. Zero-cost when EMOON_PERF_TRACE is unset.
void emoon_perf_trace_event(moonbit_bytes_t phase, moonbit_bytes_t detail) {
  const char *target = getenv("EMOON_PERF_TRACE");
  if (!target || target[0] == '\0') return;
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  double ts_ms = (double)ts.tv_sec * 1000.0 + (double)ts.tv_nsec / 1000000.0;
  size_t plen = Moonbit_array_length(phase);
  size_t dlen = Moonbit_array_length(detail);
  char pbuf[256];
  char dbuf[512];
  emoon_json_escape_copy(pbuf, sizeof(pbuf), (const unsigned char *)phase, plen);
  emoon_json_escape_copy(dbuf, sizeof(dbuf), (const unsigned char *)detail, dlen);
  char line[1024];
  int n = snprintf(line, sizeof(line),
                   "{\"pid\":%ld,\"ts_ms\":%.3f,\"phase\":\"%s\",\"detail\":\"%s\"}\n",
                   (long)getpid(), ts_ms, pbuf, dbuf);
  if (n <= 0 || n >= (int)sizeof(line)) return;
  size_t len = (size_t)n;
  if (strcmp(target, "stderr") == 0) {
    (void)write(STDERR_FILENO, line, len);
    return;
  }
  int fd = open(target, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0600);
  if (fd >= 0) {
    (void)write(fd, line, len);
    close(fd);
  }
}

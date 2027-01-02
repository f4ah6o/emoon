#ifdef __APPLE__
#define _DARWIN_C_SOURCE 1
#else
#define _XOPEN_SOURCE 700
#endif
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <netdb.h>
#include <netinet/in.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#ifdef __APPLE__
#include <crt_externs.h>
#else
extern char** environ;
#endif
#include "moonbit.h"

/*
 * Pure C11 POSIX host FFI helpers for emoon (no libnode, no V8, no C++ runtime).
 */

/*
 * Non-blocking self-pipe used to wake a POSIX poll() wait as soon as any
 * background HTTP worker finishes. It lives here (rather than in
 * http_helpers.c) so that this file has no link-time dependency on OpenSSL
 * symbols: host_ffi test executables link without -lssl/-lcrypto.
 */
static int g_http_wake_pipe[2] = {-1, -1};

void emoon_ffi_http_wake_init(void) {
  if (g_http_wake_pipe[0] >= 0 && g_http_wake_pipe[1] >= 0) return;
  int fds[2];
  if (pipe(fds) != 0) return;
  for (int i = 0; i < 2; i++) {
    int fl = fcntl(fds[i], F_GETFL, 0);
    if (fl >= 0) (void)fcntl(fds[i], F_SETFL, fl | O_NONBLOCK);
    int fdfl = fcntl(fds[i], F_GETFD, 0);
    if (fdfl >= 0) (void)fcntl(fds[i], F_SETFD, fdfl | FD_CLOEXEC);
  }
  g_http_wake_pipe[0] = fds[0];
  g_http_wake_pipe[1] = fds[1];
}

void emoon_ffi_http_wake_signal(void) {
  int wfd = g_http_wake_pipe[1];
  if (wfd < 0) return;
  char byte = 1;
  ssize_t ignored = write(wfd, &byte, 1);
  (void)ignored;
}

/* Read end of the HTTP completion wake pipe (-1 when unavailable). */
int emoon_ffi_http_wake_fd(void) {
  emoon_ffi_http_wake_init();
  return g_http_wake_pipe[0];
}

/* Drain all pending wake bytes so the next poll() blocks until new work. */
void emoon_ffi_http_wake_drain(void) {
  int rfd = g_http_wake_pipe[0];
  if (rfd < 0) return;
  char buf[64];
  for (;;) {
    ssize_t n = read(rfd, buf, sizeof(buf));
    if (n > 0) continue;
    break;
  }
}

static uint64_t monotonic_ms(void) {
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) return 0;
  return (uint64_t)ts.tv_sec * 1000ULL + (uint64_t)(ts.tv_nsec / 1000000L);
}

void emoon_ffi_sleep_ms(int32_t ms) {
  if (ms <= 0) return;
  struct timespec ts;
  ts.tv_sec = ms / 1000;
  ts.tv_nsec = (long)(ms % 1000) * 1000000L;
  nanosleep(&ts, NULL);
}

uint64_t emoon_ffi_now_ms(void) {
  return monotonic_ms();
}

moonbit_bytes_t emoon_ffi_random_hex_16(void) {
  uint8_t raw[16];
  FILE* f = fopen("/dev/urandom", "rb");
  if (!f) return moonbit_make_bytes(0, 0);
  size_t got = fread(raw, 1, sizeof(raw), f);
  fclose(f);
  if (got != sizeof(raw)) return moonbit_make_bytes(0, 0);
  static const char hex[] = "0123456789abcdef";
  moonbit_bytes_t out = moonbit_make_bytes(32, 0);
  for (size_t i = 0; i < sizeof(raw); i++) {
    out[i * 2] = (uint8_t)hex[(raw[i] >> 4) & 0x0f];
    out[i * 2 + 1] = (uint8_t)hex[raw[i] & 0x0f];
  }
  return out;
}

moonbit_bytes_t emoon_ffi_real_path(moonbit_bytes_t path, int32_t len) {
  if (path == NULL || len <= 0) return moonbit_make_bytes(0, 0);
  char* copy = (char*)malloc((size_t)len + 1);
  if (!copy) return moonbit_make_bytes(0, 0);
  memcpy(copy, path, (size_t)len);
  copy[len] = '\0';
  char resolved[PATH_MAX > 4096 ? PATH_MAX : 4096];
  const char* ok = realpath(copy, resolved);
  free(copy);
  if (!ok) return moonbit_make_bytes(0, 0);
  size_t n = strlen(resolved);
  if (n > (size_t)INT32_MAX) return moonbit_make_bytes(0, 0);
  moonbit_bytes_t out = moonbit_make_bytes((int32_t)n, 0);
  if (n > 0) memcpy(out, resolved, n);
  return out;
}

int32_t emoon_ffi_should_run_as_node(void) {
  const char* v = getenv("ELECTRON_RUN_AS_NODE");
  return (v != NULL && strcmp(v, "1") == 0) ? 1 : 0;
}

moonbit_bytes_t emoon_ffi_platform_name(void) {
#ifdef __APPLE__
  static const char p[] = "darwin";
#else
  static const char p[] = "linux";
#endif
  size_t n = sizeof(p) - 1;
  moonbit_bytes_t out = moonbit_make_bytes((int32_t)n, 0);
  memcpy(out, p, n);
  return out;
}

moonbit_bytes_t emoon_ffi_arch_name(void) {
#if defined(__aarch64__) || defined(__arm64__)
  static const char a[] = "arm64";
#elif defined(__x86_64__) || defined(_M_X64)
  static const char a[] = "x64";
#else
  static const char a[] = "unknown";
#endif
  size_t n = sizeof(a) - 1;
  moonbit_bytes_t out = moonbit_make_bytes((int32_t)n, 0);
  memcpy(out, a, n);
  return out;
}

void emoon_ffi_stdout_write(moonbit_bytes_t data, int32_t len) {
  if (data != NULL && len > 0) {
    (void)fwrite(data, 1, (size_t)len, stdout);
    fflush(stdout);
  }
}

void emoon_ffi_stderr_write(moonbit_bytes_t data, int32_t len) {
  if (data != NULL && len > 0) {
    (void)fwrite(data, 1, (size_t)len, stderr);
    fflush(stderr);
  }
}

moonbit_bytes_t emoon_ffi_random_bytes_hex(int32_t count) {
  if (count <= 0) return moonbit_make_bytes(0, 0);
  if (count > 65536) count = 65536;
  uint8_t* raw = (uint8_t*)malloc((size_t)count);
  if (!raw) return moonbit_make_bytes(0, 0);
  FILE* f = fopen("/dev/urandom", "rb");
  if (!f) {
    free(raw);
    return moonbit_make_bytes(0, 0);
  }
  size_t got = fread(raw, 1, (size_t)count, f);
  fclose(f);
  if (got != (size_t)count) {
    free(raw);
    return moonbit_make_bytes(0, 0);
  }
  static const char hex[] = "0123456789abcdef";
  moonbit_bytes_t out = moonbit_make_bytes(count * 2, 0);
  for (int32_t i = 0; i < count; i++) {
    out[i * 2] = (uint8_t)hex[(raw[i] >> 4) & 0x0f];
    out[i * 2 + 1] = (uint8_t)hex[raw[i] & 0x0f];
  }
  free(raw);
  return out;
}

/* Pure C11 FIPS 180-4 SHA-256 (zero external library dependency). */
static uint32_t rotr32(uint32_t x, uint32_t n) {
  return (x >> n) | (x << (32 - n));
}

static void sha256_transform(uint32_t state[8], const uint8_t block[64]) {
  static const uint32_t k[64] = {
    0x428a2f98u, 0x71374491u, 0xb5c0fbcfu, 0xe9b5dba5u,
    0x3956c25bu, 0x59f111f1u, 0x923f82a4u, 0xab1c5ed5u,
    0xd807aa98u, 0x12835b01u, 0x243185beu, 0x550c7dc3u,
    0x72be5d74u, 0x80deb1feu, 0x9bdc06a7u, 0xc19bf174u,
    0xe49b69c1u, 0xefbe4786u, 0x0fc19dc6u, 0x240ca1ccu,
    0x2de92c6fu, 0x4a7484aau, 0x5cb0a9dcu, 0x76f988dau,
    0x983e5152u, 0xa831c66du, 0xb00327c8u, 0xbf597fc7u,
    0xc6e00bf3u, 0xd5a79147u, 0x06ca6351u, 0x14292967u,
    0x27b70a85u, 0x2e1b2138u, 0x4d2c6dfcu, 0x53380d13u,
    0x650a7354u, 0x766a0abbu, 0x81c2c92eu, 0x92722c85u,
    0xa2bfe8a1u, 0xa81a664bu, 0xc24b8b70u, 0xc76c51a3u,
    0xd192e819u, 0xd6990624u, 0xf40e3585u, 0x106aa070u,
    0x19a4c116u, 0x1e376c08u, 0x2748774cu, 0x34b0bcb5u,
    0x391c0cb3u, 0x4ed8aa4au, 0x5b9cca4fu, 0x682e6ff3u,
    0x748f82eeu, 0x78a5636fu, 0x84c87814u, 0x8cc70208u,
    0x90befffau, 0xa4506cebu, 0xbef9a3f7u, 0xc67178f2u
  };
  uint32_t w[64];
  for (int i = 0; i < 16; i++) {
    w[i] = ((uint32_t)block[i * 4] << 24) |
           ((uint32_t)block[i * 4 + 1] << 16) |
           ((uint32_t)block[i * 4 + 2] << 8) |
           ((uint32_t)block[i * 4 + 3]);
  }
  for (int i = 16; i < 64; i++) {
    uint32_t s0 = rotr32(w[i - 15], 7) ^ rotr32(w[i - 15], 18) ^ (w[i - 15] >> 3);
    uint32_t s1 = rotr32(w[i - 2], 17) ^ rotr32(w[i - 2], 19) ^ (w[i - 2] >> 10);
    w[i] = w[i - 16] + s0 + w[i - 7] + s1;
  }
  uint32_t a = state[0], b = state[1], c = state[2], d = state[3];
  uint32_t e = state[4], f = state[5], g = state[6], h = state[7];
  for (int i = 0; i < 64; i++) {
    uint32_t S1 = rotr32(e, 6) ^ rotr32(e, 11) ^ rotr32(e, 25);
    uint32_t ch = (e & f) ^ ((~e) & g);
    uint32_t temp1 = h + S1 + ch + k[i] + w[i];
    uint32_t S0 = rotr32(a, 2) ^ rotr32(a, 13) ^ rotr32(a, 22);
    uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
    uint32_t temp2 = S0 + maj;
    h = g; g = f; f = e; e = d + temp1;
    d = c; c = b; b = a; a = temp1 + temp2;
  }
  state[0] += a; state[1] += b; state[2] += c; state[3] += d;
  state[4] += e; state[5] += f; state[6] += g; state[7] += h;
}

moonbit_bytes_t emoon_ffi_sha256_hex(moonbit_bytes_t data, int32_t len) {
  uint32_t state[8] = {
    0x6a09e667u, 0xbb67ae85u, 0x3c6ef372u, 0xa54ff53au,
    0x510e527fu, 0x9b05688cu, 0x1f83d9abu, 0x5be0cd19u
  };
  size_t total = (data != NULL && len > 0) ? (size_t)len : 0;
  size_t pos = 0;
  while (pos + 64 <= total) {
    sha256_transform(state, (const uint8_t*)data + pos);
    pos += 64;
  }
  uint8_t tail[128];
  memset(tail, 0, sizeof(tail));
  size_t rem = total - pos;
  if (rem > 0) memcpy(tail, (const uint8_t*)data + pos, rem);
  tail[rem] = 0x80;
  size_t pad_len = (rem < 56) ? 64 : 128;
  uint64_t bit_len = (uint64_t)total * 8ULL;
  for (int i = 0; i < 8; i++) {
    tail[pad_len - 1 - i] = (uint8_t)(bit_len >> (i * 8));
  }
  sha256_transform(state, tail);
  if (pad_len == 128) sha256_transform(state, tail + 64);

  static const char hex[] = "0123456789abcdef";
  moonbit_bytes_t out = moonbit_make_bytes(64, 0);
  for (int i = 0; i < 8; i++) {
    for (int j = 0; j < 4; j++) {
      uint8_t byte = (uint8_t)(state[i] >> ((3 - j) * 8));
      out[(i * 4 + j) * 2] = (uint8_t)hex[(byte >> 4) & 0x0f];
      out[(i * 4 + j) * 2 + 1] = (uint8_t)hex[byte & 0x0f];
    }
  }
  return out;
}

static char* copy_cstr(moonbit_bytes_t b, int32_t len) {
  if (b == NULL || len < 0) return NULL;
  char* s = (char*)malloc((size_t)len + 1);
  if (!s) return NULL;
  if (len > 0) memcpy(s, b, (size_t)len);
  s[len] = '\0';
  return s;
}

int32_t emoon_ffi_mkdir_p(moonbit_bytes_t path, int32_t len) {
  if (path == NULL || len <= 0) return -1;
  char* s = copy_cstr(path, len);
  if (!s) return -1;
  for (char* p = s + 1; *p; p++) {
    if (*p == '/') {
      *p = '\0';
      if (mkdir(s, 0755) != 0 && errno != EEXIST) {
        free(s);
        return -1;
      }
      *p = '/';
    }
  }
  int rc = 0;
  if (mkdir(s, 0755) != 0) {
    struct stat st;
    if (!(errno == EEXIST && stat(s, &st) == 0 && S_ISDIR(st.st_mode))) {
      rc = -1;
    }
  }
  free(s);
  return rc;
}

int32_t emoon_ffi_chmod_path(moonbit_bytes_t path, int32_t len, int32_t mode) {
  if (path == NULL || len <= 0) return -1;
  char* s = copy_cstr(path, len);
  if (!s) return -1;
  int rc = chmod(s, (mode_t)mode);
  free(s);
  return rc == 0 ? 0 : -1;
}

int32_t emoon_ffi_write_file_mode(
    moonbit_bytes_t path, int32_t path_len,
    moonbit_bytes_t data, int32_t data_len,
    int32_t mode) {
  if (path == NULL || path_len <= 0) return -1;
  char* s = copy_cstr(path, path_len);
  if (!s) return -1;
  int fd = open(s, O_WRONLY | O_CREAT | O_TRUNC, (mode_t)mode);
  free(s);
  if (fd < 0) return -1;
  int32_t off = 0;
  while (off < data_len) {
    ssize_t n = write(fd, data + off, (size_t)(data_len - off));
    if (n < 0) {
      if (errno == EINTR) continue;
      close(fd);
      return -1;
    }
    off += (int32_t)n;
  }
  return close(fd) == 0 ? 0 : -1;
}

int32_t emoon_ffi_mkdir_mode(moonbit_bytes_t path, int32_t len, int32_t mode) {
  if (path == NULL || len <= 0) return -1;
  char* s = copy_cstr(path, len);
  if (!s) return -1;
  size_t slen = strlen(s);
  while (slen > 1 && s[slen - 1] == '/') s[--slen] = '\0';
  for (char* p = s + 1; *p; p++) {
    if (*p == '/') {
      *p = '\0';
      if (mkdir(s, (mode_t)mode) != 0 && errno != EEXIST) { free(s); return -1; }
      *p = '/';
    }
  }
  int rc = 0;
  if (mkdir(s, (mode_t)mode) != 0) {
    struct stat st;
    if (!(errno == EEXIST && stat(s, &st) == 0 && S_ISDIR(st.st_mode))) rc = -1;
  }
  free(s);
  return rc;
}

int32_t emoon_ffi_unlink_path(moonbit_bytes_t path, int32_t len) {
  if (path == NULL || len <= 0) return -1;
  char* s = copy_cstr(path, len);
  if (!s) return -1;
  int rc = unlink(s);
  if (rc != 0 && (errno == EISDIR || errno == EPERM)) {
    rc = rmdir(s);
  }
  free(s);
  return rc == 0 ? 0 : -1;
}

int32_t emoon_ffi_rename_path(
    moonbit_bytes_t old_path, int32_t old_len,
    moonbit_bytes_t new_path, int32_t new_len) {
  if (old_path == NULL || old_len <= 0 || new_path == NULL || new_len <= 0) {
    return -1;
  }
  char* a = copy_cstr(old_path, old_len);
  char* b = copy_cstr(new_path, new_len);
  if (!a || !b) {
    free(a);
    free(b);
    return -1;
  }
  int rc = rename(a, b);
  free(a);
  free(b);
  return rc == 0 ? 0 : -1;
}

moonbit_bytes_t emoon_ffi_stat_json(
    moonbit_bytes_t path, int32_t len, int32_t follow_symlinks) {
  if (path == NULL || len <= 0) {
    static const char nf[] = "{\"ok\":false}";
    moonbit_bytes_t out = moonbit_make_bytes((int32_t)(sizeof(nf) - 1), 0);
    memcpy(out, nf, sizeof(nf) - 1);
    return out;
  }
  char* s = copy_cstr(path, len);
  if (!s) return moonbit_make_bytes(0, 0);
  struct stat st;
  int rc = follow_symlinks ? stat(s, &st) : lstat(s, &st);
  free(s);
  char buf[256];
  int n;
  if (rc != 0) {
    n = snprintf(buf, sizeof(buf), "{\"ok\":false}");
  } else {
#ifdef __APPLE__
    double mtime_ms = (double)st.st_mtimespec.tv_sec * 1000.0 +
                      (double)st.st_mtimespec.tv_nsec / 1e6;
#else
    double mtime_ms = (double)st.st_mtim.tv_sec * 1000.0 +
                      (double)st.st_mtim.tv_nsec / 1e6;
#endif
    n = snprintf(
        buf, sizeof(buf),
        "{\"ok\":true,\"size\":%lld,\"mtimeMs\":%.3f,\"mode\":%u,\"dev\":%llu,\"ino\":%llu,"
        "\"isFile\":%s,\"isDirectory\":%s,\"isSymbolicLink\":%s}",
        (long long)st.st_size,
        mtime_ms,
        (unsigned int)st.st_mode,
        (unsigned long long)st.st_dev,
        (unsigned long long)st.st_ino,
        S_ISREG(st.st_mode) ? "true" : "false",
        S_ISDIR(st.st_mode) ? "true" : "false",
        S_ISLNK(st.st_mode) ? "true" : "false");
  }
  if (n < 0 || (size_t)n >= sizeof(buf)) return moonbit_make_bytes(0, 0);
  moonbit_bytes_t out = moonbit_make_bytes(n, 0);
  memcpy(out, buf, (size_t)n);
  return out;
}

moonbit_bytes_t emoon_ffi_path_kind(moonbit_bytes_t path, int32_t len) {
  char kind = '0';
  if (path != NULL && len > 0) {
    char* s = copy_cstr(path, len);
    if (s) {
      struct stat st;
      if (stat(s, &st) == 0) {
        kind = S_ISDIR(st.st_mode) ? 'd' : 'f';
      }
      free(s);
    }
  }
  moonbit_bytes_t out = moonbit_make_bytes(1, 0);
  out[0] = (unsigned char)kind;
  return out;
}

typedef struct {
  char* data;
  size_t len;
  size_t cap;
} DynBuf;

static int db_reserve(DynBuf* b, size_t extra) {
  if (b->len + extra <= b->cap) return 1;
  size_t ncap = b->cap ? b->cap * 2 : 256;
  while (ncap < b->len + extra) ncap *= 2;
  char* nd = (char*)realloc(b->data, ncap);
  if (!nd) return 0;
  b->data = nd;
  b->cap = ncap;
  return 1;
}

static int db_append(DynBuf* b, const char* s, size_t n) {
  if (!db_reserve(b, n)) return 0;
  memcpy(b->data + b->len, s, n);
  b->len += n;
  return 1;
}

static int db_append_cstr(DynBuf* b, const char* s) {
  return db_append(b, s, strlen(s));
}

static int db_append_json_str(DynBuf* b, const char* s, size_t n) {
  if (!db_append(b, "\"", 1)) return 0;
  for (size_t i = 0; i < n; i++) {
    unsigned char c = (unsigned char)s[i];
    if (c == '"') { if (!db_append(b, "\\\"", 2)) return 0; }
    else if (c == '\\') { if (!db_append(b, "\\\\", 2)) return 0; }
    else if (c == '\n') { if (!db_append(b, "\\n", 2)) return 0; }
    else if (c == '\r') { if (!db_append(b, "\\r", 2)) return 0; }
    else if (c == '\t') { if (!db_append(b, "\\t", 2)) return 0; }
    else if (c < 0x20) {
      char esc[7];
      snprintf(esc, sizeof(esc), "\\u%04x", c);
      if (!db_append(b, esc, 6)) return 0;
    } else {
      if (!db_append(b, (const char*)&c, 1)) return 0;
    }
  }
  return db_append(b, "\"", 1);
}

static int db_append_base64(DynBuf* b, const uint8_t* data, size_t n) {
  static const char tbl[] =
      "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
  size_t out_len = ((n + 2) / 3) * 4;
  if (!db_reserve(b, out_len)) return 0;
  size_t i = 0;
  while (i < n) {
    uint32_t a = data[i++];
    uint32_t has_b = i < n;
    uint32_t bb = has_b ? data[i++] : 0;
    uint32_t has_c = i < n;
    uint32_t cc = has_c ? data[i++] : 0;
    uint32_t v = (a << 16) | (bb << 8) | cc;
    b->data[b->len++] = tbl[(v >> 18) & 63];
    b->data[b->len++] = tbl[(v >> 12) & 63];
    b->data[b->len++] = has_b ? tbl[(v >> 6) & 63] : '=';
    b->data[b->len++] = has_c ? tbl[v & 63] : '=';
  }
  return 1;
}

moonbit_bytes_t emoon_ffi_env_json(void) {
#ifdef __APPLE__
  char** envp = *_NSGetEnviron();
#else
  char** envp = environ;
#endif
  DynBuf b = {NULL, 0, 0};
  if (!db_append_cstr(&b, "{")) return moonbit_make_bytes(0, 0);
  int first = 1;
  if (envp) {
    for (char** p = envp; *p != NULL; p++) {
      const char* eq = strchr(*p, '=');
      if (!eq || eq == *p) continue;
      if (!first) db_append(&b, ",", 1);
      first = 0;
      db_append_json_str(&b, *p, (size_t)(eq - *p));
      db_append(&b, ":", 1);
      db_append_json_str(&b, eq + 1, strlen(eq + 1));
    }
  }
  db_append_cstr(&b, "}");
  if (b.len > (size_t)INT32_MAX) {
    free(b.data);
    return moonbit_make_bytes(0, 0);
  }
  moonbit_bytes_t out = moonbit_make_bytes((int32_t)b.len, 0);
  if (b.len > 0) memcpy(out, b.data, b.len);
  free(b.data);
  return out;
}

static char** unpack_nul_array(const uint8_t* src, int32_t len, int32_t count, char** backing_out) {
  *backing_out = NULL;
  if (count <= 0) {
    char** empty = (char**)calloc(1, sizeof(char*));
    return empty;
  }
  char* copy = (char*)malloc((size_t)len + 1);
  if (!copy) return NULL;
  if (len > 0) memcpy(copy, src, (size_t)len);
  copy[len] = '\0';
  char** arr = (char**)calloc((size_t)count + 1, sizeof(char*));
  if (!arr) {
    free(copy);
    return NULL;
  }
  int32_t idx = 0;
  char* cur = copy;
  char* end = copy + len;
  while (idx < count && cur <= end) {
    arr[idx++] = cur;
    char* nul = (char*)memchr(cur, '\0', (size_t)(end - cur));
    if (!nul) break;
    cur = nul + 1;
  }
  arr[idx] = NULL;
  *backing_out = copy;
  return arr;
}

moonbit_bytes_t emoon_ffi_spawn_sync(
    moonbit_bytes_t exe, int32_t exe_len,
    moonbit_bytes_t packed_argv, int32_t argv_len, int32_t argc,
    moonbit_bytes_t cwd, int32_t cwd_len,
    moonbit_bytes_t packed_env, int32_t env_len, int32_t envc,
    int32_t timeout_ms) {
  const size_t MAX_CAPTURE = 4 * 1024 * 1024;
  char* exe_s = copy_cstr(exe, exe_len);
  char* cwd_s = (cwd != NULL && cwd_len > 0) ? copy_cstr(cwd, cwd_len) : NULL;
  char* argv_backing = NULL;
  char* env_backing = NULL;
  char** argv = unpack_nul_array((const uint8_t*)packed_argv, argv_len, argc, &argv_backing);
  char** envp = envc > 0
      ? unpack_nul_array((const uint8_t*)packed_env, env_len, envc, &env_backing)
      : NULL;

  int out_pipe[2] = {-1, -1};
  int err_pipe[2] = {-1, -1};
  if (!exe_s || !argv || pipe(out_pipe) != 0 || pipe(err_pipe) != 0) {
    if (out_pipe[0] >= 0) close(out_pipe[0]);
    if (out_pipe[1] >= 0) close(out_pipe[1]);
    if (err_pipe[0] >= 0) close(err_pipe[0]);
    if (err_pipe[1] >= 0) close(err_pipe[1]);
    free(exe_s); free(cwd_s); free(argv); free(argv_backing); free(envp); free(env_backing);
    static const char err_json[] = "{\"status\":-1,\"error\":\"pipe or alloc failed\",\"stdoutB64\":\"\",\"stderrB64\":\"\"}";
    moonbit_bytes_t res = moonbit_make_bytes((int32_t)(sizeof(err_json) - 1), 0);
    memcpy(res, err_json, sizeof(err_json) - 1);
    return res;
  }

  pid_t pid = fork();
  if (pid < 0) {
    close(out_pipe[0]); close(out_pipe[1]);
    close(err_pipe[0]); close(err_pipe[1]);
    free(exe_s); free(cwd_s); free(argv); free(argv_backing); free(envp); free(env_backing);
    static const char err_json[] = "{\"status\":-1,\"error\":\"fork failed\",\"stdoutB64\":\"\",\"stderrB64\":\"\"}";
    moonbit_bytes_t res = moonbit_make_bytes((int32_t)(sizeof(err_json) - 1), 0);
    memcpy(res, err_json, sizeof(err_json) - 1);
    return res;
  }

  if (pid == 0) {
    close(out_pipe[0]);
    close(err_pipe[0]);
    dup2(out_pipe[1], STDOUT_FILENO);
    dup2(err_pipe[1], STDERR_FILENO);
    close(out_pipe[1]);
    close(err_pipe[1]);
    int devnull = open("/dev/null", O_RDONLY);
    if (devnull >= 0) {
      dup2(devnull, STDIN_FILENO);
      close(devnull);
    }
    if (cwd_s && chdir(cwd_s) != 0) _exit(127);
    if (envp) {
#ifdef __APPLE__
      *_NSGetEnviron() = envp;
#else
      environ = envp;
#endif
    }
    if (strchr(exe_s, '/') != NULL) {
      if (envp) execve(exe_s, argv, envp);
      else execv(exe_s, argv);
    } else {
      execvp(exe_s, argv);
    }
    _exit(127);
  }

  close(out_pipe[1]);
  close(err_pipe[1]);
  fcntl(out_pipe[0], F_SETFL, O_NONBLOCK);
  fcntl(err_pipe[0], F_SETFL, O_NONBLOCK);

  DynBuf out_buf = {NULL, 0, 0};
  DynBuf err_buf = {NULL, 0, 0};
  int out_open = 1, err_open = 1;
  int timed_out = 0;
  uint64_t deadline = timeout_ms > 0 ? monotonic_ms() + (uint64_t)timeout_ms : 0;

  while (out_open || err_open) {
    struct pollfd pfds[2];
    int nfds = 0;
    int out_idx = -1, err_idx = -1;
    if (out_open) {
      out_idx = nfds;
      pfds[nfds].fd = out_pipe[0];
      pfds[nfds].events = POLLIN;
      nfds++;
    }
    if (err_open) {
      err_idx = nfds;
      pfds[nfds].fd = err_pipe[0];
      pfds[nfds].events = POLLIN;
      nfds++;
    }
    int wait_ms = 50;
    if (deadline > 0) {
      uint64_t now = monotonic_ms();
      if (now >= deadline) {
        timed_out = 1;
        kill(pid, SIGKILL);
        break;
      }
      uint64_t rem = deadline - now;
      if (rem < (uint64_t)wait_ms) wait_ms = (int)rem;
    }
    int pr = poll(pfds, (nfds_t)nfds, wait_ms);
    if (pr < 0 && errno == EINTR) continue;
    char tmp[8192];
    if (out_idx >= 0 && (pfds[out_idx].revents & (POLLIN | POLLHUP | POLLERR))) {
      for (;;) {
        ssize_t r = read(out_pipe[0], tmp, sizeof(tmp));
        if (r > 0) {
          if (out_buf.len < MAX_CAPTURE) {
            size_t take = (size_t)r;
            if (out_buf.len + take > MAX_CAPTURE) take = MAX_CAPTURE - out_buf.len;
            db_append(&out_buf, tmp, take);
          }
        } else if (r == 0) {
          out_open = 0;
          break;
        } else if (errno == EAGAIN || errno == EWOULDBLOCK) {
          break;
        } else if (errno == EINTR) {
          continue;
        } else {
          out_open = 0;
          break;
        }
      }
    }
    if (err_idx >= 0 && (pfds[err_idx].revents & (POLLIN | POLLHUP | POLLERR))) {
      for (;;) {
        ssize_t r = read(err_pipe[0], tmp, sizeof(tmp));
        if (r > 0) {
          if (err_buf.len < MAX_CAPTURE) {
            size_t take = (size_t)r;
            if (err_buf.len + take > MAX_CAPTURE) take = MAX_CAPTURE - err_buf.len;
            db_append(&err_buf, tmp, take);
          }
        } else if (r == 0) {
          err_open = 0;
          break;
        } else if (errno == EAGAIN || errno == EWOULDBLOCK) {
          break;
        } else if (errno == EINTR) {
          continue;
        } else {
          err_open = 0;
          break;
        }
      }
    }
  }
  close(out_pipe[0]);
  close(err_pipe[0]);

  int wstatus = 0;
  while (waitpid(pid, &wstatus, 0) < 0 && errno == EINTR) {}

  int exit_code = -1;
  int term_sig = 0;
  if (WIFEXITED(wstatus)) exit_code = WEXITSTATUS(wstatus);
  else if (WIFSIGNALED(wstatus)) term_sig = WTERMSIG(wstatus);

  DynBuf json = {NULL, 0, 0};
  char head[128];
  snprintf(head, sizeof(head),
           "{\"status\":%d,\"signal\":%d,\"timedOut\":%s,\"stdoutB64\":\"",
           exit_code, term_sig, timed_out ? "true" : "false");
  db_append_cstr(&json, head);
  if (out_buf.len > 0) db_append_base64(&json, (const uint8_t*)out_buf.data, out_buf.len);
  db_append_cstr(&json, "\",\"stderrB64\":\"");
  if (err_buf.len > 0) db_append_base64(&json, (const uint8_t*)err_buf.data, err_buf.len);
  db_append_cstr(&json, "\"}");

  moonbit_bytes_t res = moonbit_make_bytes((int32_t)json.len, 0);
  if (json.len > 0) memcpy(res, json.data, json.len);

  free(json.data);
  free(out_buf.data);
  free(err_buf.data);
  free(exe_s);
  free(cwd_s);
  free(argv);
  free(argv_backing);
  free(envp);
  free(env_backing);
  return res;
}

int32_t emoon_ffi_fd_set_nonblock(int32_t fd) {
  if (fd < 3) return -1;
  int flags = fcntl(fd, F_GETFL, 0);
  if (flags < 0) return -1;
  return fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 ? 0 : -1;
}

moonbit_bytes_t emoon_ffi_fd_read(int32_t fd, int32_t max_bytes) {
  if (fd < 3 || max_bytes <= 0) {
    moonbit_bytes_t out = moonbit_make_bytes(1, 0);
    out[0] = (uint8_t)'X';
    return out;
  }
  if (max_bytes > 262144) max_bytes = 262144;
  int fl = fcntl(fd, F_GETFL, 0);
  if (fl >= 0) fcntl(fd, F_SETFL, fl | O_NONBLOCK);
  uint8_t* buf = (uint8_t*)malloc((size_t)max_bytes);
  if (!buf) {
    moonbit_bytes_t out = moonbit_make_bytes(1, 0);
    out[0] = (uint8_t)'X';
    return out;
  }
  ssize_t r = read(fd, buf, (size_t)max_bytes);
  if (r > 0) {
    moonbit_bytes_t out = moonbit_make_bytes((int32_t)r + 1, 0);
    out[0] = (uint8_t)'D';
    memcpy(out + 1, buf, (size_t)r);
    free(buf);
    return out;
  }
  free(buf);
  moonbit_bytes_t out = moonbit_make_bytes(1, 0);
  if (r == 0) {
    out[0] = (uint8_t)'E';
  } else if (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR) {
    out[0] = (uint8_t)'A';
  } else {
    out[0] = (uint8_t)'X';
  }
  return out;
}

int32_t emoon_ffi_fd_write(int32_t fd, moonbit_bytes_t data, int32_t len) {
  if (fd < 3 || data == NULL || len < 0) return -1;
  size_t off = 0;
  while (off < (size_t)len) {
    ssize_t w = write(fd, (const uint8_t*)data + off, (size_t)len - off);
    if (w > 0) {
      off += (size_t)w;
    } else if (w < 0 && errno == EINTR) {
      continue;
    } else if (w < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) {
      struct pollfd pfd;
      pfd.fd = fd;
      pfd.events = POLLOUT;
      pfd.revents = 0;
      if (poll(&pfd, 1, 200) < 0 && errno != EINTR) return -1;
    } else {
      return -1;
    }
  }
  return 0;
}

int32_t emoon_ffi_fd_close(int32_t fd) {
  if (fd < 3) return -1;
  return close(fd) == 0 ? 0 : -1;
}

/*
 * Portable open-sync bridge for the Node fs compatibility layer.
 * flags is a portable bitmask:
 *   1 write-only, 2 read-write, 4 create, 8 exclusive, 16 truncate, 32 append.
 * Returns the descriptor >= 3 on success, or a negative code:
 *   -1001 EEXIST, -1002 ENOENT, -1003 EACCES, -1004 EISDIR, -1000 other.
 */
int32_t emoon_ffi_open_file(moonbit_bytes_t path, int32_t len, int32_t flags, int32_t mode) {
  if (path == NULL || len < 0) return -1000;
  char* p = (char*)malloc((size_t)len + 1);
  if (p == NULL) return -1000;
  if (len > 0) memcpy(p, path, (size_t)len);
  p[len] = 0;
  int oflags = 0;
#ifdef O_CLOEXEC
  oflags |= O_CLOEXEC;
#endif
  if ((flags & 3) == 2) oflags |= O_RDWR;
  else if ((flags & 3) == 1) oflags |= O_WRONLY;
  else oflags |= O_RDONLY;
  if (flags & 4) oflags |= O_CREAT;
  if (flags & 8) oflags |= O_EXCL;
  if (flags & 16) oflags |= O_TRUNC;
  if (flags & 32) oflags |= O_APPEND;
  int fd = open(p, oflags, (mode_t)mode);
  int err = errno;
  free(p);
  if (fd < 0) {
    switch (err) {
      case EEXIST: return -1001;
      case ENOENT: return -1002;
      case EACCES: return -1003;
      case EISDIR: return -1004;
      default: return -1000;
    }
  }
  return fd;
}

int32_t emoon_ffi_fd_sync(int32_t fd) {
  if (fd < 3) return -1;
  return fsync(fd) == 0 ? 0 : -1;
}

int32_t emoon_ffi_fd_truncate(int32_t fd, int64_t size) {
  if (fd < 3 || size < 0) return -1;
  return ftruncate(fd, (off_t)size) == 0 ? 0 : -1;
}

moonbit_bytes_t emoon_ffi_fd_stat_json(int32_t fd) {
  struct stat st;
  char buf[256];
  int n;
  if (fd < 3 || fstat(fd, &st) != 0) {
    n = snprintf(buf, sizeof(buf), "{\"ok\":false}");
  } else {
    n = snprintf(
        buf, sizeof(buf),
        "{\"ok\":true,\"size\":%lld,\"mode\":%u,\"dev\":%llu,\"ino\":%llu,"
        "\"isFile\":%s,\"isDirectory\":%s,\"isSymbolicLink\":%s}",
        (long long)st.st_size,
        (unsigned int)st.st_mode,
        (unsigned long long)st.st_dev,
        (unsigned long long)st.st_ino,
        S_ISREG(st.st_mode) ? "true" : "false",
        S_ISDIR(st.st_mode) ? "true" : "false",
        S_ISLNK(st.st_mode) ? "true" : "false");
  }
  if (n < 0 || (size_t)n >= sizeof(buf)) return moonbit_make_bytes(0, 0);
  moonbit_bytes_t out = moonbit_make_bytes(n, 0);
  memcpy(out, buf, (size_t)n);
  return out;
}

moonbit_bytes_t emoon_ffi_fd_pread_b64(int32_t fd, int64_t position, int32_t max_bytes) {
  if (fd < 3 || position < 0 || max_bytes <= 0) {
    moonbit_bytes_t out = moonbit_make_bytes(1, 0);
    out[0] = (uint8_t)'X';
    return out;
  }
  if (max_bytes > 262144) max_bytes = 262144;
  uint8_t* buf = (uint8_t*)malloc((size_t)max_bytes);
  if (!buf) {
    moonbit_bytes_t out = moonbit_make_bytes(1, 0);
    out[0] = (uint8_t)'X';
    return out;
  }
  ssize_t r;
  do {
    r = pread(fd, buf, (size_t)max_bytes, (off_t)position);
  } while (r < 0 && errno == EINTR);
  if (r > 0) {
    DynBuf db = {NULL, 0, 0};
    if (!db_append(&db, "D", 1) || !db_append_base64(&db, buf, (size_t)r)) {
      free(db.data);
      free(buf);
      moonbit_bytes_t out = moonbit_make_bytes(1, 0);
      out[0] = (uint8_t)'X';
      return out;
    }
    free(buf);
    moonbit_bytes_t out = moonbit_make_bytes((int32_t)db.len, 0);
    memcpy(out, db.data, db.len);
    free(db.data);
    return out;
  }
  free(buf);
  moonbit_bytes_t out = moonbit_make_bytes(1, 0);
  out[0] = r == 0 ? (uint8_t)'E' : (uint8_t)'X';
  return out;
}

/*
 * Positional binary-safe write (pwrite) for Node fs.writeSync/FileHandle
 * compatibility. Returns the number of bytes written, or a negative errno.
 * The file offset is not modified by pwrite. The input is base64-encoded so
 * arbitrary bytes cross the MoonBit string bridge unchanged.
 */
static int b64_val(unsigned char c);
int32_t emoon_ffi_fd_pwrite_b64(int32_t fd, int64_t position, moonbit_bytes_t b64, int32_t len) {
  if (fd < 3 || position < 0 || b64 == NULL || len < 0) return -EINVAL;
  if (len == 0) return 0;
  size_t cap = ((size_t)len * 3) / 4 + 4;
  uint8_t* raw = (uint8_t*)malloc(cap);
  if (!raw) return -ENOMEM;
  size_t out_len = 0;
  int quad[4];
  int qn = 0;
  for (int32_t i = 0; i < len; i++) {
    unsigned char ch = (unsigned char)b64[i];
    if (ch == '=') break;
    int v = b64_val(ch);
    if (v < 0) continue;
    quad[qn++] = v;
    if (qn == 4) {
      raw[out_len++] = (uint8_t)((quad[0] << 2) | (quad[1] >> 4));
      raw[out_len++] = (uint8_t)(((quad[1] & 0x0f) << 4) | (quad[2] >> 2));
      raw[out_len++] = (uint8_t)(((quad[2] & 0x03) << 6) | quad[3]);
      qn = 0;
    }
  }
  if (qn == 2) {
    raw[out_len++] = (uint8_t)((quad[0] << 2) | (quad[1] >> 4));
  } else if (qn == 3) {
    raw[out_len++] = (uint8_t)((quad[0] << 2) | (quad[1] >> 4));
    raw[out_len++] = (uint8_t)(((quad[1] & 0x0f) << 4) | (quad[2] >> 2));
  }
  size_t off = 0;
  int32_t rc = 0;
  uint64_t deadline = monotonic_ms() + 5000ULL;
  while (off < out_len) {
    ssize_t w = pwrite(fd, raw + off, out_len - off, (off_t)(position + (int64_t)off));
    if (w > 0) {
      off += (size_t)w;
    } else if (w < 0 && errno == EINTR) {
      continue;
    } else if (w < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) {
      uint64_t now = monotonic_ms();
      if (now >= deadline) {
        rc = -EIO;
        break;
      }
      int wait_ms = (int)(deadline - now);
      if (wait_ms > 200) wait_ms = 200;
      struct pollfd pfd;
      pfd.fd = fd;
      pfd.events = POLLOUT;
      pfd.revents = 0;
      int pr = poll(&pfd, 1, wait_ms);
      if (pr < 0 && errno != EINTR) {
        rc = -errno;
        break;
      }
    } else {
      rc = w < 0 ? -errno : -EIO;
      break;
    }
  }
  free(raw);
  return rc == 0 ? (int32_t)off : rc;
}

moonbit_bytes_t emoon_ffi_readlink_path(moonbit_bytes_t path, int32_t len) {
  if (path == NULL || len <= 0) {
    moonbit_bytes_t out = moonbit_make_bytes(1, 0);
    out[0] = (uint8_t)'0';
    return out;
  }
  char* s = copy_cstr(path, len);
  if (!s) {
    moonbit_bytes_t out = moonbit_make_bytes(1, 0);
    out[0] = (uint8_t)'0';
    return out;
  }
  char buf[PATH_MAX];
  ssize_t n = readlink(s, buf, sizeof(buf) - 1);
  free(s);
  if (n < 0) {
    moonbit_bytes_t out = moonbit_make_bytes(1, 0);
    out[0] = (uint8_t)'0';
    return out;
  }
  moonbit_bytes_t out = moonbit_make_bytes((int32_t)n + 1, 0);
  out[0] = (uint8_t)'1';
  memcpy(out + 1, buf, (size_t)n);
  return out;
}

static const char* spawn_errno_code(int e) {
  switch (e) {
    case ENOENT: return "ENOENT";
    case EACCES: return "EACCES";
    case EPERM: return "EPERM";
    case EISDIR: return "EISDIR";
    case ENOTDIR: return "ENOTDIR";
    case ENOMEM: return "ENOMEM";
    case E2BIG: return "E2BIG";
    default: return "EIO";
  }
}

static void set_cloexec_only(int fd) {
  if (fd < 0) return;
  int fdfl = fcntl(fd, F_GETFD, 0);
  if (fdfl >= 0) fcntl(fd, F_SETFD, fdfl | FD_CLOEXEC);
}

static void set_nonblock_cloexec(int fd) {
  if (fd < 0) return;
  int fl = fcntl(fd, F_GETFL, 0);
  if (fl >= 0) fcntl(fd, F_SETFL, fl | O_NONBLOCK);
  int fdfl = fcntl(fd, F_GETFD, 0);
  if (fdfl >= 0) fcntl(fd, F_SETFD, fdfl | FD_CLOEXEC);
}

moonbit_bytes_t emoon_ffi_spawn_async(
    moonbit_bytes_t exe, int32_t exe_len,
    moonbit_bytes_t packed_argv, int32_t argv_len, int32_t argc,
    moonbit_bytes_t cwd, int32_t cwd_len,
    moonbit_bytes_t packed_env, int32_t env_len, int32_t envc,
    int32_t use_stdin_pipe, int32_t use_ipc) {
  signal(SIGPIPE, SIG_IGN);
  char* exe_s = copy_cstr(exe, exe_len);
  char* cwd_s = (cwd != NULL && cwd_len > 0) ? copy_cstr(cwd, cwd_len) : NULL;
  char* argv_backing = NULL;
  char* env_backing = NULL;
  char** argv = unpack_nul_array((const uint8_t*)packed_argv, argv_len, argc, &argv_backing);
  char** envp = envc > 0
      ? unpack_nul_array((const uint8_t*)packed_env, env_len, envc, &env_backing)
      : NULL;

  int in_pipe[2] = {-1, -1};
  int out_pipe[2] = {-1, -1};
  int err_pipe[2] = {-1, -1};
  int ipc_pair[2] = {-1, -1};
  int exec_pipe[2] = {-1, -1};
  char** child_envp = NULL;
  char ipc_fd_env[64];
  static char ipc_ser_env[] = "NODE_CHANNEL_SERIALIZATION_MODE=json";

  int setup_ok = (exe_s != NULL && argv != NULL && pipe(out_pipe) == 0 && pipe(err_pipe) == 0 && pipe(exec_pipe) == 0);
  if (setup_ok) {
    set_cloexec_only(exec_pipe[0]);
    set_cloexec_only(exec_pipe[1]);
  }
  if (setup_ok && use_stdin_pipe) {
    setup_ok = (pipe(in_pipe) == 0);
  }
  if (setup_ok && use_ipc) {
    setup_ok = (socketpair(AF_UNIX, SOCK_STREAM, 0, ipc_pair) == 0 && ipc_pair[1] >= 3);
  }

  if (setup_ok && use_ipc) {
    snprintf(ipc_fd_env, sizeof(ipc_fd_env), "NODE_CHANNEL_FD=%d", ipc_pair[1]);
#ifdef __APPLE__
    char** src_env = envp ? envp : *_NSGetEnviron();
#else
    char** src_env = envp ? envp : environ;
#endif
    size_t count = 0;
    if (src_env) {
      while (src_env[count] != NULL) count++;
    }
    child_envp = (char**)calloc(count + 3, sizeof(char*));
    if (!child_envp) {
      setup_ok = 0;
    } else {
      size_t dst = 0;
      if (src_env) {
        for (size_t i = 0; i < count; i++) {
          if (strncmp(src_env[i], "NODE_CHANNEL_FD=", 16) == 0 ||
              strncmp(src_env[i], "NODE_CHANNEL_SERIALIZATION_MODE=", 32) == 0) {
            continue;
          }
          child_envp[dst++] = src_env[i];
        }
      }
      child_envp[dst++] = ipc_fd_env;
      child_envp[dst++] = ipc_ser_env;
      child_envp[dst] = NULL;
    }
  }

  if (!setup_ok) {
    if (in_pipe[0] >= 0) close(in_pipe[0]);
    if (in_pipe[1] >= 0) close(in_pipe[1]);
    if (out_pipe[0] >= 0) close(out_pipe[0]);
    if (out_pipe[1] >= 0) close(out_pipe[1]);
    if (err_pipe[0] >= 0) close(err_pipe[0]);
    if (err_pipe[1] >= 0) close(err_pipe[1]);
    if (ipc_pair[0] >= 0) close(ipc_pair[0]);
    if (ipc_pair[1] >= 0) close(ipc_pair[1]);
    if (exec_pipe[0] >= 0) close(exec_pipe[0]);
    if (exec_pipe[1] >= 0) close(exec_pipe[1]);
    free(child_envp);
    free(exe_s); free(cwd_s); free(argv); free(argv_backing); free(envp); free(env_backing);
    static const char err_json[] = "{\"ok\":false,\"error\":\"pipe or alloc failed\"}";
    moonbit_bytes_t res = moonbit_make_bytes((int32_t)(sizeof(err_json) - 1), 0);
    memcpy(res, err_json, sizeof(err_json) - 1);
    return res;
  }

  pid_t pid = fork();
  if (pid < 0) {
    if (in_pipe[0] >= 0) close(in_pipe[0]);
    if (in_pipe[1] >= 0) close(in_pipe[1]);
    close(out_pipe[0]); close(out_pipe[1]);
    close(err_pipe[0]); close(err_pipe[1]);
    if (ipc_pair[0] >= 0) close(ipc_pair[0]);
    if (ipc_pair[1] >= 0) close(ipc_pair[1]);
    close(exec_pipe[0]); close(exec_pipe[1]);
    free(child_envp);
    free(exe_s); free(cwd_s); free(argv); free(argv_backing); free(envp); free(env_backing);
    static const char err_json[] = "{\"ok\":false,\"error\":\"fork failed\"}";
    moonbit_bytes_t res = moonbit_make_bytes((int32_t)(sizeof(err_json) - 1), 0);
    memcpy(res, err_json, sizeof(err_json) - 1);
    return res;
  }

  if (pid == 0) {
    close(exec_pipe[0]);
    close(out_pipe[0]);
    close(err_pipe[0]);
    dup2(out_pipe[1], STDOUT_FILENO);
    dup2(err_pipe[1], STDERR_FILENO);
    close(out_pipe[1]);
    close(err_pipe[1]);
    if (use_stdin_pipe && in_pipe[0] >= 0) {
      close(in_pipe[1]);
      dup2(in_pipe[0], STDIN_FILENO);
      close(in_pipe[0]);
    } else {
      int devnull = open("/dev/null", O_RDONLY);
      if (devnull >= 0) {
        dup2(devnull, STDIN_FILENO);
        close(devnull);
      }
    }
    if (use_ipc && ipc_pair[1] >= 0) {
      close(ipc_pair[0]);
      fcntl(ipc_pair[1], F_SETFD, 0);
    }
    if (cwd_s && chdir(cwd_s) != 0) {
      int e = errno;
      ssize_t w = write(exec_pipe[1], &e, sizeof(e));
      (void)w;
      _exit(127);
    }
    char** exec_env = child_envp ? child_envp : envp;
    if (exec_env) {
#ifdef __APPLE__
      *_NSGetEnviron() = exec_env;
#else
      environ = exec_env;
#endif
    }
    if (strchr(exe_s, '/') != NULL) {
      if (exec_env) execve(exe_s, argv, exec_env);
      else execv(exe_s, argv);
    } else {
      execvp(exe_s, argv);
    }
    int e = errno;
    ssize_t w = write(exec_pipe[1], &e, sizeof(e));
    (void)w;
    _exit(127);
  }

  close(exec_pipe[1]);
  close(out_pipe[1]);
  close(err_pipe[1]);
  if (in_pipe[0] >= 0) close(in_pipe[0]);
  if (ipc_pair[1] >= 0) close(ipc_pair[1]);

  free(child_envp);
  free(exe_s); free(cwd_s); free(argv); free(argv_backing); free(envp); free(env_backing);

  int exec_err = 0;
  ssize_t er = read(exec_pipe[0], &exec_err, sizeof(exec_err));
  close(exec_pipe[0]);
  if (er > 0) {
    close(out_pipe[0]);
    close(err_pipe[0]);
    if (in_pipe[1] >= 0) close(in_pipe[1]);
    if (ipc_pair[0] >= 0) close(ipc_pair[0]);
    int wst = 0;
    while (waitpid(pid, &wst, 0) < 0 && errno == EINTR) {}
    DynBuf b = {NULL, 0, 0};
    const char* es = strerror(exec_err);
    const char* cs = spawn_errno_code(exec_err);
    db_append_cstr(&b, "{\"ok\":false,\"error\":");
    db_append_json_str(&b, es ? es : "exec failed", es ? strlen(es) : 11);
    db_append_cstr(&b, ",\"code\":");
    db_append_json_str(&b, cs, strlen(cs));
    db_append_cstr(&b, "}");
    moonbit_bytes_t res = moonbit_make_bytes((int32_t)b.len, 0);
    if (b.len > 0) memcpy(res, b.data, b.len);
    free(b.data);
    return res;
  }

  set_nonblock_cloexec(out_pipe[0]);
  set_nonblock_cloexec(err_pipe[0]);
  if (in_pipe[1] >= 0) set_nonblock_cloexec(in_pipe[1]);
  if (ipc_pair[0] >= 0) set_nonblock_cloexec(ipc_pair[0]);

  char buf[160];
  int n = snprintf(
      buf, sizeof(buf),
      "{\"ok\":true,\"pid\":%d,\"stdinFd\":%d,\"stdoutFd\":%d,\"stderrFd\":%d,\"ipcFd\":%d}",
      (int)pid, in_pipe[1], out_pipe[0], err_pipe[0], ipc_pair[0]);
  if (n < 0 || (size_t)n >= sizeof(buf)) return moonbit_make_bytes(0, 0);
  moonbit_bytes_t res = moonbit_make_bytes(n, 0);
  memcpy(res, buf, (size_t)n);
  return res;
}

moonbit_bytes_t emoon_ffi_waitpid_nonblock(int32_t pid) {
  if (pid <= 0) {
    static const char err_j[] = "{\"running\":false,\"status\":-1,\"signal\":0,\"error\":true}";
    moonbit_bytes_t out = moonbit_make_bytes((int32_t)(sizeof(err_j) - 1), 0);
    memcpy(out, err_j, sizeof(err_j) - 1);
    return out;
  }
  int wstatus = 0;
  pid_t r = waitpid((pid_t)pid, &wstatus, WNOHANG);
  char buf[128];
  int n;
  if (r == 0) {
    n = snprintf(buf, sizeof(buf), "{\"running\":true}");
  } else if (r == (pid_t)pid) {
    int exit_code = -1;
    int term_sig = 0;
    if (WIFEXITED(wstatus)) exit_code = WEXITSTATUS(wstatus);
    else if (WIFSIGNALED(wstatus)) term_sig = WTERMSIG(wstatus);
    n = snprintf(buf, sizeof(buf), "{\"running\":false,\"status\":%d,\"signal\":%d}", exit_code, term_sig);
  } else {
    n = snprintf(buf, sizeof(buf), "{\"running\":false,\"status\":-1,\"signal\":0,\"error\":true}");
  }
  if (n < 0 || (size_t)n >= sizeof(buf)) return moonbit_make_bytes(0, 0);
  moonbit_bytes_t out = moonbit_make_bytes(n, 0);
  memcpy(out, buf, (size_t)n);
  return out;
}

int32_t emoon_ffi_kill_pid(int32_t pid, int32_t sig) {
  if (pid <= 0 || sig < 0) return -1;
  return kill((pid_t)pid, sig) == 0 ? 0 : -1;
}

static int b64_val(unsigned char c) {
  if (c >= 'A' && c <= 'Z') return c - 'A';
  if (c >= 'a' && c <= 'z') return c - 'a' + 26;
  if (c >= '0' && c <= '9') return c - '0' + 52;
  if (c == '+') return 62;
  if (c == '/') return 63;
  return -1;
}

moonbit_bytes_t emoon_ffi_fd_read_b64(int32_t fd, int32_t max_bytes) {
  if (fd < 3 || max_bytes <= 0) {
    moonbit_bytes_t out = moonbit_make_bytes(1, 0);
    out[0] = (uint8_t)'X';
    return out;
  }
  if (max_bytes > 262144) max_bytes = 262144;
  uint8_t* buf = (uint8_t*)malloc((size_t)max_bytes);
  if (!buf) {
    moonbit_bytes_t out = moonbit_make_bytes(1, 0);
    out[0] = (uint8_t)'X';
    return out;
  }
  ssize_t r = read(fd, buf, (size_t)max_bytes);
  if (r > 0) {
    DynBuf db = {NULL, 0, 0};
    if (!db_append(&db, "D", 1) || !db_append_base64(&db, buf, (size_t)r)) {
      free(db.data);
      free(buf);
      moonbit_bytes_t out = moonbit_make_bytes(1, 0);
      out[0] = (uint8_t)'X';
      return out;
    }
    free(buf);
    moonbit_bytes_t out = moonbit_make_bytes((int32_t)db.len, 0);
    memcpy(out, db.data, db.len);
    free(db.data);
    return out;
  }
  free(buf);
  moonbit_bytes_t out = moonbit_make_bytes(1, 0);
  if (r == 0) {
    out[0] = (uint8_t)'E';
  } else if (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR) {
    out[0] = (uint8_t)'A';
  } else {
    out[0] = (uint8_t)'X';
  }
  return out;
}

int32_t emoon_ffi_fd_write_b64(int32_t fd, moonbit_bytes_t b64, int32_t len) {
  if (fd < 3 || b64 == NULL || len < 0) return -1;
  signal(SIGPIPE, SIG_IGN);
  if (len == 0) return 0;
  size_t cap = ((size_t)len * 3) / 4 + 4;
  uint8_t* raw = (uint8_t*)malloc(cap);
  if (!raw) return -1;
  size_t out_len = 0;
  int quad[4];
  int qn = 0;
  for (int32_t i = 0; i < len; i++) {
    unsigned char ch = (unsigned char)b64[i];
    if (ch == '=') break;
    int v = b64_val(ch);
    if (v < 0) continue;
    quad[qn++] = v;
    if (qn == 4) {
      raw[out_len++] = (uint8_t)((quad[0] << 2) | (quad[1] >> 4));
      raw[out_len++] = (uint8_t)(((quad[1] & 0x0f) << 4) | (quad[2] >> 2));
      raw[out_len++] = (uint8_t)(((quad[2] & 0x03) << 6) | quad[3]);
      qn = 0;
    }
  }
  if (qn == 2) {
    raw[out_len++] = (uint8_t)((quad[0] << 2) | (quad[1] >> 4));
  } else if (qn == 3) {
    raw[out_len++] = (uint8_t)((quad[0] << 2) | (quad[1] >> 4));
    raw[out_len++] = (uint8_t)(((quad[1] & 0x0f) << 4) | (quad[2] >> 2));
  }
  size_t off = 0;
  int rc = 0;
  uint64_t deadline = monotonic_ms() + 5000ULL;
  while (off < out_len) {
    ssize_t w = write(fd, raw + off, out_len - off);
    if (w > 0) {
      off += (size_t)w;
    } else if (w < 0 && errno == EINTR) {
      continue;
    } else if (w < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) {
      uint64_t now = monotonic_ms();
      if (now >= deadline) {
        rc = -1;
        break;
      }
      int wait_ms = (int)(deadline - now);
      if (wait_ms > 200) wait_ms = 200;
      struct pollfd pfd;
      pfd.fd = fd;
      pfd.events = POLLOUT;
      pfd.revents = 0;
      int pr = poll(&pfd, 1, wait_ms);
      if (pr < 0 && errno != EINTR) {
        rc = -1;
        break;
      }
    } else {
      rc = -1;
      break;
    }
  }
  free(raw);
  return rc;
}

moonbit_bytes_t emoon_ffi_read_file_b64(moonbit_bytes_t path, int32_t len) {
  if (path == NULL || len <= 0) {
    moonbit_bytes_t out = moonbit_make_bytes(1, 0);
    out[0] = (uint8_t)'0';
    return out;
  }
  char* s = copy_cstr(path, len);
  if (!s) {
    moonbit_bytes_t out = moonbit_make_bytes(1, 0);
    out[0] = (uint8_t)'0';
    return out;
  }
  FILE* f = fopen(s, "rb");
  free(s);
  if (!f) {
    moonbit_bytes_t out = moonbit_make_bytes(1, 0);
    out[0] = (uint8_t)'0';
    return out;
  }
  const size_t MAX_FILE = 64 * 1024 * 1024;
  DynBuf raw = {NULL, 0, 0};
  char tmp[16384];
  int ok = 1;
  for (;;) {
    size_t got = fread(tmp, 1, sizeof(tmp), f);
    if (got > 0) {
      if (raw.len + got > MAX_FILE || !db_append(&raw, tmp, got)) {
        ok = 0;
        break;
      }
    }
    if (got < sizeof(tmp)) {
      if (ferror(f)) ok = 0;
      break;
    }
  }
  fclose(f);
  if (!ok) {
    free(raw.data);
    moonbit_bytes_t out = moonbit_make_bytes(1, 0);
    out[0] = (uint8_t)'0';
    return out;
  }
  DynBuf db = {NULL, 0, 0};
  if (!db_append(&db, "1", 1) ||
      (raw.len > 0 && !db_append_base64(&db, (const uint8_t*)raw.data, raw.len))) {
    free(raw.data);
    free(db.data);
    moonbit_bytes_t out = moonbit_make_bytes(1, 0);
    out[0] = (uint8_t)'0';
    return out;
  }
  free(raw.data);
  if (db.len > (size_t)INT32_MAX) {
    free(db.data);
    moonbit_bytes_t out = moonbit_make_bytes(1, 0);
    out[0] = (uint8_t)'0';
    return out;
  }
  moonbit_bytes_t out = moonbit_make_bytes((int32_t)db.len, 0);
  memcpy(out, db.data, db.len);
  free(db.data);
  return out;
}

moonbit_bytes_t emoon_ffi_tcp_connect(
    moonbit_bytes_t host, int32_t host_len, int32_t port, int32_t timeout_ms) {
  signal(SIGPIPE, SIG_IGN);
  if (host == NULL || host_len <= 0 || port <= 0 || port > 65535) {
    static const char err_j[] = "{\"ok\":false,\"error\":\"invalid host or port\"}";
    moonbit_bytes_t out = moonbit_make_bytes((int32_t)(sizeof(err_j) - 1), 0);
    memcpy(out, err_j, sizeof(err_j) - 1);
    return out;
  }
  if (timeout_ms <= 0) timeout_ms = 5000;
  if (timeout_ms > 30000) timeout_ms = 30000;
  char* host_s = copy_cstr(host, host_len);
  if (!host_s) {
    static const char err_j[] = "{\"ok\":false,\"error\":\"alloc failed\"}";
    moonbit_bytes_t out = moonbit_make_bytes((int32_t)(sizeof(err_j) - 1), 0);
    memcpy(out, err_j, sizeof(err_j) - 1);
    return out;
  }
  const char* lookup_host = host_s;
  size_t hlen = strlen(host_s);
  if (hlen >= 2 && host_s[0] == '[' && host_s[hlen - 1] == ']') {
    host_s[hlen - 1] = '\0';
    lookup_host = host_s + 1;
  }
  char port_s[16];
  snprintf(port_s, sizeof(port_s), "%d", (int)port);
  struct addrinfo hints;
  memset(&hints, 0, sizeof(hints));
  hints.ai_family = AF_UNSPEC;
  hints.ai_socktype = SOCK_STREAM;
  struct addrinfo* res = NULL;
  int gai = getaddrinfo(lookup_host, port_s, &hints, &res);
  free(host_s);
  if (gai != 0 || res == NULL) {
    static const char err_j[] = "{\"ok\":false,\"error\":\"getaddrinfo failed\"}";
    moonbit_bytes_t out = moonbit_make_bytes((int32_t)(sizeof(err_j) - 1), 0);
    memcpy(out, err_j, sizeof(err_j) - 1);
    return out;
  }
  int connected_fd = -1;
  uint64_t deadline = monotonic_ms() + (uint64_t)timeout_ms;
  for (struct addrinfo* ai = res; ai != NULL; ai = ai->ai_next) {
    int fd = socket(ai->ai_family, ai->ai_socktype, ai->ai_protocol);
    if (fd < 0) continue;
    set_nonblock_cloexec(fd);
    int cr = connect(fd, ai->ai_addr, ai->ai_addrlen);
    if (cr == 0) {
      connected_fd = fd;
      break;
    }
    if (errno == EINPROGRESS) {
      for (;;) {
        uint64_t now = monotonic_ms();
        if (now >= deadline) break;
        int wait_ms = (int)(deadline - now);
        struct pollfd pfd;
        pfd.fd = fd;
        pfd.events = POLLOUT;
        pfd.revents = 0;
        int pr = poll(&pfd, 1, wait_ms);
        if (pr < 0 && errno == EINTR) continue;
        if (pr > 0) {
          int so_err = 0;
          socklen_t slen = sizeof(so_err);
          if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &so_err, &slen) == 0 && so_err == 0) {
            connected_fd = fd;
          }
        }
        break;
      }
      if (connected_fd >= 0) break;
    }
    close(fd);
  }
  freeaddrinfo(res);
  char buf[96];
  int n;
  if (connected_fd >= 0) {
    n = snprintf(buf, sizeof(buf), "{\"ok\":true,\"fd\":%d}", connected_fd);
  } else {
    n = snprintf(buf, sizeof(buf), "{\"ok\":false,\"error\":\"connect failed\"}");
  }
  if (n < 0 || (size_t)n >= sizeof(buf)) return moonbit_make_bytes(0, 0);
  moonbit_bytes_t out = moonbit_make_bytes(n, 0);
  memcpy(out, buf, (size_t)n);
  return out;
}

typedef struct { int fd; int in_use; int id; } EmoonTcpListener;
static EmoonTcpListener emoon_tcp_listeners[32];
static int emoon_tcp_listener_next = 1;

moonbit_bytes_t emoon_ffi_tcp_listen(moonbit_bytes_t host, int32_t host_len, int32_t port, int32_t backlog) {
  signal(SIGPIPE, SIG_IGN);
  char* hs = NULL;
  if (host != NULL && host_len > 0) hs = copy_cstr(host, host_len);
  const char* lookup = (hs && hs[0]) ? hs : "127.0.0.1";
  char port_s[16];
  snprintf(port_s, sizeof(port_s), "%d", (int)(port > 0 ? port : 0));
  struct addrinfo hints;
  memset(&hints, 0, sizeof(hints));
  hints.ai_family = AF_UNSPEC;
  hints.ai_socktype = SOCK_STREAM;
  hints.ai_flags = AI_PASSIVE;
  struct addrinfo* res = NULL;
  int gai = getaddrinfo(lookup, port_s, &hints, &res);
  if (hs) free(hs);
  if (gai != 0 || res == NULL) {
    static const char err_j[] = "{\"ok\":false,\"error\":\"getaddrinfo failed\"}";
    moonbit_bytes_t out = moonbit_make_bytes((int32_t)(sizeof(err_j) - 1), 0);
    memcpy(out, err_j, sizeof(err_j) - 1);
    return out;
  }
  int lfd = -1;
  int last_err = 0;
  for (struct addrinfo* ai = res; ai != NULL; ai = ai->ai_next) {
    int fd = socket(ai->ai_family, ai->ai_socktype, ai->ai_protocol);
    if (fd < 0) { last_err = errno; continue; }
    int yes = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));
    set_nonblock_cloexec(fd);
    if (bind(fd, ai->ai_addr, ai->ai_addrlen) != 0) { last_err = errno; close(fd); continue; }
    int bl = backlog > 0 ? backlog : 511;
    if (listen(fd, bl) != 0) { last_err = errno; close(fd); continue; }
    lfd = fd;
    break;
  }
  freeaddrinfo(res);
  if (lfd < 0) {
    char errbuf[96];
    int en = snprintf(errbuf, sizeof(errbuf), "{\"ok\":false,\"error\":\"listen failed errno=%d\"}", last_err);
    moonbit_bytes_t out = moonbit_make_bytes(en, 0);
    memcpy(out, errbuf, (size_t)en);
    return out;
  }
  int assigned = 0;
  struct sockaddr_storage ss;
  socklen_t slen = sizeof(ss);
  if (getsockname(lfd, (struct sockaddr*)&ss, &slen) == 0) {
    if (ss.ss_family == AF_INET) assigned = (int)ntohs(((struct sockaddr_in*)&ss)->sin_port);
    else if (ss.ss_family == AF_INET6) assigned = (int)ntohs(((struct sockaddr_in6*)&ss)->sin6_port);
  }
  int slot = -1;
  for (int i = 0; i < 32; i++) { if (!emoon_tcp_listeners[i].in_use) { slot = i; break; } }
  if (slot < 0) {
    close(lfd);
    static const char err_j[] = "{\"ok\":false,\"error\":\"listener table full\"}";
    moonbit_bytes_t out = moonbit_make_bytes((int32_t)(sizeof(err_j) - 1), 0);
    memcpy(out, err_j, sizeof(err_j) - 1);
    return out;
  }
  int id = emoon_tcp_listener_next++;
  if (emoon_tcp_listener_next < 1) emoon_tcp_listener_next = 1;
  emoon_tcp_listeners[slot].fd = lfd;
  emoon_tcp_listeners[slot].in_use = 1;
  emoon_tcp_listeners[slot].id = id;
  char buf2[128];
  int bn = snprintf(buf2, sizeof(buf2), "{\"ok\":true,\"id\":%d,\"port\":%d,\"fd\":%d}", id, assigned, lfd);
  moonbit_bytes_t out2 = moonbit_make_bytes(bn, 0);
  memcpy(out2, buf2, (size_t)bn);
  return out2;
}

int32_t emoon_ffi_tcp_accept(int32_t id) {
  for (int i = 0; i < 32; i++) {
    if (emoon_tcp_listeners[i].in_use && emoon_tcp_listeners[i].id == id) {
      for (;;) {
        int cfd = accept(emoon_tcp_listeners[i].fd, NULL, NULL);
        if (cfd < 0) {
          if (errno == EINTR) continue;
          return -1;
        }
        set_nonblock_cloexec(cfd);
        return cfd;
      }
    }
  }
  return -1;
}

int32_t emoon_ffi_tcp_listener_close(int32_t id) {
  for (int i = 0; i < 32; i++) {
    if (emoon_tcp_listeners[i].in_use && emoon_tcp_listeners[i].id == id) {
      close(emoon_tcp_listeners[i].fd);
      emoon_tcp_listeners[i].fd = -1;
      emoon_tcp_listeners[i].in_use = 0;
      emoon_tcp_listeners[i].id = 0;
      return 0;
    }
  }
  return -1;
}

/*
 * Block in poll() until one of the caller-supplied file descriptors (packed as
 * little-endian int32 values in `packed_fds`) becomes readable, the background
 * HTTP wake pipe fires, or `timeout_ms` elapses. Returns the number of caller
 * descriptors with a ready/error condition (0 on timeout or wake-only), or -1
 * when poll() fails. The wake pipe is always drained before returning.
 */
int32_t emoon_ffi_wait_io(moonbit_bytes_t packed_fds, int32_t count,
                          int32_t timeout_ms) {
  if (count < 0) count = 0;
  if (count > 256) count = 256;
  struct pollfd pfds[257];
  int n = 0;
  if (packed_fds != NULL) {
    for (int i = 0; i < count; i++) {
      int32_t fd = 0;
      memcpy(&fd, packed_fds + (size_t)i * 4, 4);
      if (fd < 3) continue;
      pfds[n].fd = fd;
      pfds[n].events = POLLIN;
      pfds[n].revents = 0;
      n++;
    }
  }
  int wake_index = -1;
  int wake_fd = emoon_ffi_http_wake_fd();
  if (wake_fd >= 3) {
    wake_index = n;
    pfds[n].fd = wake_fd;
    pfds[n].events = POLLIN;
    pfds[n].revents = 0;
    n++;
  }
  if (n == 0) {
    if (timeout_ms > 0) emoon_ffi_sleep_ms(timeout_ms);
    return 0;
  }
  int wait_ms = timeout_ms < 0 ? 0 : timeout_ms;
  int pr = poll(pfds, (nfds_t)n, wait_ms);
  if (pr < 0) {
    if (errno == EINTR) return 0;
    return -1;
  }
  int ready_user = 0;
  for (int i = 0; i < n; i++) {
    if (i == wake_index) continue;
    if (pfds[i].revents != 0) ready_user++;
  }
  if (wake_index >= 0 && (pfds[wake_index].revents & POLLIN) != 0) {
    emoon_ffi_http_wake_drain();
  }
  return ready_user;
}

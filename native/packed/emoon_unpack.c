#include "emoon_unpack.h"

#include <zstd.h>
#include <openssl/evp.h>

#include <dirent.h>
#include <elf.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <time.h>
#include <unistd.h>

#define FOOTER_LENGTH 160U
#define MANIFEST_HEADER_LENGTH 24U
#define MANIFEST_ENTRY_FIXED_LENGTH 64U
#define FORMAT_VERSION 1U
#define MAX_MANIFEST_LENGTH (128ULL * 1024ULL * 1024ULL)
#define MAX_ENTRY_COUNT 1000000ULL
#define MAX_PATH_LENGTH 4096U
#define MAX_PATH_DEPTH 128U
#define SHA256_LEN 32U

static const uint8_t kFooterMagic[8] = {'E', 'M', 'O', 'O', 'N', 'P', 'C', 'K'};
static const uint8_t kManifestMagic[8] = {'E', 'M', 'O', 'O', 'N', 'M', 'F', '1'};
static const uint8_t kZstdMagic[4] = {0x28, 0xb5, 0x2f, 0xfd};

typedef struct {
  uint8_t bytes[SHA256_LEN];
} Sha256Digest;

typedef struct {
  char* path;
  size_t path_len;
  uint64_t size;
  bool executable;
  Sha256Digest sha256;
  uint64_t compressed_offset;
  uint64_t compressed_length;
} ManifestEntry;

typedef struct {
  uint64_t payload_offset;
  uint64_t payload_length;
  uint64_t manifest_offset;
  uint64_t manifest_length;
  Sha256Digest payload_sha256;
  Sha256Digest manifest_sha256;
  uint64_t entry_count;
} Footer;

typedef struct {
  Footer footer;
  ManifestEntry* entries;
  size_t entry_count;
} Container;

typedef enum {
  LOAD_ABSENT = 0,
  LOAD_INVALID = 1,
  LOAD_OK = 2
} LoadResult;

/* ---------- Timing & Perf Trace ---------- */

static double monotonic_ms(void) {
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
    return 0.0;
  }
  return (double)ts.tv_sec * 1000.0 + (double)ts.tv_nsec / 1000000.0;
}

static void perf_trace(const char* phase, double dur_ms, const char* extra) {
  const char* target = getenv("EMOON_PERF_TRACE");
  if (target == NULL || target[0] == '\0') {
    return;
  }
  char line[1024];
  int n = 0;
  if (extra == NULL || extra[0] == '\0') {
    n = snprintf(line, sizeof(line),
                 "{\"pid\":%ld,\"ts_ms\":%.3f,\"phase\":\"%s\",\"dur_ms\":%.3f}\n",
                 (long)getpid(), monotonic_ms(), phase, dur_ms);
  } else {
    n = snprintf(line, sizeof(line),
                 "{\"pid\":%ld,\"ts_ms\":%.3f,\"phase\":\"%s\",\"dur_ms\":%.3f,%s}\n",
                 (long)getpid(), monotonic_ms(), phase, dur_ms, extra);
  }
  if (n <= 0) {
    return;
  }
  size_t len = (size_t)(n < (int)sizeof(line) ? n : (int)sizeof(line) - 1);
  if (strcmp(target, "stderr") == 0) {
    ssize_t ignored = write(STDERR_FILENO, line, len);
    (void)ignored;
    return;
  }
  int fd = open(target, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0600);
  if (fd >= 0) {
    ssize_t ignored = write(fd, line, len);
    (void)ignored;
    close(fd);
  }
}

/* ---------- Little-Endian & Overflow Helpers ---------- */

static uint32_t read_u32le(const uint8_t* in) {
  return (uint32_t)in[0] | ((uint32_t)in[1] << 8U) |
         ((uint32_t)in[2] << 16U) | ((uint32_t)in[3] << 24U);
}

static uint64_t read_u64le(const uint8_t* in) {
  uint64_t value = 0;
  for (unsigned int i = 0; i < 8; ++i) {
    value |= (uint64_t)in[i] << (i * 8U);
  }
  return value;
}

static bool checked_add_u64(uint64_t a, uint64_t b, uint64_t* result) {
  if (a > UINT64_MAX - b) {
    return false;
  }
  *result = a + b;
  return true;
}

static bool digest_equal(const Sha256Digest* a, const Sha256Digest* b) {
  uint8_t diff = 0;
  for (size_t i = 0; i < SHA256_LEN; ++i) {
    diff |= (uint8_t)(a->bytes[i] ^ b->bytes[i]);
  }
  return diff == 0;
}

static void hex_digest(const Sha256Digest* digest, char out[65]) {
  static const char digits[] = "0123456789abcdef";
  for (size_t i = 0; i < SHA256_LEN; ++i) {
    out[i * 2] = digits[digest->bytes[i] >> 4U];
    out[i * 2 + 1] = digits[digest->bytes[i] & 0x0fU];
  }
  out[64] = '\0';
}

/* ---------- OpenSSL EVP SHA-256 ---------- */

typedef struct {
  EVP_MD_CTX* ctx;
  bool finalized;
} Sha256Stream;

static bool sha256_stream_init(Sha256Stream* s) {
  s->ctx = EVP_MD_CTX_new();
  s->finalized = false;
  if (s->ctx == NULL) {
    return false;
  }
  if (EVP_DigestInit_ex(s->ctx, EVP_sha256(), NULL) != 1) {
    EVP_MD_CTX_free(s->ctx);
    s->ctx = NULL;
    return false;
  }
  return true;
}

static void sha256_stream_destroy(Sha256Stream* s) {
  if (s->ctx != NULL) {
    EVP_MD_CTX_free(s->ctx);
    s->ctx = NULL;
  }
  s->finalized = false;
}

static bool sha256_stream_reset(Sha256Stream* s) {
  if (s->ctx == NULL) {
    s->ctx = EVP_MD_CTX_new();
    if (s->ctx == NULL) {
      return false;
    }
  }
  if (EVP_DigestInit_ex(s->ctx, EVP_sha256(), NULL) != 1) {
    return false;
  }
  s->finalized = false;
  return true;
}

static bool sha256_stream_update(Sha256Stream* s, const void* data, size_t size) {
  if (s->ctx == NULL || s->finalized) {
    return false;
  }
  if (size == 0) {
    return true;
  }
  return EVP_DigestUpdate(s->ctx, data, size) == 1;
}

static bool sha256_stream_finish(Sha256Stream* s, Sha256Digest* out) {
  if (s->ctx == NULL || s->finalized || out == NULL) {
    return false;
  }
  unsigned int len = 0;
  if (EVP_DigestFinal_ex(s->ctx, out->bytes, &len) != 1 || len != SHA256_LEN) {
    return false;
  }
  s->finalized = true;
  return true;
}

static bool sha256_bytes(const void* data, size_t size, Sha256Digest* out) {
  Sha256Stream s;
  if (!sha256_stream_init(&s)) {
    return false;
  }
  bool ok = sha256_stream_update(&s, data, size) && sha256_stream_finish(&s, out);
  sha256_stream_destroy(&s);
  return ok;
}

static bool sha256_fd_range_with_scratch(int fd,
                                         uint64_t offset,
                                         uint64_t length,
                                         Sha256Stream* stream,
                                         uint8_t* buffer,
                                         size_t buffer_size,
                                         Sha256Digest* out) {
  if (stream == NULL || buffer == NULL || buffer_size == 0 || out == NULL) {
    return false;
  }
  if (!sha256_stream_reset(stream)) {
    return false;
  }
#if defined(POSIX_FADV_SEQUENTIAL)
  if (length >= 256U * 1024U) {
    (void)posix_fadvise(fd, (off_t)offset, (off_t)length, POSIX_FADV_SEQUENTIAL);
  }
#endif
  uint64_t pos = offset;
  uint64_t rem = length;
  while (rem > 0) {
    if (pos > (uint64_t)INT64_MAX) {
      return false;
    }
    size_t wanted = rem < (uint64_t)buffer_size ? (size_t)rem : buffer_size;
    ssize_t count;
    do {
      count = pread(fd, buffer, wanted, (off_t)pos);
    } while (count < 0 && errno == EINTR);
    if (count <= 0) {
      return false;
    }
    if (!sha256_stream_update(stream, buffer, (size_t)count)) {
      return false;
    }
    pos += (uint64_t)count;
    rem -= (uint64_t)count;
  }
  return sha256_stream_finish(stream, out);
}

static bool sha256_fd_range(int fd, uint64_t offset, uint64_t length, Sha256Digest* out) {
  Sha256Stream stream;
  if (!sha256_stream_init(&stream)) {
    return false;
  }
  size_t buf_size = length >= 256U * 1024U ? 256U * 1024U : 64U * 1024U;
  uint8_t* buf = (uint8_t*)malloc(buf_size);
  if (buf == NULL) {
    sha256_stream_destroy(&stream);
    return false;
  }
  bool ok = sha256_fd_range_with_scratch(fd, offset, length, &stream, buf, buf_size, out);
  free(buf);
  sha256_stream_destroy(&stream);
  return ok;
}

/* ---------- Low-Level I/O ---------- */

static bool write_all(int fd, const void* data, size_t size) {
  const uint8_t* bytes = (const uint8_t*)data;
  size_t written = 0;
  while (written < size) {
    ssize_t count;
    do {
      count = write(fd, bytes + written, size - written);
    } while (count < 0 && errno == EINTR);
    if (count <= 0) {
      return false;
    }
    written += (size_t)count;
  }
  return true;
}

static bool pread_all(int fd, void* data, size_t size, uint64_t offset) {
  uint8_t* bytes = (uint8_t*)data;
  size_t completed = 0;
  while (completed < size) {
    if (offset > (uint64_t)INT64_MAX) {
      return false;
    }
    ssize_t count;
    do {
      count = pread(fd, bytes + completed, size - completed, (off_t)offset);
    } while (count < 0 && errno == EINTR);
    if (count <= 0) {
      return false;
    }
    completed += (size_t)count;
    offset += (uint64_t)count;
  }
  return true;
}

static bool fsync_fd(int fd) {
  int rc;
  do {
    rc = fsync(fd);
  } while (rc != 0 && errno == EINTR);
  return rc == 0;
}

static bool is_fd_pressure(int err) {
  return err == EMFILE || err == ENFILE;
}

/* ---------- String Hash Set (Open Addressing) ---------- */

typedef struct {
  char** slots;
  size_t capacity;
  size_t count;
  bool owns_strings;
} StrSet;

static uint64_t fnv1a_str(const char* s, size_t len) {
  uint64_t h = 14695981039346656037ULL;
  for (size_t i = 0; i < len; ++i) {
    h ^= (uint8_t)s[i];
    h *= 1099511628211ULL;
  }
  return h;
}

static bool strset_init(StrSet* set, size_t initial_hint, bool owns_strings) {
  size_t cap = 32;
  while (cap < initial_hint * 2 && cap < (SIZE_MAX / 2)) {
    cap <<= 1;
  }
  set->slots = (char**)calloc(cap, sizeof(char*));
  if (set->slots == NULL) {
    set->capacity = 0;
    set->count = 0;
    set->owns_strings = owns_strings;
    return false;
  }
  set->capacity = cap;
  set->count = 0;
  set->owns_strings = owns_strings;
  return true;
}

static void strset_destroy(StrSet* set) {
  if (set->slots != NULL) {
    if (set->owns_strings) {
      for (size_t i = 0; i < set->capacity; ++i) {
        free(set->slots[i]);
      }
    }
    free(set->slots);
    set->slots = NULL;
  }
  set->capacity = 0;
  set->count = 0;
}

static bool strset_grow(StrSet* set) {
  if (set->capacity > SIZE_MAX / 2) {
    return false;
  }
  size_t new_cap = set->capacity * 2;
  char** new_slots = (char**)calloc(new_cap, sizeof(char*));
  if (new_slots == NULL) {
    return false;
  }
  size_t mask = new_cap - 1;
  for (size_t i = 0; i < set->capacity; ++i) {
    char* s = set->slots[i];
    if (s == NULL) {
      continue;
    }
    size_t idx = (size_t)(fnv1a_str(s, strlen(s)) & mask);
    while (new_slots[idx] != NULL) {
      idx = (idx + 1) & mask;
    }
    new_slots[idx] = s;
  }
  free(set->slots);
  set->slots = new_slots;
  set->capacity = new_cap;
  return true;
}

static bool strset_contains(const StrSet* set, const char* s) {
  if (set->capacity == 0) {
    return false;
  }
  size_t len = strlen(s);
  size_t mask = set->capacity - 1;
  size_t idx = (size_t)(fnv1a_str(s, len) & mask);
  while (set->slots[idx] != NULL) {
    if (strcmp(set->slots[idx], s) == 0) {
      return true;
    }
    idx = (idx + 1) & mask;
  }
  return false;
}

static bool strset_insert_borrowed(StrSet* set, char* s) {
  if ((set->count + 1) * 2 > set->capacity) {
    if (!strset_grow(set)) {
      return false;
    }
  }
  size_t len = strlen(s);
  size_t mask = set->capacity - 1;
  size_t idx = (size_t)(fnv1a_str(s, len) & mask);
  while (set->slots[idx] != NULL) {
    if (strcmp(set->slots[idx], s) == 0) {
      return true;
    }
    idx = (idx + 1) & mask;
  }
  set->slots[idx] = s;
  set->count++;
  return true;
}

static bool strset_insert_copy(StrSet* set, const char* s, size_t len) {
  if ((set->count + 1) * 2 > set->capacity) {
    if (!strset_grow(set)) {
      return false;
    }
  }
  size_t mask = set->capacity - 1;
  size_t idx = (size_t)(fnv1a_str(s, len) & mask);
  while (set->slots[idx] != NULL) {
    if (strlen(set->slots[idx]) == len && memcmp(set->slots[idx], s, len) == 0) {
      return true;
    }
    idx = (idx + 1) & mask;
  }
  char* copy = (char*)malloc(len + 1);
  if (copy == NULL) {
    return false;
  }
  memcpy(copy, s, len);
  copy[len] = '\0';
  set->slots[idx] = copy;
  set->count++;
  return true;
}

/* ---------- Format Validation & Decoding ---------- */

static bool valid_relative_path(const char* path, size_t len) {
  if (path == NULL || len == 0 || len > MAX_PATH_LENGTH) {
    return false;
  }
  if (path[0] == '/' || path[len - 1] == '/') {
    return false;
  }
  uint64_t depth = 0;
  size_t comp_start = 0;
  for (size_t i = 0; i <= len; ++i) {
    bool at_end = (i == len);
    char ch = at_end ? '/' : path[i];
    if (!at_end && ch == '\0') {
      return false;
    }
    if (ch != '/') {
      continue;
    }
    size_t comp_len = i - comp_start;
    depth++;
    if (comp_len == 0 || comp_len > 255U) {
      return false;
    }
    if ((comp_len == 1 && path[comp_start] == '.') ||
        (comp_len == 2 && path[comp_start] == '.' && path[comp_start + 1] == '.')) {
      return false;
    }
    comp_start = i + 1;
  }
  return depth <= MAX_PATH_DEPTH;
}

static int compare_path_bytewise(const char* a, size_t a_len, const char* b, size_t b_len) {
  size_t common = a_len < b_len ? a_len : b_len;
  for (size_t i = 0; i < common; ++i) {
    uint8_t left = (uint8_t)a[i];
    uint8_t right = (uint8_t)b[i];
    if (left != right) {
      return left < right ? -1 : 1;
    }
  }
  if (a_len == b_len) {
    return 0;
  }
  return a_len < b_len ? -1 : 1;
}

static void container_destroy(Container* c) {
  if (c->entries != NULL) {
    for (size_t i = 0; i < c->entry_count; ++i) {
      free(c->entries[i].path);
    }
    free(c->entries);
    c->entries = NULL;
  }
  c->entry_count = 0;
}

static bool decode_footer(const uint8_t bytes[FOOTER_LENGTH], Footer* footer) {
  if (footer == NULL) {
    return false;
  }
  if (memcmp(bytes, kFooterMagic, 8) != 0) {
    return false;
  }
  Sha256Digest expected_checksum;
  if (!sha256_bytes(bytes, 128, &expected_checksum)) {
    return false;
  }
  Sha256Digest actual_checksum;
  memcpy(actual_checksum.bytes, bytes + 128, SHA256_LEN);
  if (!digest_equal(&expected_checksum, &actual_checksum)) {
    return false;
  }
  if (read_u32le(bytes + 8) != FORMAT_VERSION) {
    return false;
  }
  if (read_u32le(bytes + 12) != FOOTER_LENGTH) {
    return false;
  }
  if (read_u64le(bytes + 120) != 0) {
    return false;
  }
  footer->payload_offset = read_u64le(bytes + 16);
  footer->payload_length = read_u64le(bytes + 24);
  footer->manifest_offset = read_u64le(bytes + 32);
  footer->manifest_length = read_u64le(bytes + 40);
  memcpy(footer->payload_sha256.bytes, bytes + 48, SHA256_LEN);
  memcpy(footer->manifest_sha256.bytes, bytes + 80, SHA256_LEN);
  footer->entry_count = read_u64le(bytes + 112);
  if (footer->entry_count > MAX_ENTRY_COUNT) {
    return false;
  }
  return true;
}

static bool validate_footer_geometry(const Footer* footer, uint64_t file_size) {
  if (file_size < FOOTER_LENGTH) {
    return false;
  }
  if (footer->payload_offset == 0) {
    return false;
  }
  if (footer->manifest_length == 0 || footer->manifest_length > MAX_MANIFEST_LENGTH) {
    return false;
  }
  uint64_t payload_end = 0;
  uint64_t manifest_end = 0;
  uint64_t footer_end = 0;
  if (!checked_add_u64(footer->payload_offset, footer->payload_length, &payload_end) ||
      !checked_add_u64(footer->manifest_offset, footer->manifest_length, &manifest_end) ||
      !checked_add_u64(manifest_end, FOOTER_LENGTH, &footer_end)) {
    return false;
  }
  if (footer->manifest_offset != payload_end) {
    return false;
  }
  if (footer_end != file_size) {
    return false;
  }
  if (footer->payload_offset >= footer->manifest_offset && footer->payload_length != 0) {
    return false;
  }
  return true;
}

static bool validate_manifest_entries(const ManifestEntry* entries,
                                      size_t count,
                                      uint64_t payload_length) {
  if ((uint64_t)count > MAX_ENTRY_COUNT) {
    return false;
  }
  uint64_t expected_offset = 0;
  for (size_t i = 0; i < count; ++i) {
    const ManifestEntry* e = &entries[i];
    if (!valid_relative_path(e->path, e->path_len)) {
      return false;
    }
    if (i > 0) {
      const ManifestEntry* prev = &entries[i - 1];
      if (compare_path_bytewise(prev->path, prev->path_len, e->path, e->path_len) >= 0) {
        return false;
      }
    }
    if (e->compressed_length < 4) {
      return false;
    }
    if (e->compressed_offset != expected_offset) {
      return false;
    }
    if (!checked_add_u64(expected_offset, e->compressed_length, &expected_offset)) {
      return false;
    }
  }
  return expected_offset == payload_length;
}

static bool decode_manifest(const uint8_t* bytes,
                            size_t size,
                            uint64_t payload_length,
                            uint64_t expected_entry_count,
                            ManifestEntry** out_entries,
                            size_t* out_count) {
  *out_entries = NULL;
  *out_count = 0;
  if (size < MANIFEST_HEADER_LENGTH || (uint64_t)size > MAX_MANIFEST_LENGTH) {
    return false;
  }
  if (memcmp(bytes, kManifestMagic, 8) != 0) {
    return false;
  }
  if (read_u32le(bytes + 8) != FORMAT_VERSION) {
    return false;
  }
  if (read_u32le(bytes + 12) != 0) {
    return false;
  }
  uint64_t count_u64 = read_u64le(bytes + 16);
  if (count_u64 != expected_entry_count || count_u64 > MAX_ENTRY_COUNT ||
      count_u64 > (uint64_t)(SIZE_MAX / sizeof(ManifestEntry))) {
    return false;
  }
  size_t count = (size_t)count_u64;
  ManifestEntry* entries = NULL;
  if (count > 0) {
    entries = (ManifestEntry*)calloc(count, sizeof(ManifestEntry));
    if (entries == NULL) {
      return false;
    }
  }

  size_t pos = MANIFEST_HEADER_LENGTH;
  for (size_t i = 0; i < count; ++i) {
    if (size - pos < MANIFEST_ENTRY_FIXED_LENGTH) {
      goto fail;
    }
    const uint8_t* fixed = bytes + pos;
    uint32_t path_len = read_u32le(fixed);
    uint32_t executable = read_u32le(fixed + 4);
    if (executable > 1U) {
      goto fail;
    }
    entries[i].executable = (executable != 0);
    entries[i].size = read_u64le(fixed + 8);
    entries[i].compressed_offset = read_u64le(fixed + 16);
    entries[i].compressed_length = read_u64le(fixed + 24);
    memcpy(entries[i].sha256.bytes, fixed + 32, SHA256_LEN);
    pos += MANIFEST_ENTRY_FIXED_LENGTH;

    if (path_len == 0 || path_len > MAX_PATH_LENGTH) {
      goto fail;
    }
    if ((uint64_t)(size - pos) < (uint64_t)path_len) {
      goto fail;
    }
    entries[i].path = (char*)malloc((size_t)path_len + 1);
    if (entries[i].path == NULL) {
      goto fail;
    }
    memcpy(entries[i].path, bytes + pos, path_len);
    entries[i].path[path_len] = '\0';
    entries[i].path_len = path_len;
    pos += path_len;
  }

  if (pos != size) {
    goto fail;
  }
  if (!validate_manifest_entries(entries, count, payload_length)) {
    goto fail;
  }
  *out_entries = entries;
  *out_count = count;
  return true;

fail:
  if (entries != NULL) {
    for (size_t i = 0; i < count; ++i) {
      free(entries[i].path);
    }
    free(entries);
  }
  return false;
}

static LoadResult load_container(int executable_fd, Container* container) {
  memset(container, 0, sizeof(*container));
  struct stat st;
  if (fstat(executable_fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size < 0) {
    return LOAD_INVALID;
  }
  uint64_t file_size = (uint64_t)st.st_size;
  if (file_size < FOOTER_LENGTH) {
    return LOAD_ABSENT;
  }

  uint8_t footer_bytes[FOOTER_LENGTH];
  if (!pread_all(executable_fd, footer_bytes, FOOTER_LENGTH, file_size - FOOTER_LENGTH)) {
    return LOAD_INVALID;
  }
  if (memcmp(footer_bytes, kFooterMagic, 8) != 0) {
    /* Bare Linux ELF64 check: never treat a damaged overlay as bare runtime. */
    Elf64_Ehdr elf;
    if (!pread_all(executable_fd, &elf, sizeof(elf), 0) ||
        memcmp(elf.e_ident, ELFMAG, SELFMAG) != 0 ||
        elf.e_ident[EI_CLASS] != ELFCLASS64 ||
        elf.e_ident[EI_DATA] != ELFDATA2LSB ||
        elf.e_shentsize != sizeof(Elf64_Shdr) ||
        elf.e_shnum == 0 ||
        elf.e_shoff > file_size ||
        file_size - elf.e_shoff != (uint64_t)sizeof(Elf64_Shdr) * (uint64_t)elf.e_shnum) {
      return LOAD_INVALID;
    }
    return LOAD_ABSENT;
  }

  if (!decode_footer(footer_bytes, &container->footer) ||
      !validate_footer_geometry(&container->footer, file_size)) {
    return LOAD_INVALID;
  }
  if (container->footer.manifest_length > (uint64_t)SIZE_MAX) {
    return LOAD_INVALID;
  }

  size_t mlen = (size_t)container->footer.manifest_length;
  uint8_t* manifest_bytes = (uint8_t*)malloc(mlen);
  if (manifest_bytes == NULL) {
    return LOAD_INVALID;
  }
  if (!pread_all(executable_fd, manifest_bytes, mlen, container->footer.manifest_offset)) {
    free(manifest_bytes);
    return LOAD_INVALID;
  }
  Sha256Digest manifest_hash;
  if (!sha256_bytes(manifest_bytes, mlen, &manifest_hash) ||
      !digest_equal(&manifest_hash, &container->footer.manifest_sha256)) {
    free(manifest_bytes);
    return LOAD_INVALID;
  }
  bool ok = decode_manifest(manifest_bytes, mlen, container->footer.payload_length,
                            container->footer.entry_count,
                            &container->entries, &container->entry_count);
  free(manifest_bytes);
  return ok ? LOAD_OK : LOAD_INVALID;
}

/* ---------- Path Normalization & Directory Helpers ---------- */

static bool normalize_absolute_path(const char* input, char* out, size_t out_cap) {
  if (input == NULL || input[0] != '/' || out == NULL || out_cap < 2) {
    return false;
  }
  size_t len = strlen(input);
  size_t out_pos = 0;
  size_t pos = 0;
  while (pos < len) {
    while (pos < len && input[pos] == '/') {
      pos++;
    }
    size_t start = pos;
    while (pos < len && input[pos] != '/') {
      pos++;
    }
    size_t comp_len = pos - start;
    if (comp_len == 0) {
      continue;
    }
    if ((comp_len == 1 && input[start] == '.') ||
        (comp_len == 2 && input[start] == '.' && input[start + 1] == '.')) {
      return false;
    }
    if (out_pos + 1 + comp_len + 1 > out_cap) {
      return false;
    }
    out[out_pos++] = '/';
    memcpy(out + out_pos, input + start, comp_len);
    out_pos += comp_len;
  }
  if (out_pos == 0) {
    out[0] = '/';
    out[1] = '\0';
  } else {
    out[out_pos] = '\0';
  }
  return true;
}

static bool cache_base_from_environment(char* out, size_t out_cap) {
  const char* xdg = getenv("XDG_CACHE_HOME");
  if (xdg != NULL && xdg[0] != '\0') {
    return normalize_absolute_path(xdg, out, out_cap);
  }
  const char* home = getenv("HOME");
  if (home == NULL || home[0] == '\0') {
    return false;
  }
  size_t home_len = strlen(home);
  if (home_len + 8 >= out_cap) {
    return false;
  }
  char combined[MAX_PATH_LENGTH + 16];
  if (home_len + 8 >= sizeof(combined)) {
    return false;
  }
  memcpy(combined, home, home_len);
  memcpy(combined + home_len, "/.cache", 8);
  return normalize_absolute_path(combined, out, out_cap);
}

static int open_absolute_directory_no_symlinks(const char* path) {
  char normalized[MAX_PATH_LENGTH + 1];
  if (!normalize_absolute_path(path, normalized, sizeof(normalized))) {
    return -1;
  }
  int current = open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
  if (current < 0) {
    return -1;
  }
  if (normalized[1] == '\0') {
    return current;
  }
  const char* p = normalized + 1;
  while (*p != '\0') {
    const char* slash = strchr(p, '/');
    size_t comp_len = slash != NULL ? (size_t)(slash - p) : strlen(p);
    if (comp_len == 0 || comp_len > 255U) {
      close(current);
      return -1;
    }
    char comp[256];
    memcpy(comp, p, comp_len);
    comp[comp_len] = '\0';
    int next = openat(current, comp, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (next < 0 && errno == ENOENT) {
      if (mkdirat(current, comp, 0700) != 0 && errno != EEXIST) {
        close(current);
        return -1;
      }
      next = openat(current, comp, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    }
    if (next < 0) {
      close(current);
      return -1;
    }
    close(current);
    current = next;
    if (slash == NULL) {
      break;
    }
    p = slash + 1;
  }
  return current;
}

static bool verify_private_directory_fd(int fd) {
  struct stat st;
  if (fstat(fd, &st) != 0 || !S_ISDIR(st.st_mode) || st.st_uid != geteuid()) {
    return false;
  }
  if ((st.st_mode & 0777) != 0700 && fchmod(fd, 0700) != 0) {
    return false;
  }
  return true;
}

static int ensure_private_child_directory(int parent_fd, const char* name) {
  for (int attempt = 0; attempt < 4; ++attempt) {
    int fd = openat(parent_fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (fd >= 0) {
      if (!verify_private_directory_fd(fd)) {
        close(fd);
        return -1;
      }
      return fd;
    }
    int open_err = errno;
    if (open_err == ENOENT) {
      if (mkdirat(parent_fd, name, 0700) != 0 && errno != EEXIST) {
        return -1;
      }
      if (!fsync_fd(parent_fd)) {
        return -1;
      }
      continue;
    }
    if (open_err == ELOOP || open_err == ENOTDIR) {
      if (unlinkat(parent_fd, name, 0) != 0) {
        return -1;
      }
      if (!fsync_fd(parent_fd)) {
        return -1;
      }
      continue;
    }
    return -1;
  }
  return -1;
}

typedef struct {
  char** items;
  size_t count;
  size_t cap;
} StrVec;

static void strvec_destroy(StrVec* v) {
  if (v->items != NULL) {
    for (size_t i = 0; i < v->count; ++i) {
      free(v->items[i]);
    }
    free(v->items);
    v->items = NULL;
  }
  v->count = 0;
  v->cap = 0;
}

static bool strvec_push(StrVec* v, const char* s) {
  if (v->count == v->cap) {
    size_t new_cap = v->cap == 0 ? 16 : v->cap * 2;
    if (new_cap > SIZE_MAX / sizeof(char*)) {
      return false;
    }
    char** next = (char**)realloc(v->items, new_cap * sizeof(char*));
    if (next == NULL) {
      return false;
    }
    v->items = next;
    v->cap = new_cap;
  }
  size_t len = strlen(s);
  char* copy = (char*)malloc(len + 1);
  if (copy == NULL) {
    return false;
  }
  memcpy(copy, s, len + 1);
  v->items[v->count++] = copy;
  return true;
}

static bool remove_tree_at(int parent_fd, const char* name, unsigned int depth) {
  if (depth > MAX_PATH_DEPTH + 8U) {
    return false;
  }
  struct stat st;
  if (fstatat(parent_fd, name, &st, AT_SYMLINK_NOFOLLOW) != 0) {
    return errno == ENOENT;
  }
  if (!S_ISDIR(st.st_mode)) {
    return unlinkat(parent_fd, name, 0) == 0 || errno == ENOENT;
  }
  int dir_fd = openat(parent_fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
  if (dir_fd < 0) {
    return unlinkat(parent_fd, name, 0) == 0 || errno == ENOENT;
  }
  int dup_fd = fcntl(dir_fd, F_DUPFD_CLOEXEC, 3);
  if (dup_fd < 0) {
    close(dir_fd);
    return false;
  }
  DIR* stream = fdopendir(dup_fd);
  if (stream == NULL) {
    close(dup_fd);
    close(dir_fd);
    return false;
  }
  bool ok = true;
  StrVec children = {NULL, 0, 0};
  for (;;) {
    errno = 0;
    struct dirent* item = readdir(stream);
    if (item == NULL) {
      if (errno != 0) {
        ok = false;
      }
      break;
    }
    if (strcmp(item->d_name, ".") == 0 || strcmp(item->d_name, "..") == 0) {
      continue;
    }
    if (!strvec_push(&children, item->d_name)) {
      ok = false;
      break;
    }
  }
  closedir(stream);
  if (ok) {
    for (size_t i = 0; i < children.count; ++i) {
      if (!remove_tree_at(dir_fd, children.items[i], depth + 1)) {
        ok = false;
        break;
      }
    }
  }
  strvec_destroy(&children);
  close(dir_fd);
  if (!ok) {
    return false;
  }
  return unlinkat(parent_fd, name, AT_REMOVEDIR) == 0 || errno == ENOENT;
}

static void random_token_hex(char out[17]) {
  static const char digits[] = "0123456789abcdef";
  uint64_t val = 0;
  int rfd = open("/dev/urandom", O_RDONLY | O_CLOEXEC);
  bool got = false;
  if (rfd >= 0) {
    ssize_t n = read(rfd, &val, sizeof(val));
    close(rfd);
    got = (n == (ssize_t)sizeof(val));
  }
  if (!got) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    val = ((uint64_t)ts.tv_sec * 1000000000ULL + (uint64_t)ts.tv_nsec) ^
          ((uint64_t)getpid() << 32U);
    val ^= val >> 33;
    val *= 0xff51afd7ed558ccdULL;
    val ^= val >> 33;
  }
  for (int i = 15; i >= 0; --i) {
    out[i] = digits[val & 0x0fU];
    val >>= 4U;
  }
  out[16] = '\0';
}

/* ---------- Fsync Batch ---------- */

typedef struct {
  int* fds;
  size_t count;
  size_t capacity;
} FsyncBatch;

static size_t initial_fsync_batch_capacity(void) {
  const size_t desired = 64;
  struct rlimit limit;
  if (getrlimit(RLIMIT_NOFILE, &limit) != 0 || limit.rlim_cur == RLIM_INFINITY) {
    return desired;
  }
  const rlim_t reserved = 32;
  if (limit.rlim_cur <= reserved) {
    return 1;
  }
  rlim_t avail = limit.rlim_cur - reserved;
  return avail < (rlim_t)desired ? (size_t)avail : desired;
}

static bool fsync_batch_init(FsyncBatch* b, size_t capacity) {
  if (capacity < 1) {
    capacity = 1;
  }
  b->fds = (int*)malloc(capacity * sizeof(int));
  if (b->fds == NULL) {
    b->count = 0;
    b->capacity = 0;
    return false;
  }
  b->count = 0;
  b->capacity = capacity;
  return true;
}

static void fsync_batch_clear(FsyncBatch* b) {
  for (size_t i = 0; i < b->count; ++i) {
    if (b->fds[i] >= 0) {
      close(b->fds[i]);
    }
  }
  b->count = 0;
}

static void fsync_batch_destroy(FsyncBatch* b) {
  fsync_batch_clear(b);
  free(b->fds);
  b->fds = NULL;
  b->capacity = 0;
}

static bool fsync_batch_flush(FsyncBatch* b) {
  bool ok = true;
  for (size_t i = 0; i < b->count; ++i) {
    if (ok && !fsync_fd(b->fds[i])) {
      ok = false;
    }
    close(b->fds[i]);
  }
  b->count = 0;
  return ok;
}

static void fsync_batch_reduce(FsyncBatch* b) {
  if (b->capacity > 1) {
    b->capacity /= 2;
  }
}

static bool fsync_batch_add(FsyncBatch* b, int fd) {
  b->fds[b->count++] = fd;
  if (b->count < b->capacity) {
    return true;
  }
  return fsync_batch_flush(b);
}

/* ---------- SingleDirFdCache & Path Splitting ---------- */

static void split_dir_and_leaf(const char* path,
                               size_t path_len,
                               const char** dir_out,
                               size_t* dir_len_out,
                               const char** leaf_out) {
  const char* slash = NULL;
  for (size_t i = path_len; i > 0; --i) {
    if (path[i - 1] == '/') {
      slash = path + (i - 1);
      break;
    }
  }
  if (slash == NULL) {
    *dir_out = "";
    *dir_len_out = 0;
    *leaf_out = path;
  } else {
    *dir_out = path;
    *dir_len_out = (size_t)(slash - path);
    *leaf_out = slash + 1;
  }
}

static int open_existing_dir_no_symlinks(int root_fd,
                                         const char* dir_path,
                                         size_t dir_len,
                                         bool* fd_pressure) {
  if (fd_pressure != NULL) {
    *fd_pressure = false;
  }
  int current = fcntl(root_fd, F_DUPFD_CLOEXEC, 3);
  if (current < 0) {
    if (fd_pressure != NULL) {
      *fd_pressure = is_fd_pressure(errno);
    }
    return -1;
  }
  if (dir_len == 0) {
    return current;
  }
  size_t pos = 0;
  while (pos < dir_len) {
    size_t start = pos;
    while (pos < dir_len && dir_path[pos] != '/') {
      pos++;
    }
    size_t comp_len = pos - start;
    if (comp_len == 0 || comp_len > 255U) {
      close(current);
      return -1;
    }
    char comp[256];
    memcpy(comp, dir_path + start, comp_len);
    comp[comp_len] = '\0';
    int next = openat(current, comp, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (next < 0) {
      if (fd_pressure != NULL) {
        *fd_pressure = is_fd_pressure(errno);
      }
      close(current);
      return -1;
    }
    close(current);
    current = next;
    if (pos < dir_len && dir_path[pos] == '/') {
      pos++;
    }
  }
  return current;
}

typedef struct {
  int root_fd;
  int cached_fd;
  char cached_path[MAX_PATH_LENGTH + 1];
  size_t cached_len;
} SingleDirFdCache;

static void dir_cache_init(SingleDirFdCache* c, int root_fd) {
  c->root_fd = root_fd;
  c->cached_fd = -1;
  c->cached_path[0] = '\0';
  c->cached_len = 0;
}

static void dir_cache_clear(SingleDirFdCache* c) {
  if (c->cached_fd >= 0) {
    close(c->cached_fd);
    c->cached_fd = -1;
  }
  c->cached_path[0] = '\0';
  c->cached_len = 0;
}

static int dir_cache_resolve(SingleDirFdCache* c,
                             const char* dir_path,
                             size_t dir_len,
                             bool* fd_pressure) {
  if (fd_pressure != NULL) {
    *fd_pressure = false;
  }
  if (dir_len == 0) {
    return c->root_fd;
  }
  if (c->cached_fd >= 0 && c->cached_len == dir_len &&
      memcmp(c->cached_path, dir_path, dir_len) == 0) {
    return c->cached_fd;
  }
  dir_cache_clear(c);
  if (dir_len > MAX_PATH_LENGTH) {
    return -1;
  }
  int fd = open_existing_dir_no_symlinks(c->root_fd, dir_path, dir_len, fd_pressure);
  if (fd < 0) {
    return -1;
  }
  memcpy(c->cached_path, dir_path, dir_len);
  c->cached_path[dir_len] = '\0';
  c->cached_len = dir_len;
  c->cached_fd = fd;
  return fd;
}

static size_t unpack_worker_count(size_t entry_count) {
  if (entry_count < 32) {
    return 1;
  }
  struct rlimit limit;
  if (getrlimit(RLIMIT_NOFILE, &limit) == 0 &&
      limit.rlim_cur != RLIM_INFINITY && limit.rlim_cur < 256) {
    return 1;
  }
  long hw = sysconf(_SC_NPROCESSORS_ONLN);
  size_t threads = hw > 0 ? (size_t)hw : 4;
  if (threads < 1) {
    threads = 1;
  }
  if (threads > 8) {
    threads = 8;
  }
  return threads;
}

/* ---------- Staging Directory Preparation & Fsync ---------- */

static int open_output_parent(int staging_fd, const char* dir_path, size_t dir_len) {
  int current = fcntl(staging_fd, F_DUPFD_CLOEXEC, 3);
  if (current < 0) {
    return -1;
  }
  if (dir_len == 0) {
    return current;
  }
  uid_t euid = geteuid();
  size_t pos = 0;
  while (pos < dir_len) {
    size_t start = pos;
    while (pos < dir_len && dir_path[pos] != '/') {
      pos++;
    }
    size_t comp_len = pos - start;
    if (comp_len == 0 || comp_len > 255U) {
      close(current);
      return -1;
    }
    char comp[256];
    memcpy(comp, dir_path + start, comp_len);
    comp[comp_len] = '\0';
    int next = openat(current, comp, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (next < 0 && errno == ENOENT) {
      if (mkdirat(current, comp, 0700) != 0 && errno != EEXIST) {
        close(current);
        return -1;
      }
      next = openat(current, comp, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    }
    if (next < 0) {
      close(current);
      return -1;
    }
    struct stat st;
    if (fstat(next, &st) != 0 || !S_ISDIR(st.st_mode) || st.st_uid != euid) {
      close(next);
      close(current);
      return -1;
    }
    if ((st.st_mode & 0777) != 0700 && fchmod(next, 0700) != 0) {
      close(next);
      close(current);
      return -1;
    }
    close(current);
    current = next;
    if (pos < dir_len && dir_path[pos] == '/') {
      pos++;
    }
  }
  return current;
}

static bool ensure_staging_directories(int staging_fd,
                                       const ManifestEntry* entries,
                                       size_t entry_count) {
  StrSet created;
  if (!strset_init(&created, entry_count / 8 + 16, true)) {
    return false;
  }
  char last_dir[MAX_PATH_LENGTH + 1];
  last_dir[0] = '\0';
  size_t last_dir_len = 0;
  bool ok = true;

  for (size_t i = 0; i < entry_count; ++i) {
    const char* dir = NULL;
    size_t dir_len = 0;
    const char* leaf = NULL;
    split_dir_and_leaf(entries[i].path, entries[i].path_len, &dir, &dir_len, &leaf);
    if (dir_len == 0) {
      continue;
    }
    if (dir_len == last_dir_len && memcmp(dir, last_dir, dir_len) == 0) {
      continue;
    }
    memcpy(last_dir, dir, dir_len);
    last_dir[dir_len] = '\0';
    last_dir_len = dir_len;

    if (strset_contains(&created, last_dir)) {
      continue;
    }
    int parent = open_output_parent(staging_fd, dir, dir_len);
    if (parent < 0) {
      ok = false;
      break;
    }
    close(parent);

    for (size_t p = 0; p < dir_len; ++p) {
      if (dir[p] == '/') {
        if (!strset_insert_copy(&created, dir, p)) {
          ok = false;
          break;
        }
      }
    }
    if (!ok || !strset_insert_copy(&created, dir, dir_len)) {
      ok = false;
      break;
    }
  }
  strset_destroy(&created);
  return ok;
}

static bool collect_directory_fsyncs(int directory_fd,
                                     FsyncBatch* sync_batch,
                                     unsigned int depth,
                                     bool* fd_pressure) {
  if (depth > MAX_PATH_DEPTH) {
    close(directory_fd);
    return false;
  }
  int dup_fd = fcntl(directory_fd, F_DUPFD_CLOEXEC, 3);
  if (dup_fd < 0) {
    *fd_pressure = is_fd_pressure(errno);
    close(directory_fd);
    return false;
  }
  DIR* stream = fdopendir(dup_fd);
  if (stream == NULL) {
    close(dup_fd);
    close(directory_fd);
    return false;
  }
  bool ok = true;
  StrVec child_dirs = {NULL, 0, 0};
  for (;;) {
    errno = 0;
    struct dirent* item = readdir(stream);
    if (item == NULL) {
      if (errno != 0) {
        ok = false;
      }
      break;
    }
    if (strcmp(item->d_name, ".") == 0 || strcmp(item->d_name, "..") == 0) {
      continue;
    }
    struct stat st;
    if (fstatat(directory_fd, item->d_name, &st, AT_SYMLINK_NOFOLLOW) != 0) {
      ok = false;
      break;
    }
    if (S_ISDIR(st.st_mode)) {
      if (!strvec_push(&child_dirs, item->d_name)) {
        ok = false;
        break;
      }
      continue;
    }
    if (!S_ISREG(st.st_mode)) {
      ok = false;
      break;
    }
  }
  closedir(stream);
  if (!ok) {
    strvec_destroy(&child_dirs);
    close(directory_fd);
    return false;
  }
  for (size_t i = 0; i < child_dirs.count; ++i) {
    int child_fd = openat(directory_fd, child_dirs.items[i],
                          O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (child_fd < 0) {
      *fd_pressure = is_fd_pressure(errno);
      strvec_destroy(&child_dirs);
      close(directory_fd);
      return false;
    }
    if (!collect_directory_fsyncs(child_fd, sync_batch, depth + 1, fd_pressure)) {
      strvec_destroy(&child_dirs);
      close(directory_fd);
      return false;
    }
  }
  strvec_destroy(&child_dirs);
  return fsync_batch_add(sync_batch, directory_fd);
}

static bool fsync_staging_directories(int staging_fd, FsyncBatch* sync_batch) {
  for (;;) {
    bool fd_pressure = false;
    int dup_fd = openat(staging_fd, ".", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    bool scanned = false;
    if (dup_fd >= 0) {
      scanned = collect_directory_fsyncs(dup_fd, sync_batch, 0, &fd_pressure);
    } else {
      fd_pressure = is_fd_pressure(errno);
    }
    if (scanned) {
      return fsync_batch_flush(sync_batch);
    }
    if (!fd_pressure || sync_batch->count == 0) {
      return false;
    }
    if (!fsync_batch_flush(sync_batch)) {
      return false;
    }
    fsync_batch_reduce(sync_batch);
  }
}

/* ---------- Warm Cache Validation ---------- */

static bool scan_cache_exactly(int dir_fd,
                               const char* logical_path,
                               size_t logical_len,
                               const StrSet* expected_dirs,
                               const StrSet* expected_files,
                               unsigned int depth) {
  if (depth > MAX_PATH_DEPTH) {
    return false;
  }
  int dup_fd = fcntl(dir_fd, F_DUPFD_CLOEXEC, 3);
  if (dup_fd < 0) {
    return false;
  }
  DIR* stream = fdopendir(dup_fd);
  if (stream == NULL) {
    close(dup_fd);
    return false;
  }
  uid_t euid = geteuid();
  bool ok = true;
  char child[MAX_PATH_LENGTH + 2];

  for (;;) {
    errno = 0;
    struct dirent* item = readdir(stream);
    if (item == NULL) {
      if (errno != 0) {
        ok = false;
      }
      break;
    }
    if (strcmp(item->d_name, ".") == 0 || strcmp(item->d_name, "..") == 0) {
      continue;
    }
    size_t name_len = strlen(item->d_name);
    size_t child_len = logical_len == 0 ? name_len : logical_len + 1 + name_len;
    if (child_len > MAX_PATH_LENGTH) {
      ok = false;
      break;
    }
    if (logical_len == 0) {
      memcpy(child, item->d_name, name_len + 1);
    } else {
      memcpy(child, logical_path, logical_len);
      child[logical_len] = '/';
      memcpy(child + logical_len + 1, item->d_name, name_len + 1);
    }

    struct stat st;
    if (fstatat(dir_fd, item->d_name, &st, AT_SYMLINK_NOFOLLOW) != 0) {
      ok = false;
      break;
    }
    if (st.st_uid != euid) {
      ok = false;
      break;
    }
    if (S_ISDIR(st.st_mode)) {
      if ((st.st_mode & 0777) != 0700 || !strset_contains(expected_dirs, child)) {
        ok = false;
        break;
      }
      int child_fd = openat(dir_fd, item->d_name,
                            O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
      if (child_fd < 0) {
        ok = false;
        break;
      }
      bool sub_ok = scan_cache_exactly(child_fd, child, child_len,
                                       expected_dirs, expected_files, depth + 1);
      close(child_fd);
      if (!sub_ok) {
        ok = false;
        break;
      }
      continue;
    }
    if (S_ISREG(st.st_mode)) {
      if (!strset_contains(expected_files, child)) {
        ok = false;
        break;
      }
      continue;
    }
    ok = false;
    break;
  }
  closedir(stream);
  return ok;
}

typedef struct {
  int root_fd;
  const ManifestEntry* entries;
  size_t entry_count;
  uid_t expected_uid;
  _Atomic size_t next_index;
  _Atomic int failed;
} ValidateShared;

static void* validate_worker(void* arg) {
  ValidateShared* sh = (ValidateShared*)arg;
  SingleDirFdCache dir_cache;
  dir_cache_init(&dir_cache, sh->root_fd);
  Sha256Stream stream;
  if (!sha256_stream_init(&stream)) {
    atomic_store_explicit(&sh->failed, 1, memory_order_release);
    dir_cache_clear(&dir_cache);
    return NULL;
  }
  uint8_t* buf = (uint8_t*)malloc(64U * 1024U);
  if (buf == NULL) {
    atomic_store_explicit(&sh->failed, 1, memory_order_release);
    sha256_stream_destroy(&stream);
    dir_cache_clear(&dir_cache);
    return NULL;
  }

  const size_t kChunkSize = 64;
  for (;;) {
    if (atomic_load_explicit(&sh->failed, memory_order_relaxed) != 0) {
      break;
    }
    size_t start = atomic_fetch_add_explicit(&sh->next_index, kChunkSize, memory_order_relaxed);
    if (start >= sh->entry_count) {
      break;
    }
    size_t end = start + kChunkSize;
    if (end > sh->entry_count) {
      end = sh->entry_count;
    }
    for (size_t idx = start; idx < end; ++idx) {
      if (atomic_load_explicit(&sh->failed, memory_order_relaxed) != 0) {
        goto done;
      }
      const ManifestEntry* e = &sh->entries[idx];
      const char* dir = NULL;
      size_t dir_len = 0;
      const char* leaf = NULL;
      split_dir_and_leaf(e->path, e->path_len, &dir, &dir_len, &leaf);
      int parent_fd = dir_cache_resolve(&dir_cache, dir, dir_len, NULL);
      if (parent_fd < 0) {
        atomic_store_explicit(&sh->failed, 1, memory_order_release);
        goto done;
      }
      int fd = openat(parent_fd, leaf, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
      if (fd < 0) {
        atomic_store_explicit(&sh->failed, 1, memory_order_release);
        goto done;
      }
      struct stat st;
      if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) ||
          st.st_uid != sh->expected_uid || st.st_nlink != 1 ||
          (uint64_t)st.st_size != e->size ||
          (st.st_mode & 0777) != (mode_t)(e->executable ? 0700 : 0600)) {
        close(fd);
        atomic_store_explicit(&sh->failed, 1, memory_order_release);
        goto done;
      }
      Sha256Digest actual;
      bool hash_ok = sha256_fd_range_with_scratch(fd, 0, e->size, &stream,
                                                  buf, 64U * 1024U, &actual);
      close(fd);
      if (!hash_ok || !digest_equal(&actual, &e->sha256)) {
        atomic_store_explicit(&sh->failed, 1, memory_order_release);
        goto done;
      }
    }
  }

done:
  free(buf);
  sha256_stream_destroy(&stream);
  dir_cache_clear(&dir_cache);
  return NULL;
}

static bool validate_existing_cache(int root_fd,
                                    const ManifestEntry* entries,
                                    size_t entry_count) {
  struct stat root_st;
  if (fstat(root_fd, &root_st) != 0 || !S_ISDIR(root_st.st_mode) ||
      root_st.st_uid != geteuid() || (root_st.st_mode & 0777) != 0700) {
    return false;
  }

  StrSet expected_dirs;
  StrSet expected_files;
  if (!strset_init(&expected_dirs, entry_count / 8 + 16, true)) {
    return false;
  }
  if (!strset_init(&expected_files, entry_count + 16, false)) {
    strset_destroy(&expected_dirs);
    return false;
  }

  bool sets_ok = true;
  for (size_t i = 0; i < entry_count; ++i) {
    if (!strset_insert_borrowed(&expected_files, entries[i].path)) {
      sets_ok = false;
      break;
    }
    for (size_t p = 0; p < entries[i].path_len; ++p) {
      if (entries[i].path[p] == '/') {
        if (!strset_insert_copy(&expected_dirs, entries[i].path, p)) {
          sets_ok = false;
          break;
        }
      }
    }
    if (!sets_ok) {
      break;
    }
  }

  bool tree_ok = sets_ok && scan_cache_exactly(root_fd, "", 0, &expected_dirs, &expected_files, 1);
  strset_destroy(&expected_files);
  strset_destroy(&expected_dirs);
  if (!tree_ok) {
    return false;
  }

  ValidateShared shared;
  shared.root_fd = root_fd;
  shared.entries = entries;
  shared.entry_count = entry_count;
  shared.expected_uid = geteuid();
  atomic_init(&shared.next_index, 0);
  atomic_init(&shared.failed, 0);

  size_t workers = unpack_worker_count(entry_count);
  if (workers <= 1) {
    validate_worker(&shared);
  } else {
    pthread_t tids[8];
    size_t started = 0;
    for (size_t t = 0; t < workers; ++t) {
      if (pthread_create(&tids[t], NULL, validate_worker, &shared) != 0) {
        atomic_store_explicit(&shared.failed, 1, memory_order_release);
        break;
      }
      started++;
    }
    for (size_t t = 0; t < started; ++t) {
      pthread_join(tids[t], NULL);
    }
  }
  return atomic_load_explicit(&shared.failed, memory_order_acquire) == 0;
}

/* ---------- Zstd Decompression & Extraction ---------- */

static bool decompress_entry_reused(int executable_fd,
                                    const Footer* footer,
                                    const ManifestEntry* entry,
                                    int output_fd,
                                    ZSTD_DCtx* dctx,
                                    Sha256Stream* plain_hash,
                                    uint8_t* compressed,
                                    size_t compressed_cap,
                                    uint8_t* plain,
                                    size_t plain_cap) {
  if (ZSTD_isError(ZSTD_DCtx_reset(dctx, ZSTD_reset_session_only))) {
    return false;
  }
  if (!sha256_stream_reset(plain_hash)) {
    return false;
  }
  if (entry->compressed_length < 4) {
    return false;
  }

  uint64_t input_pos = footer->payload_offset + entry->compressed_offset;
  uint64_t remaining = entry->compressed_length;
  uint64_t produced = 0;
  bool frame_finished = false;
  bool checked_magic = false;

  while (remaining > 0) {
    if (frame_finished) {
      return false;
    }
    size_t wanted = remaining < (uint64_t)compressed_cap ? (size_t)remaining : compressed_cap;
    if (!pread_all(executable_fd, compressed, wanted, input_pos)) {
      return false;
    }
    if (!checked_magic) {
      if (wanted < 4 || memcmp(compressed, kZstdMagic, 4) != 0) {
        return false;
      }
      checked_magic = true;
    }
    input_pos += wanted;
    remaining -= wanted;

    ZSTD_inBuffer in = {compressed, wanted, 0};
    for (;;) {
      ZSTD_outBuffer out = {plain, plain_cap, 0};
      size_t input_before = in.pos;
      size_t code = ZSTD_decompressStream(dctx, &out, &in);
      if (ZSTD_isError(code)) {
        return false;
      }
      if (out.pos > entry->size - produced) {
        return false;
      }
      if (out.pos != 0) {
        if (!write_all(output_fd, plain, out.pos)) {
          return false;
        }
        if (!sha256_stream_update(plain_hash, plain, out.pos)) {
          return false;
        }
        produced += out.pos;
      }
      if (code == 0) {
        frame_finished = true;
        if (in.pos != in.size || remaining != 0) {
          return false;
        }
        break;
      }
      if (input_before < in.size && in.pos == input_before && out.pos == 0) {
        return false;
      }
      if (in.pos == in.size && out.pos == 0) {
        break;
      }
    }
  }

  if (!frame_finished || produced != entry->size) {
    return false;
  }
  Sha256Digest actual;
  if (!sha256_stream_finish(plain_hash, &actual) || !digest_equal(&actual, &entry->sha256)) {
    return false;
  }
  if (fchmod(output_fd, entry->executable ? 0700 : 0600) != 0) {
    return false;
  }
  return true;
}

typedef struct {
  int executable_fd;
  uint64_t offset;
  uint64_t length;
  Sha256Digest digest;
  bool ok;
} PayloadHashArgs;

static void* payload_hash_thread(void* arg) {
  PayloadHashArgs* a = (PayloadHashArgs*)arg;
  a->ok = sha256_fd_range(a->executable_fd, a->offset, a->length, &a->digest);
  return NULL;
}

typedef struct {
  int executable_fd;
  const Container* container;
  int staging_fd;
  size_t per_worker_batch_cap;
  _Atomic size_t next_index;
  _Atomic int failed;
} ExtractShared;

static void* extract_worker(void* arg) {
  ExtractShared* sh = (ExtractShared*)arg;
  ZSTD_DCtx* dctx = ZSTD_createDCtx();
  Sha256Stream plain_hash;
  bool hash_inited = sha256_stream_init(&plain_hash);
  size_t compressed_cap = 128U * 1024U;
  size_t plain_cap = ZSTD_DStreamOutSize();
  uint8_t* compressed = (uint8_t*)malloc(compressed_cap);
  uint8_t* plain = (uint8_t*)malloc(plain_cap);
  FsyncBatch sync_batch;
  bool batch_inited = fsync_batch_init(&sync_batch, sh->per_worker_batch_cap);
  SingleDirFdCache dir_cache;
  dir_cache_init(&dir_cache, sh->staging_fd);

  if (dctx == NULL || !hash_inited || compressed == NULL || plain == NULL || !batch_inited) {
    atomic_store_explicit(&sh->failed, 1, memory_order_release);
    goto cleanup;
  }

  const size_t kChunkSize = 64;
  for (;;) {
    if (atomic_load_explicit(&sh->failed, memory_order_relaxed) != 0) {
      goto cleanup;
    }
    size_t start = atomic_fetch_add_explicit(&sh->next_index, kChunkSize, memory_order_relaxed);
    if (start >= sh->container->entry_count) {
      break;
    }
    size_t end = start + kChunkSize;
    if (end > sh->container->entry_count) {
      end = sh->container->entry_count;
    }
    for (size_t idx = start; idx < end; ++idx) {
      if (atomic_load_explicit(&sh->failed, memory_order_relaxed) != 0) {
        goto cleanup;
      }
      const ManifestEntry* e = &sh->container->entries[idx];
      const char* dir = NULL;
      size_t dir_len = 0;
      const char* leaf = NULL;
      split_dir_and_leaf(e->path, e->path_len, &dir, &dir_len, &leaf);

      int parent_fd = -1;
      for (;;) {
        bool fd_pressure = false;
        parent_fd = dir_cache_resolve(&dir_cache, dir, dir_len, &fd_pressure);
        if (parent_fd >= 0 || !fd_pressure || sync_batch.count == 0) {
          break;
        }
        if (!fsync_batch_flush(&sync_batch)) {
          atomic_store_explicit(&sh->failed, 1, memory_order_release);
          goto cleanup;
        }
        fsync_batch_reduce(&sync_batch);
      }
      if (parent_fd < 0) {
        atomic_store_explicit(&sh->failed, 1, memory_order_release);
        goto cleanup;
      }

      int out_fd = -1;
      for (;;) {
        out_fd = openat(parent_fd, leaf,
                        O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,
                        e->executable ? 0700 : 0600);
        if (out_fd >= 0) {
          break;
        }
        if (!is_fd_pressure(errno) || sync_batch.count == 0) {
          break;
        }
        if (!fsync_batch_flush(&sync_batch)) {
          atomic_store_explicit(&sh->failed, 1, memory_order_release);
          goto cleanup;
        }
        fsync_batch_reduce(&sync_batch);
      }
      if (out_fd < 0) {
        atomic_store_explicit(&sh->failed, 1, memory_order_release);
        goto cleanup;
      }

      if (!decompress_entry_reused(sh->executable_fd, &sh->container->footer, e, out_fd,
                                   dctx, &plain_hash, compressed, compressed_cap,
                                   plain, plain_cap)) {
        close(out_fd);
        atomic_store_explicit(&sh->failed, 1, memory_order_release);
        goto cleanup;
      }
      if (!fsync_batch_add(&sync_batch, out_fd)) {
        atomic_store_explicit(&sh->failed, 1, memory_order_release);
        goto cleanup;
      }
    }
  }

  dir_cache_clear(&dir_cache);
  if (!fsync_batch_flush(&sync_batch)) {
    atomic_store_explicit(&sh->failed, 1, memory_order_release);
  }

cleanup:
  dir_cache_clear(&dir_cache);
  if (batch_inited) {
    fsync_batch_destroy(&sync_batch);
  }
  free(plain);
  free(compressed);
  if (hash_inited) {
    sha256_stream_destroy(&plain_hash);
  }
  if (dctx != NULL) {
    ZSTD_freeDCtx(dctx);
  }
  return NULL;
}

static bool extract_all(int executable_fd, const Container* container, int staging_fd) {
  if (!ensure_staging_directories(staging_fd, container->entries, container->entry_count)) {
    return false;
  }

  PayloadHashArgs ph_args;
  ph_args.executable_fd = executable_fd;
  ph_args.offset = container->footer.payload_offset;
  ph_args.length = container->footer.payload_length;
  ph_args.ok = false;

  pthread_t ph_tid;
  bool ph_started = (pthread_create(&ph_tid, NULL, payload_hash_thread, &ph_args) == 0);
  if (!ph_started) {
    ph_args.ok = sha256_fd_range(executable_fd, ph_args.offset, ph_args.length, &ph_args.digest);
  }

  size_t workers = unpack_worker_count(container->entry_count);
  size_t total_batch_cap = initial_fsync_batch_capacity();
  size_t per_worker_cap = total_batch_cap / workers;
  if (per_worker_cap < 1) {
    per_worker_cap = 1;
  }

  ExtractShared shared;
  shared.executable_fd = executable_fd;
  shared.container = container;
  shared.staging_fd = staging_fd;
  shared.per_worker_batch_cap = per_worker_cap;
  atomic_init(&shared.next_index, 0);
  atomic_init(&shared.failed, 0);

  if (workers <= 1) {
    extract_worker(&shared);
  } else {
    pthread_t tids[8];
    size_t started = 0;
    for (size_t t = 0; t < workers; ++t) {
      if (pthread_create(&tids[t], NULL, extract_worker, &shared) != 0) {
        atomic_store_explicit(&shared.failed, 1, memory_order_release);
        break;
      }
      started++;
    }
    for (size_t t = 0; t < started; ++t) {
      pthread_join(tids[t], NULL);
    }
  }

  if (ph_started) {
    pthread_join(ph_tid, NULL);
  }

  if (atomic_load_explicit(&shared.failed, memory_order_acquire) != 0) {
    return false;
  }
  if (!ph_args.ok || !digest_equal(&ph_args.digest, &container->footer.payload_sha256)) {
    return false;
  }

  FsyncBatch dir_batch;
  if (!fsync_batch_init(&dir_batch, total_batch_cap)) {
    return false;
  }
  bool dir_ok = fsync_staging_directories(staging_fd, &dir_batch);
  fsync_batch_destroy(&dir_batch);
  return dir_ok;
}

static bool cleanup_stale_staging(int base_fd, const char* key) {
  int dup_fd = fcntl(base_fd, F_DUPFD_CLOEXEC, 3);
  if (dup_fd < 0) {
    return false;
  }
  DIR* stream = fdopendir(dup_fd);
  if (stream == NULL) {
    close(dup_fd);
    return false;
  }
  char prefix[80];
  int pn = snprintf(prefix, sizeof(prefix), ".tmp-%s-", key);
  if (pn <= 0 || (size_t)pn >= sizeof(prefix)) {
    closedir(stream);
    return false;
  }
  size_t prefix_len = (size_t)pn;

  bool ok = true;
  StrVec stale = {NULL, 0, 0};
  for (;;) {
    errno = 0;
    struct dirent* item = readdir(stream);
    if (item == NULL) {
      if (errno != 0) {
        ok = false;
      }
      break;
    }
    if (strncmp(item->d_name, prefix, prefix_len) == 0) {
      if (!strvec_push(&stale, item->d_name)) {
        ok = false;
        break;
      }
    }
  }
  closedir(stream);
  if (ok) {
    for (size_t i = 0; i < stale.count; ++i) {
      if (!remove_tree_at(base_fd, stale.items[i], 0)) {
        ok = false;
        break;
      }
    }
  }
  strvec_destroy(&stale);
  return ok;
}

static int create_staging_directory(int base_fd,
                                    const char* key,
                                    char* staging_name,
                                    size_t staging_cap) {
  for (int attempt = 0; attempt < 100; ++attempt) {
    char tok[17];
    random_token_hex(tok);
    int n = snprintf(staging_name, staging_cap, ".tmp-%s-%ld-%s",
                     key, (long)getpid(), tok);
    if (n <= 0 || (size_t)n >= staging_cap) {
      return -1;
    }
    if (mkdirat(base_fd, staging_name, 0700) != 0) {
      if (errno == EEXIST) {
        continue;
      }
      return -1;
    }
    if (!fsync_fd(base_fd)) {
      remove_tree_at(base_fd, staging_name, 0);
      return -1;
    }
    int fd = openat(base_fd, staging_name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (fd >= 0) {
      return fd;
    }
    unlinkat(base_fd, staging_name, AT_REMOVEDIR);
    return -1;
  }
  return -1;
}

static bool unpack_container(int executable_fd,
                             const Container* container,
                             char* out_root,
                             size_t out_cap) {
  char cache_base[MAX_PATH_LENGTH + 1];
  if (!cache_base_from_environment(cache_base, sizeof(cache_base))) {
    return false;
  }

  int cache_root = open_absolute_directory_no_symlinks(cache_base);
  if (cache_root < 0) {
    return false;
  }
  int emoon_dir = ensure_private_child_directory(cache_root, "emoon");
  close(cache_root);
  if (emoon_dir < 0) {
    return false;
  }
  int packed_dir = ensure_private_child_directory(emoon_dir, "packed-v1");
  close(emoon_dir);
  if (packed_dir < 0) {
    return false;
  }

  char key[65];
  hex_digest(&container->footer.manifest_sha256, key);
  char lock_name[80];
  snprintf(lock_name, sizeof(lock_name), "%s.lock", key);

  int lock_fd = -1;
  for (int attempt = 0; attempt < 4; ++attempt) {
    lock_fd = openat(packed_dir, lock_name,
                     O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (lock_fd >= 0) {
      break;
    }
    if (errno == ELOOP || errno == ENOTDIR) {
      if (unlinkat(packed_dir, lock_name, 0) != 0) {
        close(packed_dir);
        return false;
      }
      continue;
    }
    close(packed_dir);
    return false;
  }
  if (lock_fd < 0) {
    close(packed_dir);
    return false;
  }
  if (fchmod(lock_fd, 0600) != 0) {
    close(lock_fd);
    close(packed_dir);
    return false;
  }
  int flock_rc;
  do {
    flock_rc = flock(lock_fd, LOCK_EX);
  } while (flock_rc != 0 && errno == EINTR);
  if (flock_rc != 0) {
    close(lock_fd);
    close(packed_dir);
    return false;
  }

  char final_path[MAX_PATH_LENGTH + 1];
  int fp_len = 0;
  if (strcmp(cache_base, "/") == 0) {
    fp_len = snprintf(final_path, sizeof(final_path), "/emoon/packed-v1/%s", key);
  } else {
    fp_len = snprintf(final_path, sizeof(final_path), "%s/emoon/packed-v1/%s", cache_base, key);
  }
  if (fp_len <= 0 || (size_t)fp_len >= sizeof(final_path) || (size_t)fp_len + 1 > out_cap) {
    close(lock_fd);
    close(packed_dir);
    return false;
  }

  double t_cache_start = monotonic_ms();
  bool final_exists = false;
  bool final_valid = false;
  PayloadHashArgs warm_hash;
  warm_hash.executable_fd = executable_fd;
  warm_hash.offset = container->footer.payload_offset;
  warm_hash.length = container->footer.payload_length;
  warm_hash.ok = false;

  int final_dir = openat(packed_dir, key, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
  if (final_dir >= 0) {
    final_exists = true;
    pthread_t wh_tid;
    bool wh_started = (pthread_create(&wh_tid, NULL, payload_hash_thread, &warm_hash) == 0);
    if (!wh_started) {
      warm_hash.ok = sha256_fd_range(executable_fd, warm_hash.offset, warm_hash.length,
                                     &warm_hash.digest);
    }
    final_valid = validate_existing_cache(final_dir, container->entries, container->entry_count);
    if (wh_started) {
      pthread_join(wh_tid, NULL);
    }
    close(final_dir);
  } else if (errno != ENOENT) {
    final_exists = true;
  }

  char extra[256];
  snprintf(extra, sizeof(extra), "\"exists\":%s,\"valid\":%s,\"entries\":%zu",
           final_exists ? "true" : "false", final_valid ? "true" : "false",
           container->entry_count);
  perf_trace("unpack.cache_validate", monotonic_ms() - t_cache_start, extra);

  if (final_valid) {
    if (!warm_hash.ok || !digest_equal(&warm_hash.digest, &container->footer.payload_sha256)) {
      close(lock_fd);
      close(packed_dir);
      return false;
    }
    memcpy(out_root, final_path, (size_t)fp_len + 1);
    close(lock_fd);
    close(packed_dir);
    return true;
  }

  if (final_exists && !remove_tree_at(packed_dir, key, 0)) {
    close(lock_fd);
    close(packed_dir);
    return false;
  }

  (void)cleanup_stale_staging(packed_dir, key);

  char staging_name[128];
  int staging_fd = create_staging_directory(packed_dir, key, staging_name, sizeof(staging_name));
  if (staging_fd < 0) {
    close(lock_fd);
    close(packed_dir);
    return false;
  }

  double t_extract_start = monotonic_ms();
  bool extracted = extract_all(executable_fd, container, staging_fd);
  close(staging_fd);
  if (!extracted) {
    remove_tree_at(packed_dir, staging_name, 0);
    close(lock_fd);
    close(packed_dir);
    return false;
  }
  snprintf(extra, sizeof(extra), "\"entries\":%zu,\"payload_bytes\":%llu",
           container->entry_count, (unsigned long long)container->footer.payload_length);
  perf_trace("unpack.extract_all", monotonic_ms() - t_extract_start, extra);

  double t_pub_start = monotonic_ms();
  if (renameat(packed_dir, staging_name, packed_dir, key) != 0) {
    remove_tree_at(packed_dir, staging_name, 0);
    int raced_dir = openat(packed_dir, key, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    bool raced_valid = false;
    if (raced_dir >= 0) {
      raced_valid = validate_existing_cache(raced_dir, container->entries, container->entry_count);
      close(raced_dir);
    }
    close(lock_fd);
    close(packed_dir);
    if (raced_valid) {
      memcpy(out_root, final_path, (size_t)fp_len + 1);
      return true;
    }
    return false;
  }
  if (!fsync_fd(packed_dir)) {
    close(lock_fd);
    close(packed_dir);
    return false;
  }
  perf_trace("unpack.publish", monotonic_ms() - t_pub_start, NULL);

  memcpy(out_root, final_path, (size_t)fp_len + 1);
  close(lock_fd);
  close(packed_dir);
  return true;
}

/* ---------- Single-Entry In-Memory Read ---------- */

static bool decompress_entry_to_buffer(int executable_fd,
                                       const Footer* footer,
                                       const ManifestEntry* entry,
                                       unsigned char* out_buf,
                                       size_t capacity,
                                       size_t* out_len) {
  if (entry->size > (uint64_t)capacity || entry->compressed_length < 4) {
    return false;
  }
  ZSTD_DCtx* dctx = ZSTD_createDCtx();
  if (dctx == NULL) {
    return false;
  }
  Sha256Stream plain_hash;
  if (!sha256_stream_init(&plain_hash)) {
    ZSTD_freeDCtx(dctx);
    return false;
  }
  size_t comp_cap = 64U * 1024U;
  size_t plain_cap = ZSTD_DStreamOutSize();
  uint8_t* comp = (uint8_t*)malloc(comp_cap);
  uint8_t* plain = (uint8_t*)malloc(plain_cap);
  bool ok = false;

  if (comp == NULL || plain == NULL) {
    goto cleanup;
  }

  uint64_t input_pos = footer->payload_offset + entry->compressed_offset;
  uint8_t magic[4];
  if (!pread_all(executable_fd, magic, 4, input_pos) || memcmp(magic, kZstdMagic, 4) != 0) {
    goto cleanup;
  }

  uint64_t remaining = entry->compressed_length;
  uint64_t produced = 0;
  bool frame_finished = false;

  while (remaining > 0) {
    if (frame_finished) {
      goto cleanup;
    }
    size_t wanted = remaining < (uint64_t)comp_cap ? (size_t)remaining : comp_cap;
    if (!pread_all(executable_fd, comp, wanted, input_pos)) {
      goto cleanup;
    }
    input_pos += wanted;
    remaining -= wanted;

    ZSTD_inBuffer in = {comp, wanted, 0};
    for (;;) {
      ZSTD_outBuffer out = {plain, plain_cap, 0};
      size_t input_before = in.pos;
      size_t code = ZSTD_decompressStream(dctx, &out, &in);
      if (ZSTD_isError(code)) {
        goto cleanup;
      }
      if (out.pos > entry->size - produced) {
        goto cleanup;
      }
      if (out.pos != 0) {
        memcpy(out_buf + produced, plain, out.pos);
        if (!sha256_stream_update(&plain_hash, plain, out.pos)) {
          goto cleanup;
        }
        produced += out.pos;
      }
      if (code == 0) {
        frame_finished = true;
        if (in.pos != in.size || remaining != 0) {
          goto cleanup;
        }
        break;
      }
      if (input_before < in.size && in.pos == input_before && out.pos == 0) {
        goto cleanup;
      }
      if (in.pos == in.size && out.pos == 0) {
        break;
      }
    }
  }

  if (!frame_finished || produced != entry->size) {
    goto cleanup;
  }
  Sha256Digest actual;
  if (!sha256_stream_finish(&plain_hash, &actual) || !digest_equal(&actual, &entry->sha256)) {
    goto cleanup;
  }
  *out_len = (size_t)produced;
  ok = true;

cleanup:
  free(plain);
  free(comp);
  sha256_stream_destroy(&plain_hash);
  ZSTD_freeDCtx(dctx);
  return ok;
}

static const ManifestEntry* find_entry_binary(const Container* container,
                                              const char* rel_path,
                                              size_t rel_len) {
  size_t lo = 0;
  size_t hi = container->entry_count;
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    const ManifestEntry* e = &container->entries[mid];
    int cmp = compare_path_bytewise(e->path, e->path_len, rel_path, rel_len);
    if (cmp == 0) {
      return e;
    }
    if (cmp < 0) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return NULL;
}

/* ---------- Public C ABI ---------- */

int emoon_unpack_self(char* root, size_t capacity) {
  if (root == NULL || capacity == 0) {
    return -1;
  }
  root[0] = '\0';

  double t_total_start = monotonic_ms();
  int exe_fd = open("/proc/self/exe", O_RDONLY | O_CLOEXEC);
  if (exe_fd < 0) {
    return -1;
  }

  double t_load_start = monotonic_ms();
  Container container;
  LoadResult lr = load_container(exe_fd, &container);
  if (lr == LOAD_ABSENT) {
    close(exe_fd);
    return 0;
  }
  if (lr == LOAD_INVALID) {
    container_destroy(&container);
    close(exe_fd);
    return -1;
  }
  char extra[160];
  snprintf(extra, sizeof(extra), "\"entries\":%zu,\"manifest_bytes\":%llu",
           container.entry_count, (unsigned long long)container.footer.manifest_length);
  perf_trace("unpack.load_container", monotonic_ms() - t_load_start, extra);

  bool ok = unpack_container(exe_fd, &container, root, capacity);
  container_destroy(&container);
  close(exe_fd);
  if (!ok) {
    root[0] = '\0';
    return -1;
  }
  perf_trace("unpack.total", monotonic_ms() - t_total_start, NULL);
  return 1;
}

int emoon_packed_read_entry(const char* rel_path,
                            unsigned char* out,
                            size_t capacity,
                            size_t* out_len) {
  if (rel_path == NULL || rel_path[0] == '\0' || out == NULL || out_len == NULL) {
    return -1;
  }
  *out_len = 0;

  int exe_fd = open("/proc/self/exe", O_RDONLY | O_CLOEXEC);
  if (exe_fd < 0) {
    return -1;
  }

  Container container;
  LoadResult lr = load_container(exe_fd, &container);
  if (lr == LOAD_ABSENT) {
    close(exe_fd);
    return 0;
  }
  if (lr == LOAD_INVALID) {
    container_destroy(&container);
    close(exe_fd);
    return -1;
  }

  size_t rel_len = strlen(rel_path);
  const ManifestEntry* entry = find_entry_binary(&container, rel_path, rel_len);
  if (entry == NULL) {
    container_destroy(&container);
    close(exe_fd);
    return 0;
  }

  bool ok = decompress_entry_to_buffer(exe_fd, &container.footer, entry, out, capacity, out_len);
  container_destroy(&container);
  close(exe_fd);
  if (!ok) {
    *out_len = 0;
    return -1;
  }
  return 1;
}

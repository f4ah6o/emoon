// Thin POSIX filesystem boundary for the Pure MoonBit emoon-pack v2 builder.
//
// This file contains only OS-specific filesystem primitives: symlink-safe
// directory scanning, bounded reads, output validation, staged output
// creation, and atomic publication. Format policy, path validation, hashing,
// compression, and metadata encoding live in Pure MoonBit.
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#ifndef _DARWIN_C_SOURCE
#define _DARWIN_C_SOURCE
#endif

#include <moonbit.h>

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <signal.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <time.h>
#include <unistd.h>

#if defined(__APPLE__) || defined(__linux__)
#include <sys/random.h>
#endif

#ifndef PATH_MAX
#define PATH_MAX 4096
#endif

#define EMOON_MAX_SYMLINKS 40u
#define EMOON_MAX_READ_CHUNK 4194304
#define EMOON_MAX_SCAN_ENTRIES 1000000u
#define EMOON_MAX_SCAN_VISITS 1000000u
#define EMOON_MAX_SCAN_DEPTH 1024
#define EMOON_MAX_PATH_BYTES 65535u
#define EMOON_MAX_LINK_TARGET 4096u
#define EMOON_MAX_EXPANDED_PATH 1048576u

static _Thread_local char g_error[1024];

static void clear_error(void) { g_error[0] = '\0'; }

static void set_error(const char *format, ...) {
  va_list args;
  va_start(args, format);
  (void)vsnprintf(g_error, sizeof(g_error), format, args);
  va_end(args);
}

// ---------------------------------------------------------------------------
// MoonBit boundary helpers
// ---------------------------------------------------------------------------

moonbit_bytes_t emoon_pack_last_error(void) {
  size_t length = strlen(g_error);
  if (length > (size_t)INT32_MAX) {
    length = (size_t)INT32_MAX;
  }
  moonbit_bytes_t result = moonbit_make_bytes((int32_t)length, 0);
  if (length > 0) {
    memcpy(result, g_error, length);
  }
  return result;
}

static char *copy_mb_bytes(moonbit_bytes_t data, int32_t length, const char *what) {
  if (data == NULL || length <= 0) {
    set_error("%s must not be empty", what);
    return NULL;
  }
  if (length > (int32_t)EMOON_MAX_PATH_BYTES) {
    set_error("%s is too long", what);
    return NULL;
  }
  if (memchr(data, '\0', (size_t)length) != NULL) {
    set_error("%s must not contain a NUL byte", what);
    return NULL;
  }
  char *copy = (char *)malloc((size_t)length + 1u);
  if (copy == NULL) {
    set_error("out of memory");
    return NULL;
  }
  memcpy(copy, data, (size_t)length);
  copy[length] = '\0';
  return copy;
}

static int dup_cloexec(int fd) {
  int duplicated = fcntl(fd, F_DUPFD_CLOEXEC, 0);
  if (duplicated >= 0) {
    return duplicated;
  }
  duplicated = dup(fd);
  if (duplicated >= 0) {
    (void)fcntl(duplicated, F_SETFD, FD_CLOEXEC);
  }
  return duplicated;
}

// Canonical path of an already-open descriptor, so alias/containment checks
// are bound to the inode we actually hold instead of a re-resolved pathname.
static char *fd_canonical_path(int fd) {
#ifdef __APPLE__
  char buffer[PATH_MAX];
  if (fcntl(fd, F_GETPATH, buffer) != -1) {
    return strdup(buffer);
  }
#elif defined(__linux__)
  char link[64];
  (void)snprintf(link, sizeof(link), "/proc/self/fd/%d", fd);
  char buffer[PATH_MAX];
  ssize_t length = readlink(link, buffer, sizeof(buffer) - 1u);
  if (length > 0) {
    buffer[length] = '\0';
    return strdup(buffer);
  }
#endif
  return NULL;
}

static int path_is_within(const char *path, const char *root) {
  size_t root_length = strlen(root);
  if (root_length == 1u && root[0] == '/') {
    return path[0] == '/';
  }
  if (strncmp(path, root, root_length) != 0) {
    return 0;
  }
  return path[root_length] == '\0' || path[root_length] == '/';
}

// ---------------------------------------------------------------------------
// Root handle and symlink-safe component-wise resolver
// ---------------------------------------------------------------------------

typedef struct {
  int fd;
  char *real_path;
  dev_t dev;
  ino_t ino;
} EmoonRoot;

typedef struct {
  int *fds;
  size_t length;
  size_t capacity;
} DirStack;

static int dir_stack_push(DirStack *stack, int fd) {
  if (stack->length == stack->capacity) {
    size_t next = stack->capacity == 0 ? 16u : stack->capacity * 2u;
    if (next > 4096u) {
      set_error("directory nesting is too deep while resolving path");
      return -1;
    }
    int *grown = (int *)realloc(stack->fds, next * sizeof(int));
    if (grown == NULL) {
      set_error("out of memory");
      return -1;
    }
    stack->fds = grown;
    stack->capacity = next;
  }
  stack->fds[stack->length++] = fd;
  return 0;
}

static void dir_stack_free(DirStack *stack) {
  if (stack->fds != NULL) {
    for (size_t i = 0; i < stack->length; i++) {
      (void)close(stack->fds[i]);
    }
    free(stack->fds);
  }
  stack->fds = NULL;
  stack->length = 0;
  stack->capacity = 0;
}

// Resolve `logical_path` relative to `rootfd` and return an owned descriptor
// for the final file or directory. Every intermediate component is opened
// with openat(O_NOFOLLOW); symlink targets are read with readlinkat and
// expanded relative to the directory containing the link. Absolute targets,
// dangling targets, targets whose ".." escapes the root, more than 40 symlink
// expansions, and special files are rejected. Directory descriptors are kept
// on a stack only for the duration of one resolution, and the final descriptor
// is the same inode that was type-checked with fstat.
static int resolve_relative(int rootfd, const char *logical_path, int *out_fd,
                            struct stat *out_st) {
  size_t logical_len = strlen(logical_path);
  if (logical_len == 0) {
    set_error("empty relative path");
    return -1;
  }
  if (logical_path[0] == '/') {
    set_error("absolute path is not allowed in distribution: %s", logical_path);
    return -1;
  }
  if (logical_len > EMOON_MAX_PATH_BYTES) {
    set_error("path is too long while resolving: %s", logical_path);
    return -1;
  }

  size_t capacity = logical_len + 16u;
  char *pending = (char *)malloc(capacity);
  if (pending == NULL) {
    set_error("out of memory");
    return -1;
  }
  memcpy(pending, logical_path, logical_len + 1u);
  size_t length = logical_len;
  size_t pos = 0;

  DirStack stack = {0};
  int first = dup_cloexec(rootfd);
  if (first < 0) {
    set_error("cannot duplicate root descriptor: %s", strerror(errno));
    free(pending);
    return -1;
  }
  if (dir_stack_push(&stack, first) != 0) {
    (void)close(first);
    free(pending);
    return -1;
  }

  unsigned symlinks = 0;
  int result = -1;
  char target[EMOON_MAX_LINK_TARGET + 1u];
  char name[4096];

  for (;;) {
    while (pos < length && pending[pos] == '/') {
      pos++;
    }
    if (pos >= length) {
      break;
    }
    size_t comp_start = pos;
    while (pos < length && pending[pos] != '/') {
      pos++;
    }
    size_t comp_end = pos;
    size_t comp_len = comp_end - comp_start;
    if (comp_len == 1u && pending[comp_start] == '.') {
      continue;
    }
    if (comp_len == 2u && pending[comp_start] == '.' && pending[comp_start + 1] == '.') {
      if (stack.length <= 1u) {
        set_error("symbolic link escapes the distribution root: %s", logical_path);
        goto done;
      }
      (void)close(stack.fds[--stack.length]);
      continue;
    }
    if (comp_len >= sizeof(name)) {
      set_error("path component is too long while resolving: %s", logical_path);
      goto done;
    }
    memcpy(name, pending + comp_start, comp_len);
    name[comp_len] = '\0';

    size_t scan = comp_end;
    while (scan < length && pending[scan] == '/') {
      scan++;
    }
    int is_last = (scan == length);
    int trailing_slash = (is_last && comp_end < length);
    int topfd = stack.fds[stack.length - 1u];

    int fd = openat(topfd, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK);
    if (fd < 0) {
      int open_errno = errno;
      struct stat lst;
      if (fstatat(topfd, name, &lst, AT_SYMLINK_NOFOLLOW) == 0) {
        if (S_ISLNK(lst.st_mode)) {
          if (++symlinks > EMOON_MAX_SYMLINKS) {
            set_error("symbolic link depth exceeds %u while resolving: %s",
                      EMOON_MAX_SYMLINKS, logical_path);
            goto done;
          }
          ssize_t target_len = readlinkat(topfd, name, target, EMOON_MAX_LINK_TARGET);
          if (target_len < 0) {
            set_error("cannot read symbolic link in '%s': %s", logical_path, strerror(errno));
            goto done;
          }
          if (target_len == 0) {
            set_error("symbolic link has an empty target: %s", logical_path);
            goto done;
          }
          if ((size_t)target_len >= EMOON_MAX_LINK_TARGET) {
            set_error("symbolic link target is too long in '%s'", logical_path);
            goto done;
          }
          target[target_len] = '\0';
          if (target[0] == '/') {
            set_error("absolute symbolic link target is rejected: %s", logical_path);
            goto done;
          }
          size_t rest_start = comp_end;
          size_t rest_len = length - rest_start;
          size_t new_len = (size_t)target_len + rest_len;
          if (new_len > EMOON_MAX_EXPANDED_PATH) {
            set_error("symbolic link expansion is too long: %s", logical_path);
            goto done;
          }
          if (new_len + 1u > capacity) {
            size_t new_capacity = capacity;
            while (new_capacity < new_len + 1u) {
              new_capacity *= 2u;
            }
            char *grown = (char *)realloc(pending, new_capacity);
            if (grown == NULL) {
              set_error("out of memory");
              goto done;
            }
            pending = grown;
            capacity = new_capacity;
          }
          memmove(pending + target_len, pending + rest_start, rest_len + 1u);
          memcpy(pending, target, (size_t)target_len);
          length = new_len;
          pos = 0;
          continue;
        }
        if (S_ISFIFO(lst.st_mode) || S_ISSOCK(lst.st_mode) || S_ISCHR(lst.st_mode) ||
            S_ISBLK(lst.st_mode)) {
          set_error("unsupported special file (FIFO/socket/device) in distribution: %s",
                    logical_path);
          goto done;
        }
        set_error("path component changed while resolving '%s': %s", logical_path,
                  strerror(open_errno));
        goto done;
      }
      if (open_errno == ENOENT) {
        set_error("dangling or missing path in distribution: %s", logical_path);
      } else if (open_errno == ENOTDIR) {
        set_error("path component is not a directory: %s", logical_path);
      } else if (open_errno == ELOOP || open_errno == EMLINK) {
        set_error("symbolic link is rejected: %s", logical_path);
      } else {
        set_error("cannot open '%s' in distribution: %s", logical_path,
                  strerror(open_errno));
      }
      goto done;
    }

    struct stat st;
    if (fstat(fd, &st) != 0) {
      set_error("cannot stat '%s' in distribution: %s", logical_path, strerror(errno));
      (void)close(fd);
      goto done;
    }
    if (S_ISDIR(st.st_mode)) {
      if (dir_stack_push(&stack, fd) != 0) {
        (void)close(fd);
        goto done;
      }
      continue;
    }
    if (S_ISREG(st.st_mode)) {
      if (!is_last) {
        set_error("path component is not a directory: %s", logical_path);
        (void)close(fd);
        goto done;
      }
      if (trailing_slash) {
        set_error("trailing slash requires a directory: %s", logical_path);
        (void)close(fd);
        goto done;
      }
      if (out_fd != NULL) {
        *out_fd = fd;
      } else {
        (void)close(fd);
      }
      if (out_st != NULL) {
        *out_st = st;
      }
      result = 0;
      goto done;
    }
    (void)close(fd);
    set_error("unsupported special file (FIFO/socket/device) in distribution: %s",
              logical_path);
    goto done;
  }

  {
    int topfd = stack.fds[stack.length - 1u];
    struct stat st;
    if (fstat(topfd, &st) != 0) {
      set_error("cannot stat directory '%s': %s", logical_path, strerror(errno));
      goto done;
    }
    if (!S_ISDIR(st.st_mode)) {
      set_error("resolved path is not a directory: %s", logical_path);
      goto done;
    }
    if (out_fd != NULL) {
      int final_fd = dup_cloexec(topfd);
      if (final_fd < 0) {
        set_error("cannot duplicate directory descriptor: %s", strerror(errno));
        goto done;
      }
      *out_fd = final_fd;
    }
    if (out_st != NULL) {
      *out_st = st;
    }
    result = 0;
  }

done:
  dir_stack_free(&stack);
  free(pending);
  return result;
}

uint64_t emoon_pack_root_open(moonbit_bytes_t path, int32_t path_len) {
  clear_error();
  char *raw = copy_mb_bytes(path, path_len, "distribution root path");
  if (raw == NULL) {
    return 0;
  }
  size_t raw_len = strlen(raw);
  while (raw_len > 1u && raw[raw_len - 1u] == '/') {
    raw[--raw_len] = '\0';
  }
  struct stat lst;
  if (lstat(raw, &lst) == 0 && S_ISLNK(lst.st_mode)) {
    set_error("distribution root must not be a symbolic link: %s", raw);
    free(raw);
    return 0;
  }
  int fd = open(raw, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
  if (fd < 0) {
    int saved = errno;
    if (saved == ELOOP || saved == EMLINK) {
      set_error("distribution root must not be a symbolic link: %s", raw);
    } else {
      set_error("cannot open distribution root '%s': %s", raw, strerror(saved));
    }
    free(raw);
    return 0;
  }
  struct stat st;
  if (fstat(fd, &st) != 0) {
    set_error("cannot stat distribution root '%s': %s", raw, strerror(errno));
    (void)close(fd);
    free(raw);
    return 0;
  }
  if (!S_ISDIR(st.st_mode)) {
    set_error("distribution root is not a directory: %s", raw);
    (void)close(fd);
    free(raw);
    return 0;
  }
  char *real = fd_canonical_path(fd);
  if (real == NULL) {
    real = realpath(raw, NULL);
  }
  if (real == NULL) {
    set_error("cannot resolve distribution root canonical path '%s': %s", raw,
              strerror(errno));
    (void)close(fd);
    free(raw);
    return 0;
  }
  EmoonRoot *root = (EmoonRoot *)calloc(1, sizeof(EmoonRoot));
  if (root == NULL) {
    set_error("out of memory");
    free(real);
    (void)close(fd);
    free(raw);
    return 0;
  }
  root->fd = fd;
  root->real_path = real;
  root->dev = st.st_dev;
  root->ino = st.st_ino;
  free(raw);
  return (uint64_t)(uintptr_t)root;
}

void emoon_pack_root_close(uint64_t handle) {
  EmoonRoot *root = (EmoonRoot *)(uintptr_t)handle;
  if (root == NULL) {
    return;
  }
  if (root->fd >= 0) {
    (void)close(root->fd);
  }
  free(root->real_path);
  free(root);
}

// ---------------------------------------------------------------------------
// Recursive deterministic scan
// ---------------------------------------------------------------------------

typedef struct {
  unsigned char *data;
  size_t length;
  size_t capacity;
} ByteBuffer;

static int buffer_reserve(ByteBuffer *buffer, size_t extra) {
  if (extra > SIZE_MAX - buffer->length) {
    set_error("scanned listing is too large");
    return -1;
  }
  size_t needed = buffer->length + extra;
  if (needed <= buffer->capacity) {
    return 0;
  }
  size_t next = buffer->capacity == 0 ? 4096u : buffer->capacity;
  while (next < needed) {
    if (next > SIZE_MAX / 2u) {
      next = needed;
      break;
    }
    next *= 2u;
  }
  unsigned char *grown = (unsigned char *)realloc(buffer->data, next);
  if (grown == NULL) {
    set_error("out of memory");
    return -1;
  }
  buffer->data = grown;
  buffer->capacity = next;
  return 0;
}

static int buffer_append(ByteBuffer *buffer, const void *bytes, size_t count) {
  if (buffer_reserve(buffer, count) != 0) {
    return -1;
  }
  if (count > 0) {
    memcpy(buffer->data + buffer->length, bytes, count);
    buffer->length += count;
  }
  return 0;
}

static int buffer_u32(ByteBuffer *buffer, uint32_t value) {
  unsigned char bytes[4];
  bytes[0] = (unsigned char)(value & 0xffu);
  bytes[1] = (unsigned char)((value >> 8) & 0xffu);
  bytes[2] = (unsigned char)((value >> 16) & 0xffu);
  bytes[3] = (unsigned char)((value >> 24) & 0xffu);
  return buffer_append(buffer, bytes, 4u);
}

typedef struct {
  char **items;
  size_t length;
  size_t capacity;
} NameList;

static void names_free(NameList *names) {
  for (size_t i = 0; i < names->length; i++) {
    free(names->items[i]);
  }
  free(names->items);
  names->items = NULL;
  names->length = 0;
  names->capacity = 0;
}

static int names_push(NameList *names, const char *name) {
  if (names->length == names->capacity) {
    size_t next = names->capacity == 0 ? 32u : names->capacity * 2u;
    char **grown = (char **)realloc(names->items, next * sizeof(char *));
    if (grown == NULL) {
      set_error("out of memory");
      return -1;
    }
    names->items = grown;
    names->capacity = next;
  }
  char *copy = strdup(name);
  if (copy == NULL) {
    set_error("out of memory");
    return -1;
  }
  names->items[names->length++] = copy;
  return 0;
}

static int compare_names(const void *left, const void *right) {
  const char *const *a = (const char *const *)left;
  const char *const *b = (const char *const *)right;
  return strcmp(*a, *b);
}

typedef struct {
  ByteBuffer listing;
  uint32_t entry_count;
  dev_t *active_dev;
  ino_t *active_ino;
  size_t active_length;
  size_t active_capacity;
  uint64_t directory_visits;
} ScanState;

static int scan_active_push(ScanState *state, dev_t dev, ino_t ino) {
  if (state->active_length == state->active_capacity) {
    size_t next = state->active_capacity == 0 ? 64u : state->active_capacity * 2u;
    dev_t *grown_dev = (dev_t *)realloc(state->active_dev, next * sizeof(dev_t));
    if (grown_dev == NULL) {
      set_error("out of memory");
      return -1;
    }
    state->active_dev = grown_dev;
    ino_t *grown_ino = (ino_t *)realloc(state->active_ino, next * sizeof(ino_t));
    if (grown_ino == NULL) {
      set_error("out of memory");
      return -1;
    }
    state->active_ino = grown_ino;
    state->active_capacity = next;
  }
  state->active_dev[state->active_length] = dev;
  state->active_ino[state->active_length] = ino;
  state->active_length++;
  return 0;
}

static int scan_active_contains(const ScanState *state, dev_t dev, ino_t ino) {
  for (size_t i = 0; i < state->active_length; i++) {
    if (state->active_dev[i] == dev && state->active_ino[i] == ino) {
      return 1;
    }
  }
  return 0;
}

static int scan_directory(const EmoonRoot *root, ScanState *state, int dir_fd,
                          const char *logical_prefix, int depth) {
  if (depth > EMOON_MAX_SCAN_DEPTH) {
    set_error("directory nesting exceeds %d levels: %s", EMOON_MAX_SCAN_DEPTH,
              logical_prefix[0] != '\0' ? logical_prefix : ".");
    return -1;
  }
  int duplicated = dup_cloexec(dir_fd);
  if (duplicated < 0) {
    set_error("cannot duplicate directory descriptor: %s", strerror(errno));
    return -1;
  }
  DIR *directory = fdopendir(duplicated);
  if (directory == NULL) {
    set_error("cannot read directory '%s': %s",
              logical_prefix[0] != '\0' ? logical_prefix : ".", strerror(errno));
    (void)close(duplicated);
    return -1;
  }
  NameList names = {0};
  int ok = 1;
  for (;;) {
    errno = 0;
    struct dirent *entry = readdir(directory);
    if (entry == NULL) {
      if (errno != 0) {
        set_error("cannot list directory '%s': %s",
                  logical_prefix[0] != '\0' ? logical_prefix : ".", strerror(errno));
        ok = 0;
      }
      break;
    }
    const char *name = entry->d_name;
    if (strcmp(name, ".") == 0 || strcmp(name, "..") == 0) {
      continue;
    }
    if (names_push(&names, name) != 0) {
      ok = 0;
      break;
    }
  }
  (void)closedir(directory);
  if (!ok) {
    names_free(&names);
    return -1;
  }
  if (names.length > 1u) {
    qsort(names.items, names.length, sizeof(char *), compare_names);
  }

  size_t prefix_len = strlen(logical_prefix);
  for (size_t index = 0; index < names.length; index++) {
    const char *name = names.items[index];
    size_t name_len = strlen(name);
    size_t child_len = prefix_len == 0 ? name_len : prefix_len + 1u + name_len;
    if (child_len > EMOON_MAX_PATH_BYTES) {
      set_error("path exceeds %u bytes while scanning directory '%s'", EMOON_MAX_PATH_BYTES,
                logical_prefix[0] != '\0' ? logical_prefix : ".");
      ok = 0;
      break;
    }
    char *child = (char *)malloc(child_len + 1u);
    if (child == NULL) {
      set_error("out of memory");
      ok = 0;
      break;
    }
    if (prefix_len == 0) {
      memcpy(child, name, name_len + 1u);
    } else {
      memcpy(child, logical_prefix, prefix_len);
      child[prefix_len] = '/';
      memcpy(child + prefix_len + 1u, name, name_len + 1u);
    }

    int child_fd = -1;
    struct stat st;
    if (resolve_relative(root->fd, child, &child_fd, &st) != 0) {
      free(child);
      ok = 0;
      break;
    }
    if (S_ISDIR(st.st_mode)) {
      if (scan_active_contains(state, st.st_dev, st.st_ino)) {
        set_error("directory traversal loop detected (symbolic link to an active ancestor): %s",
                  child);
        (void)close(child_fd);
        free(child);
        ok = 0;
        break;
      }
      if (state->directory_visits >= EMOON_MAX_SCAN_VISITS) {
        set_error("too many directories while scanning (limit %u)", EMOON_MAX_SCAN_VISITS);
        (void)close(child_fd);
        free(child);
        ok = 0;
        break;
      }
      state->directory_visits++;
      if (scan_active_push(state, st.st_dev, st.st_ino) != 0) {
        (void)close(child_fd);
        free(child);
        ok = 0;
        break;
      }
      int nested = scan_directory(root, state, child_fd, child, depth + 1);
      state->active_length--;
      (void)close(child_fd);
      free(child);
      if (nested != 0) {
        ok = 0;
        break;
      }
      continue;
    }
    if (S_ISREG(st.st_mode)) {
      if (state->entry_count >= EMOON_MAX_SCAN_ENTRIES) {
        set_error("distribution contains more than %u files", EMOON_MAX_SCAN_ENTRIES);
        (void)close(child_fd);
        free(child);
        ok = 0;
        break;
      }
      unsigned char executable = (st.st_mode & 0111) != 0 ? 1u : 0u;
      int appended = buffer_u32(&state->listing, (uint32_t)child_len);
      if (appended == 0) {
        appended = buffer_append(&state->listing, child, child_len);
      }
      if (appended == 0) {
        appended = buffer_append(&state->listing, &executable, 1u);
      }
      if (appended != 0) {
        (void)close(child_fd);
        free(child);
        ok = 0;
        break;
      }
      state->entry_count++;
      (void)close(child_fd);
      free(child);
      continue;
    }
    set_error("unsupported non-regular file in distribution: %s", child);
    (void)close(child_fd);
    free(child);
    ok = 0;
    break;
  }
  names_free(&names);
  return ok ? 0 : -1;
}

moonbit_bytes_t emoon_pack_scan(uint64_t root_handle) {
  clear_error();
  EmoonRoot *root = (EmoonRoot *)(uintptr_t)root_handle;
  if (root == NULL) {
    set_error("invalid distribution root handle");
    return moonbit_make_bytes(0, 0);
  }
  ScanState state = {0};
  unsigned char placeholder[4] = {0, 0, 0, 0};
  if (buffer_append(&state.listing, placeholder, 4u) != 0) {
    return moonbit_make_bytes(0, 0);
  }
  if (scan_active_push(&state, root->dev, root->ino) != 0) {
    free(state.listing.data);
    return moonbit_make_bytes(0, 0);
  }
  state.directory_visits = 1;
  int status = scan_directory(root, &state, root->fd, "", 0);
  if (status == 0) {
    uint32_t count = state.entry_count;
    state.listing.data[0] = (unsigned char)(count & 0xffu);
    state.listing.data[1] = (unsigned char)((count >> 8) & 0xffu);
    state.listing.data[2] = (unsigned char)((count >> 16) & 0xffu);
    state.listing.data[3] = (unsigned char)((count >> 24) & 0xffu);
    if (state.listing.length > (size_t)INT32_MAX) {
      set_error("scanned listing is too large");
      status = -1;
    }
  }
  moonbit_bytes_t result;
  if (status == 0) {
    result = moonbit_make_bytes((int32_t)state.listing.length, 0);
    memcpy(result, state.listing.data, state.listing.length);
  } else {
    result = moonbit_make_bytes(0, 0);
  }
  free(state.listing.data);
  free(state.active_dev);
  free(state.active_ino);
  return result;
}

// ---------------------------------------------------------------------------
// Safe source/runtime readers
// ---------------------------------------------------------------------------

typedef struct {
  int fd;
  uint64_t size;
  uint32_t mode;
  dev_t dev;
  ino_t ino;
  char *real_path;
} EmoonReader;

static int validate_logical_relative(const char *path) {
  size_t length = strlen(path);
  if (length == 0 || length > EMOON_MAX_PATH_BYTES) {
    set_error("invalid source path length");
    return -1;
  }
  if (path[0] == '/') {
    set_error("source path must be relative to the distribution root: %s", path);
    return -1;
  }
  if (path[length - 1u] == '/') {
    set_error("source path must name a file: %s", path);
    return -1;
  }
  size_t start = 0;
  for (size_t i = 0; i <= length; i++) {
    if (i == length || path[i] == '/') {
      size_t comp_len = i - start;
      if (comp_len == 0) {
        set_error("source path has an empty component: %s", path);
        return -1;
      }
      if ((comp_len == 1u && path[start] == '.') ||
          (comp_len == 2u && path[start] == '.' && path[start + 1u] == '.')) {
        set_error("source path must not contain '.' or '..': %s", path);
        return -1;
      }
      start = i + 1u;
    }
  }
  return 0;
}

uint64_t emoon_pack_source_open(uint64_t root_handle, moonbit_bytes_t path,
                                int32_t path_len) {
  clear_error();
  EmoonRoot *root = (EmoonRoot *)(uintptr_t)root_handle;
  if (root == NULL) {
    set_error("invalid distribution root handle");
    return 0;
  }
  char *relative = copy_mb_bytes(path, path_len, "source path");
  if (relative == NULL) {
    return 0;
  }
  if (validate_logical_relative(relative) != 0) {
    free(relative);
    return 0;
  }
  int fd = -1;
  struct stat st;
  if (resolve_relative(root->fd, relative, &fd, &st) != 0) {
    free(relative);
    return 0;
  }
  if (!S_ISREG(st.st_mode)) {
    set_error("distribution member is not a regular file: %s", relative);
    (void)close(fd);
    free(relative);
    return 0;
  }
  if (st.st_size < 0) {
    set_error("distribution member has a negative size: %s", relative);
    (void)close(fd);
    free(relative);
    return 0;
  }
  EmoonReader *reader = (EmoonReader *)calloc(1, sizeof(EmoonReader));
  if (reader == NULL) {
    set_error("out of memory");
    (void)close(fd);
    free(relative);
    return 0;
  }
  reader->fd = fd;
  reader->size = (uint64_t)st.st_size;
  reader->mode = (uint32_t)(st.st_mode & 07777);
  reader->dev = st.st_dev;
  reader->ino = st.st_ino;
  free(relative);
  return (uint64_t)(uintptr_t)reader;
}

uint64_t emoon_pack_runtime_open(moonbit_bytes_t path, int32_t path_len) {
  clear_error();
  char *raw = copy_mb_bytes(path, path_len, "runtime path");
  if (raw == NULL) {
    return 0;
  }
  size_t raw_len = strlen(raw);
  if (raw_len > 1u && raw[raw_len - 1u] == '/') {
    set_error("runtime path must name a regular file, not a directory: %s", raw);
    free(raw);
    return 0;
  }
  struct stat lst;
  if (lstat(raw, &lst) == 0 && S_ISLNK(lst.st_mode)) {
    set_error("runtime path must not be a symbolic link: %s", raw);
    free(raw);
    return 0;
  }
  int fd = open(raw, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK);
  if (fd < 0) {
    int saved = errno;
    if (saved == ELOOP || saved == EMLINK) {
      set_error("runtime path must not be a symbolic link: %s", raw);
    } else {
      set_error("cannot open runtime executable '%s': %s", raw, strerror(saved));
    }
    free(raw);
    return 0;
  }
  struct stat st;
  if (fstat(fd, &st) != 0) {
    set_error("cannot stat runtime executable '%s': %s", raw, strerror(errno));
    (void)close(fd);
    free(raw);
    return 0;
  }
  if (!S_ISREG(st.st_mode)) {
    set_error("runtime path is not a regular file: %s", raw);
    (void)close(fd);
    free(raw);
    return 0;
  }
  if (st.st_size <= 0) {
    set_error("runtime executable is empty: %s", raw);
    (void)close(fd);
    free(raw);
    return 0;
  }
  char *real = fd_canonical_path(fd);
  if (real == NULL) {
    real = realpath(raw, NULL);
  }
  if (real == NULL) {
    real = strdup(raw);
  }
  EmoonReader *reader = (EmoonReader *)calloc(1, sizeof(EmoonReader));
  if (reader == NULL) {
    set_error("out of memory");
    free(real);
    (void)close(fd);
    free(raw);
    return 0;
  }
  reader->fd = fd;
  reader->size = (uint64_t)st.st_size;
  reader->mode = (uint32_t)(st.st_mode & 07777);
  reader->dev = st.st_dev;
  reader->ino = st.st_ino;
  reader->real_path = real;
  free(raw);
  return (uint64_t)(uintptr_t)reader;
}

int32_t emoon_pack_reader_read(uint64_t handle, moonbit_bytes_t buffer, int32_t capacity) {
  clear_error();
  EmoonReader *reader = (EmoonReader *)(uintptr_t)handle;
  if (reader == NULL) {
    set_error("invalid reader handle");
    return -1;
  }
  if (buffer == NULL || capacity <= 0 || capacity > EMOON_MAX_READ_CHUNK ||
      Moonbit_array_length(buffer) < capacity) {
    set_error("invalid read buffer request (capacity %d)", (int)capacity);
    return -1;
  }
  size_t got = 0;
  size_t wanted = (size_t)capacity;
  while (got < wanted) {
    ssize_t count = read(reader->fd, (unsigned char *)buffer + got, wanted - got);
    if (count < 0) {
      if (errno == EINTR) {
        continue;
      }
      set_error("read failed: %s", strerror(errno));
      return -1;
    }
    if (count == 0) {
      break;
    }
    got += (size_t)count;
  }
  return (int32_t)got;
}

uint64_t emoon_pack_reader_size(uint64_t handle) {
  EmoonReader *reader = (EmoonReader *)(uintptr_t)handle;
  return reader != NULL ? reader->size : 0u;
}

int32_t emoon_pack_reader_mode(uint64_t handle) {
  EmoonReader *reader = (EmoonReader *)(uintptr_t)handle;
  return reader != NULL ? (int32_t)reader->mode : 0;
}

void emoon_pack_reader_close(uint64_t handle) {
  EmoonReader *reader = (EmoonReader *)(uintptr_t)handle;
  if (reader == NULL) {
    return;
  }
  if (reader->fd >= 0) {
    (void)close(reader->fd);
  }
  free(reader->real_path);
  free(reader);
}

// ---------------------------------------------------------------------------
// Output validation, staged sibling, atomic publication
// ---------------------------------------------------------------------------

typedef struct {
  int parent_fd;
  int temp_fd;
  int active;
  char *leaf;
  char temp_name[96];
} EmoonOutput;

static void fill_random_bytes(unsigned char out[16]) {
  size_t got = 0;
#if defined(__APPLE__) || defined(__linux__)
  if (getentropy(out, 16u) == 0) {
    return;
  }
#endif
  int fd = open("/dev/urandom", O_RDONLY | O_CLOEXEC);
  if (fd >= 0) {
    while (got < 16u) {
      ssize_t count = read(fd, out + got, 16u - got);
      if (count < 0) {
        if (errno == EINTR) {
          continue;
        }
        break;
      }
      if (count == 0) {
        break;
      }
      got += (size_t)count;
    }
    (void)close(fd);
    if (got == 16u) {
      return;
    }
  }
  static uint64_t counter = 0;
  uint64_t seed = ((uint64_t)time(NULL) << 32) ^ (uint64_t)getpid() ^
                  ((++counter) * UINT64_C(0x9E3779B97F4A7C15));
  for (int word = 0; word < 2; word++) {
    seed ^= seed << 13;
    seed ^= seed >> 7;
    seed ^= seed << 17;
    for (int byte = 0; byte < 8; byte++) {
      out[word * 8 + byte] = (unsigned char)(seed >> (8 * byte));
    }
  }
}

static int split_output_path(const char *out, char **parent_out, char **leaf_out) {
  size_t length = strlen(out);
  if (length == 0) {
    set_error("output path must not be empty");
    return -1;
  }
  if (out[length - 1u] == '/') {
    set_error("output path must name a file, not a directory: %s", out);
    return -1;
  }
  const char *slash = strrchr(out, '/');
  const char *leaf_start = slash != NULL ? slash + 1 : out;
  if (leaf_start[0] == '\0' || strcmp(leaf_start, ".") == 0 || strcmp(leaf_start, "..") == 0) {
    set_error("invalid output file name: %s", out);
    return -1;
  }
  char *leaf = strdup(leaf_start);
  if (leaf == NULL) {
    set_error("out of memory");
    return -1;
  }
  char *parent = NULL;
  if (slash == NULL) {
    parent = strdup(".");
  } else if (slash == out) {
    parent = strdup("/");
  } else {
    size_t plen = (size_t)(slash - out);
    while (plen > 1u && out[plen - 1u] == '/') {
      plen--;
    }
    parent = (char *)malloc(plen + 1u);
    if (parent != NULL) {
      memcpy(parent, out, plen);
      parent[plen] = '\0';
    }
  }
  if (parent == NULL) {
    set_error("out of memory");
    free(leaf);
    return -1;
  }
  *parent_out = parent;
  *leaf_out = leaf;
  return 0;
}

static uint64_t create_output_internal(EmoonRoot *root, EmoonReader *runtime,
                                       moonbit_bytes_t out_path, int32_t out_len) {
  clear_error();
  if (root == NULL) {
    set_error("invalid handle for output creation");
    return 0;
  }
  char *out = copy_mb_bytes(out_path, out_len, "output path");
  if (out == NULL) {
    return 0;
  }
  char *parent_arg = NULL;
  char *leaf = NULL;
  char *parent_real = NULL;
  char *candidate = NULL;
  int parent_fd = -1;
  int temp_fd = -1;
  int temp_created = 0;
  char temp_name[96] = {0};
  EmoonOutput *output = NULL;

  if (split_output_path(out, &parent_arg, &leaf) != 0) {
    goto fail;
  }
  parent_fd = open(parent_arg, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
  if (parent_fd < 0) {
    set_error("cannot open output parent directory '%s': %s", parent_arg, strerror(errno));
    goto fail;
  }
  parent_real = fd_canonical_path(parent_fd);
  if (parent_real == NULL) {
    parent_real = realpath(parent_arg, NULL);
  }
  if (parent_real == NULL) {
    set_error("cannot resolve output parent directory '%s': %s", parent_arg,
              strerror(errno));
    goto fail;
  }
  {
    size_t parent_len = strlen(parent_real);
    size_t leaf_len = strlen(leaf);
    candidate = (char *)malloc(parent_len + 1u + leaf_len + 1u);
    if (candidate == NULL) {
      set_error("out of memory");
      goto fail;
    }
    if (parent_len == 1u && parent_real[0] == '/') {
      candidate[0] = '/';
      memcpy(candidate + 1u, leaf, leaf_len + 1u);
    } else {
      memcpy(candidate, parent_real, parent_len);
      candidate[parent_len] = '/';
      memcpy(candidate + parent_len + 1u, leaf, leaf_len + 1u);
    }
  }

  if (path_is_within(candidate, root->real_path)) {
    set_error("output path must not be inside the distribution root: %s", out);
    goto fail;
  }

  {
    struct stat existing;
    if (fstatat(parent_fd, leaf, &existing, AT_SYMLINK_NOFOLLOW) == 0) {
      if (S_ISLNK(existing.st_mode)) {
        if (runtime == NULL) {
          set_error("output path must not be a symbolic link: %s", out);
          goto fail;
        }
        struct stat followed;
        if (fstatat(parent_fd, leaf, &followed, 0) == 0 &&
            followed.st_dev == runtime->dev && followed.st_ino == runtime->ino) {
          set_error("output path must not alias the runtime executable: %s", out);
        } else {
          set_error("output path must not be a symbolic link: %s", out);
        }
        goto fail;
      }
      if (!S_ISREG(existing.st_mode)) {
        set_error("output path exists and is not a regular file: %s", out);
        goto fail;
      }
      if (runtime != NULL &&
          existing.st_dev == runtime->dev && existing.st_ino == runtime->ino) {
        set_error("output path must not be the same file as the runtime executable: %s",
                  out);
        goto fail;
      }
    } else if (errno != ENOENT) {
      set_error("cannot inspect output path '%s': %s", out, strerror(errno));
      goto fail;
    }
  }
  if (runtime != NULL && runtime->real_path != NULL &&
      strcmp(candidate, runtime->real_path) == 0) {
    set_error("output path must not alias the runtime executable: %s", out);
    goto fail;
  }

  for (int attempt = 0; attempt < 128; attempt++) {
    unsigned char random[16];
    fill_random_bytes(random);
    static const char hex_digits[] = "0123456789abcdef";
    char hex[33];
    for (int i = 0; i < 16; i++) {
      hex[i * 2] = hex_digits[(random[i] >> 4) & 0x0f];
      hex[i * 2 + 1] = hex_digits[random[i] & 0x0f];
    }
    hex[32] = '\0';
    (void)snprintf(temp_name, sizeof(temp_name), ".emoon-pack.tmp-%ld-%s",
                   (long)getpid(), hex);
    temp_fd = openat(parent_fd, temp_name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,
                     0600);
    if (temp_fd >= 0) {
      temp_created = 1;
      break;
    }
    if (errno == EEXIST) {
      continue;
    }
    set_error("cannot create temporary output in '%s': %s", parent_real, strerror(errno));
    goto fail;
  }
  if (temp_fd < 0) {
    set_error("could not allocate a unique temporary output name in '%s'", parent_real);
    goto fail;
  }

  output = (EmoonOutput *)calloc(1, sizeof(EmoonOutput));
  if (output == NULL) {
    set_error("out of memory");
    goto fail;
  }
  output->parent_fd = parent_fd;
  output->temp_fd = temp_fd;
  output->active = 1;
  output->leaf = leaf;
  memcpy(output->temp_name, temp_name, sizeof(output->temp_name));
  free(parent_real);
  free(candidate);
  free(parent_arg);
  free(out);
  return (uint64_t)(uintptr_t)output;

fail:
  if (temp_created && parent_fd >= 0) {
    (void)unlinkat(parent_fd, temp_name, 0);
  }
  if (temp_fd >= 0) {
    (void)close(temp_fd);
  }
  if (parent_fd >= 0) {
    (void)close(parent_fd);
  }
  free(parent_real);
  free(candidate);
  free(parent_arg);
  free(leaf);
  free(out);
  return 0;
}

uint64_t emoon_pack_output_create(uint64_t root_handle, uint64_t runtime_handle,
                                  moonbit_bytes_t out_path, int32_t out_len) {
  EmoonRoot *root = (EmoonRoot *)(uintptr_t)root_handle;
  EmoonReader *runtime = (EmoonReader *)(uintptr_t)runtime_handle;
  if (root == NULL || runtime == NULL) {
    clear_error();
    set_error("invalid handle for output creation");
    return 0;
  }
  return create_output_internal(root, runtime, out_path, out_len);
}

// Image-only output has no runtime prefix to alias. Distribution-root
// containment, symlink rejection, and atomic sibling publication are
// otherwise identical to the tail-append output path.
uint64_t emoon_pack_image_output_create(uint64_t root_handle,
                                        moonbit_bytes_t out_path,
                                        int32_t out_len) {
  EmoonRoot *root = (EmoonRoot *)(uintptr_t)root_handle;
  if (root == NULL) {
    clear_error();
    set_error("invalid handle for image output creation");
    return 0;
  }
  return create_output_internal(root, NULL, out_path, out_len);
}

int32_t emoon_pack_output_write(uint64_t handle, moonbit_bytes_t data, int32_t offset,
                                int32_t length) {
  clear_error();
  EmoonOutput *output = (EmoonOutput *)(uintptr_t)handle;
  if (output == NULL || output->temp_fd < 0) {
    set_error("invalid output handle");
    return -1;
  }
  if (offset < 0 || length < 0 || data == NULL ||
      offset > Moonbit_array_length(data) || length > Moonbit_array_length(data) - offset) {
    set_error("invalid output write range");
    return -1;
  }
  const unsigned char *bytes = (const unsigned char *)data + (size_t)offset;
  size_t total = (size_t)length;
  size_t written = 0;
  while (written < total) {
    ssize_t count = write(output->temp_fd, bytes + written, total - written);
    if (count < 0) {
      if (errno == EINTR) {
        continue;
      }
      set_error("cannot write output: %s", strerror(errno));
      return -1;
    }
    if (count == 0) {
      set_error("cannot write output: write returned zero bytes");
      return -1;
    }
    written += (size_t)count;
  }
  return 0;
}

// Reopen the still-unpublished temporary sibling read-only so the builder can
// verify the exact bytes that landed in the filesystem before publication.
uint64_t emoon_pack_output_open_reader(uint64_t handle) {
  clear_error();
  EmoonOutput *output = (EmoonOutput *)(uintptr_t)handle;
  if (output == NULL || output->parent_fd < 0 || !output->active) {
    set_error("invalid or unpublished output handle");
    return 0;
  }
  int fd = openat(output->parent_fd, output->temp_name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
  if (fd < 0) {
    set_error("cannot reopen temporary output for verification: %s", strerror(errno));
    return 0;
  }
  struct stat st;
  if (fstat(fd, &st) != 0) {
    set_error("cannot stat temporary output for verification: %s", strerror(errno));
    (void)close(fd);
    return 0;
  }
  if (!S_ISREG(st.st_mode)) {
    set_error("temporary output is not a regular file");
    (void)close(fd);
    return 0;
  }
  EmoonReader *reader = (EmoonReader *)calloc(1, sizeof(EmoonReader));
  if (reader == NULL) {
    set_error("out of memory");
    (void)close(fd);
    return 0;
  }
  reader->fd = fd;
  reader->size = (uint64_t)st.st_size;
  reader->mode = (uint32_t)(st.st_mode & 07777);
  reader->dev = st.st_dev;
  reader->ino = st.st_ino;
  return (uint64_t)(uintptr_t)reader;
}

static int32_t finish_output(EmoonOutput *output, mode_t mode) {
  if (output == NULL || output->temp_fd < 0) {
    set_error("invalid output handle");
    return -1;
  }
  if (fchmod(output->temp_fd, mode) != 0) {
    set_error("cannot set output permissions: %s", strerror(errno));
    return -1;
  }
  if (fsync(output->temp_fd) != 0) {
    set_error("cannot fsync output file: %s", strerror(errno));
    return -1;
  }
  if (close(output->temp_fd) != 0) {
    int saved = errno;
    output->temp_fd = -1;
    set_error("cannot close output file: %s", strerror(saved));
    return -1;
  }
  output->temp_fd = -1;
  if (renameat(output->parent_fd, output->temp_name, output->parent_fd, output->leaf) != 0) {
    set_error("cannot atomically publish output '%s': %s", output->leaf, strerror(errno));
    return -1;
  }
  output->active = 0;
  if (fsync(output->parent_fd) != 0) {
    set_error("cannot fsync output directory after publishing: %s", strerror(errno));
    return -1;
  }
  return 0;
}

int32_t emoon_pack_output_finish(uint64_t handle, int32_t runtime_mode) {
  clear_error();
  EmoonOutput *output = (EmoonOutput *)(uintptr_t)handle;
  mode_t mode = (mode_t)(((unsigned)runtime_mode & 0777u) | (unsigned)(S_IRUSR | S_IXUSR));
  return finish_output(output, mode);
}

// Image-only outputs are plain data files, not executables. Apply an exact
// low mode (for --image-only, 0600) without adding execute bits.
int32_t emoon_pack_output_finish_exact(uint64_t handle, int32_t mode_value) {
  clear_error();
  EmoonOutput *output = (EmoonOutput *)(uintptr_t)handle;
  if (mode_value < 0 || (mode_value & ~0777) != 0) {
    set_error("invalid exact output mode");
    return -1;
  }
  return finish_output(output, (mode_t)mode_value);
}

void emoon_pack_output_abort(uint64_t handle) {
  EmoonOutput *output = (EmoonOutput *)(uintptr_t)handle;
  if (output == NULL) {
    return;
  }
  if (output->active && output->parent_fd >= 0) {
    (void)unlinkat(output->parent_fd, output->temp_name, 0);
    output->active = 0;
  }
  if (output->temp_fd >= 0) {
    (void)close(output->temp_fd);
    output->temp_fd = -1;
  }
  if (output->parent_fd >= 0) {
    (void)close(output->parent_fd);
    output->parent_fd = -1;
  }
  free(output->leaf);
  free(output);
}

// ---------------------------------------------------------------------------
// Extraction cache and image primitives (Phase 4, backward-compatible
// additions). These remain thin POSIX wrappers: cache-key policy, manifest
// verification, hashing, and directory ownership/mode policy live in the
// Pure MoonBit extractor. All failures set both a thread-local message and
// errno companion so the caller can distinguish ENOENT/EEXIST.
// ---------------------------------------------------------------------------

#define EMOON_MAX_COMPONENT_BYTES 4096
#define EMOON_MAX_IMAGE_READ 268435456
#define EMOON_MAX_LISTING_BYTES 268435456u
#define EMOON_MAX_LISTING_ENTRIES 1000000u
#define EMOON_MAX_REMOVE_DEPTH 512u

static _Thread_local int g_errno = 0;

static void clear_fs_error(void) {
  clear_error();
  g_errno = 0;
}

static void set_fs_error(int error_code, const char *format, ...) {
  g_errno = error_code;
  va_list args;
  va_start(args, format);
  (void)vsnprintf(g_error, sizeof(g_error), format, args);
  va_end(args);
}

int32_t emoon_pack_last_errno(void) { return (int32_t)g_errno; }

int32_t emoon_pack_host_os(void) {
#if defined(__APPLE__)
  return 0;
#elif defined(__linux__)
  return 1;
#else
  return 2;
#endif
}

int32_t emoon_pack_getpid(void) { return (int32_t)getpid(); }

uint32_t emoon_pack_geteuid(void) { return (uint32_t)geteuid(); }

int32_t emoon_pack_errno_noent(void) { return (int32_t)ENOENT; }

int32_t emoon_pack_errno_exist(void) { return (int32_t)EEXIST; }

void emoon_pack_ignore_sigxfsz(void) {
#if defined(SIGXFSZ)
  (void)signal(SIGXFSZ, SIG_IGN);
#endif
}

// Copy one single path component (no '/', NUL, '.', or '..'). The caller owns
// the returned buffer. Used by every dirfd primitive that accepts a name.
static char *copy_component(moonbit_bytes_t name, int32_t length,
                            const char *what) {
  if (name == NULL || length <= 0) {
    set_fs_error(EINVAL, "%s must not be empty", what);
    return NULL;
  }
  if (length > EMOON_MAX_COMPONENT_BYTES) {
    set_fs_error(ENAMETOOLONG, "%s is too long", what);
    return NULL;
  }
  const unsigned char *bytes = (const unsigned char *)name;
  if (memchr(bytes, '\0', (size_t)length) != NULL) {
    set_fs_error(EINVAL, "%s must not contain a NUL byte", what);
    return NULL;
  }
  if (memchr(bytes, '/', (size_t)length) != NULL) {
    set_fs_error(EINVAL, "%s must be a single path component", what);
    return NULL;
  }
  if ((length == 1 && bytes[0] == '.') ||
      (length == 2 && bytes[0] == '.' && bytes[1] == '.')) {
    set_fs_error(EINVAL, "%s must not be '.' or '..'", what);
    return NULL;
  }
  char *copy = (char *)malloc((size_t)length + 1u);
  if (copy == NULL) {
    set_fs_error(ENOMEM, "out of memory");
    return NULL;
  }
  memcpy(copy, bytes, (size_t)length);
  copy[length] = '\0';
  return copy;
}

// ---------------------------------------------------------------------------
// Image file handle with fd-based pread
// ---------------------------------------------------------------------------

typedef struct {
  int fd;
  uint64_t size;
} EmoonImage;

uint64_t emoon_pack_image_open(moonbit_bytes_t path, int32_t path_len) {
  clear_fs_error();
  if (path == NULL || path_len <= 0 || path_len > (int32_t)EMOON_MAX_PATH_BYTES ||
      memchr(path, '\0', (size_t)path_len) != NULL) {
    set_fs_error(EINVAL, "image path must be nonempty and contain no NUL byte");
    return 0;
  }
  char *copy = (char *)malloc((size_t)path_len + 1u);
  if (copy == NULL) {
    set_fs_error(ENOMEM, "out of memory");
    return 0;
  }
  memcpy(copy, path, (size_t)path_len);
  copy[path_len] = '\0';
  int fd;
  do {
    fd = open(copy, O_RDONLY | O_CLOEXEC | O_NOFOLLOW);
  } while (fd < 0 && errno == EINTR);
  if (fd < 0) {
    int saved = errno;
    set_fs_error(saved, "cannot open image '%s': %s", copy, strerror(saved));
    free(copy);
    return 0;
  }
  free(copy);
  struct stat status;
  if (fstat(fd, &status) != 0) {
    int saved = errno;
    set_fs_error(saved, "cannot inspect image: %s", strerror(saved));
    (void)close(fd);
    return 0;
  }
  if (!S_ISREG(status.st_mode)) {
    set_fs_error(EINVAL, "image is not a regular file");
    (void)close(fd);
    return 0;
  }
  if (status.st_size < 0) {
    set_fs_error(EINVAL, "image has a negative size");
    (void)close(fd);
    return 0;
  }
  EmoonImage *image = (EmoonImage *)calloc(1, sizeof(EmoonImage));
  if (image == NULL) {
    set_fs_error(ENOMEM, "out of memory");
    (void)close(fd);
    return 0;
  }
  image->fd = fd;
  image->size = (uint64_t)status.st_size;
  return (uint64_t)(uintptr_t)image;
}

uint64_t emoon_pack_image_size(uint64_t handle) {
  const EmoonImage *image = (const EmoonImage *)(uintptr_t)handle;
  if (image == NULL || image->fd < 0) {
    return 0;
  }
  return image->size;
}

// Raw descriptor owned by an open image handle. Used only by the packed/zstd
// fd-streaming decoder for legacy v1 extents; the descriptor remains owned by
// the handle and must not be closed by the caller.
int32_t emoon_pack_image_fd(uint64_t handle) {
  const EmoonImage *image = (const EmoonImage *)(uintptr_t)handle;
  if (image == NULL || image->fd < 0) {
    return -1;
  }
  return image->fd;
}

moonbit_bytes_t emoon_pack_image_read(uint64_t handle, uint64_t offset,
                                      int32_t length) {
  clear_fs_error();
  EmoonImage *image = (EmoonImage *)(uintptr_t)handle;
  if (image == NULL || image->fd < 0) {
    set_fs_error(EBADF, "invalid image handle");
    return moonbit_make_bytes(0, 0);
  }
  if (length < 0 || (uint64_t)length > (uint64_t)EMOON_MAX_IMAGE_READ) {
    set_fs_error(EINVAL, "invalid image read length");
    return moonbit_make_bytes(0, 0);
  }
  if (length == 0) {
    return moonbit_make_bytes(0, 0);
  }
  if (offset > image->size || (uint64_t)length > image->size - offset) {
    set_fs_error(EINVAL, "image read is out of bounds");
    return moonbit_make_bytes(0, 0);
  }
  moonbit_bytes_t out = moonbit_make_bytes(length, 0);
  if (out == NULL) {
    set_fs_error(ENOMEM, "out of memory");
    return moonbit_make_bytes(0, 0);
  }
  unsigned char *bytes = (unsigned char *)out;
  size_t got = 0;
  while (got < (size_t)length) {
    off_t position = (off_t)(offset + (uint64_t)got);
    ssize_t count = pread(image->fd, bytes + got, (size_t)length - got, position);
    if (count < 0) {
      if (errno == EINTR) {
        continue;
      }
      int saved = errno;
      set_fs_error(saved, "cannot read image: %s", strerror(saved));
      return moonbit_make_bytes(0, 0);
    }
    if (count == 0) {
      set_fs_error(EIO, "unexpected end of image");
      return moonbit_make_bytes(0, 0);
    }
    got += (size_t)count;
  }
  return out;
}

void emoon_pack_image_close(uint64_t handle) {
  EmoonImage *image = (EmoonImage *)(uintptr_t)handle;
  if (image == NULL) {
    return;
  }
  if (image->fd >= 0) {
    (void)close(image->fd);
    image->fd = -1;
  }
  free(image);
}

// ---------------------------------------------------------------------------
// Cryptographically secure random bytes (never falls back to weak PRNG)
// ---------------------------------------------------------------------------

static int secure_random_fill(unsigned char *out, size_t count) {
#if defined(__APPLE__) || defined(__linux__)
  size_t offset = 0;
  int entropy_ok = 1;
  while (offset < count) {
    size_t chunk = count - offset;
    if (chunk > 256u) {
      chunk = 256u;
    }
    if (getentropy(out + offset, chunk) != 0) {
      entropy_ok = 0;
      break;
    }
    offset += chunk;
  }
  if (entropy_ok) {
    return 0;
  }
#endif
  int fd;
  do {
    fd = open("/dev/urandom", O_RDONLY | O_CLOEXEC);
  } while (fd < 0 && errno == EINTR);
  if (fd < 0) {
    return -1;
  }
  size_t got = 0;
  int saved = 0;
  while (got < count) {
    ssize_t amount = read(fd, out + got, count - got);
    if (amount < 0) {
      if (errno == EINTR) {
        continue;
      }
      saved = errno;
      break;
    }
    if (amount == 0) {
      saved = EIO;
      break;
    }
    got += (size_t)amount;
  }
  (void)close(fd);
  if (got != count) {
    errno = saved != 0 ? saved : EIO;
    return -1;
  }
  return 0;
}

moonbit_bytes_t emoon_pack_secure_random(int32_t count) {
  clear_fs_error();
  if (count <= 0 || count > 256) {
    set_fs_error(EINVAL, "invalid random byte count");
    return moonbit_make_bytes(0, 0);
  }
  moonbit_bytes_t out = moonbit_make_bytes(count, 0);
  if (out == NULL) {
    set_fs_error(ENOMEM, "out of memory");
    return moonbit_make_bytes(0, 0);
  }
  if (secure_random_fill((unsigned char *)out, (size_t)count) != 0) {
    int saved = errno != 0 ? errno : EIO;
    set_fs_error(saved, "secure random source unavailable: %s", strerror(saved));
    return moonbit_make_bytes(0, 0);
  }
  return out;
}

// ---------------------------------------------------------------------------
// Directory descriptors: open, create, list, stat, unlink, rename, remove tree
// ---------------------------------------------------------------------------

static int openat_retry(int dirfd, const char *name, int flags, mode_t mode) {
  int fd;
  do {
    fd = openat(dirfd, name, flags, mode);
  } while (fd < 0 && errno == EINTR);
  return fd;
}

static void fs_pause_millis(long millis) {
  struct timespec pause;
  pause.tv_sec = millis / 1000L;
  pause.tv_nsec = (millis % 1000L) * 1000000L;
  while (nanosleep(&pause, &pause) != 0 && errno == EINTR) {
  }
}

// macOS APFS may transiently report ENOENT to openat(O_CREAT) when another
// process is concurrently creating the same directory entry. Retry only that
// errno for creation-style opens; every other error is reported immediately.
#define EMOON_CREATE_RETRY_ATTEMPTS 128

int32_t emoon_pack_fs_open_root(void) {
  clear_fs_error();
  int fd = openat_retry(AT_FDCWD, "/", O_RDONLY | O_DIRECTORY | O_CLOEXEC, 0);
  if (fd < 0) {
    int saved = errno;
    set_fs_error(saved, "cannot open filesystem root: %s", strerror(saved));
  }
  return (int32_t)fd;
}

int32_t emoon_pack_fs_open_dir_at(int32_t parent, moonbit_bytes_t name,
                                  int32_t length) {
  clear_fs_error();
  char *component = copy_component(name, length, "directory name");
  if (component == NULL) {
    return -1;
  }
  int fd = openat_retry(parent, component,
                        O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC, 0);
  if (fd < 0) {
    int saved = errno;
    set_fs_error(saved, "cannot open directory '%s': %s", component,
                 strerror(saved));
  }
  free(component);
  return (int32_t)fd;
}

// Bounded-retry directory open for callers that just created (or observed a
// concurrent mkdir of) the directory. Retries only ENOENT for the APFS
// create-vs-lookup race; other errors and persistent absence still fail.
int32_t emoon_pack_fs_open_dir_retry_at(int32_t parent, moonbit_bytes_t name,
                                        int32_t length) {
  clear_fs_error();
  char *component = copy_component(name, length, "directory name");
  if (component == NULL) {
    return -1;
  }
  int fd = -1;
  for (int attempt = 0; attempt < EMOON_CREATE_RETRY_ATTEMPTS; attempt++) {
    fd = openat_retry(parent, component,
                      O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC, 0);
    if (fd >= 0 || errno != ENOENT) {
      break;
    }
    fs_pause_millis(1L);
  }
  if (fd < 0) {
    int saved = errno;
    set_fs_error(saved, "cannot open directory '%s': %s", component,
                 strerror(saved));
  }
  free(component);
  return (int32_t)fd;
}

int32_t emoon_pack_fs_mkdir_at(int32_t parent, moonbit_bytes_t name,
                               int32_t length, int32_t mode) {
  clear_fs_error();
  if (mode < 0 || (mode & ~0777) != 0) {
    set_fs_error(EINVAL, "invalid directory mode");
    return -1;
  }
  char *component = copy_component(name, length, "directory name");
  if (component == NULL) {
    return -1;
  }
  int result;
  do {
    result = mkdirat(parent, component, (mode_t)mode);
  } while (result != 0 && errno == EINTR);
  if (result != 0) {
    int saved = errno;
    set_fs_error(saved, "cannot create directory '%s': %s", component,
                 strerror(saved));
  }
  free(component);
  return result;
}

int32_t emoon_pack_fs_unlink_at(int32_t parent, moonbit_bytes_t name,
                                int32_t length, int32_t flags) {
  clear_fs_error();
  if (flags != 0 && flags != AT_REMOVEDIR) {
    set_fs_error(EINVAL, "invalid unlink flags");
    return -1;
  }
  char *component = copy_component(name, length, "unlink name");
  if (component == NULL) {
    return -1;
  }
  int result;
  do {
    result = unlinkat(parent, component, flags);
  } while (result != 0 && errno == EINTR);
  if (result != 0) {
    int saved = errno;
    set_fs_error(saved, "cannot unlink '%s': %s", component, strerror(saved));
  }
  free(component);
  return result;
}

int32_t emoon_pack_fs_rename_at(int32_t old_parent, moonbit_bytes_t old_name,
                                int32_t old_length, int32_t new_parent,
                                moonbit_bytes_t new_name, int32_t new_length) {
  clear_fs_error();
  char *old_component = copy_component(old_name, old_length, "rename source");
  if (old_component == NULL) {
    return -1;
  }
  char *new_component = copy_component(new_name, new_length, "rename target");
  if (new_component == NULL) {
    free(old_component);
    return -1;
  }
  int result;
  do {
    result = renameat(old_parent, old_component, new_parent, new_component);
  } while (result != 0 && errno == EINTR);
  if (result != 0) {
    int saved = errno;
    set_fs_error(saved, "cannot rename '%s' to '%s': %s", old_component,
                 new_component, strerror(saved));
  }
  free(old_component);
  free(new_component);
  return result;
}

int32_t emoon_pack_fs_fsync(int32_t fd) {
  clear_fs_error();
  if (fd < 0) {
    set_fs_error(EBADF, "invalid descriptor for fsync");
    return -1;
  }
  int result;
  do {
    result = fsync(fd);
  } while (result != 0 && errno == EINTR);
  if (result != 0) {
    int saved = errno;
    set_fs_error(saved, "cannot fsync descriptor: %s", strerror(saved));
  }
  return result;
}

int32_t emoon_pack_fs_fchmod(int32_t fd, int32_t mode) {
  clear_fs_error();
  if (fd < 0) {
    set_fs_error(EBADF, "invalid descriptor for fchmod");
    return -1;
  }
  if (mode < 0 || (mode & ~0777) != 0) {
    set_fs_error(EINVAL, "invalid permission mode");
    return -1;
  }
  int result;
  do {
    result = fchmod(fd, (mode_t)mode);
  } while (result != 0 && errno == EINTR);
  if (result != 0) {
    int saved = errno;
    set_fs_error(saved, "cannot change permissions: %s", strerror(saved));
  }
  return result;
}

int32_t emoon_pack_fs_close(int32_t fd) {
  clear_fs_error();
  if (fd < 0) {
    set_fs_error(EBADF, "invalid descriptor for close");
    return -1;
  }
  int result = close(fd);
  if (result != 0) {
    int saved = errno;
    set_fs_error(saved, "cannot close descriptor: %s", strerror(saved));
  }
  return result;
}

typedef struct {
  unsigned char *data;
  size_t length;
  size_t capacity;
} FsListing;

static int fs_listing_reserve(FsListing *listing, size_t extra) {
  if (extra > SIZE_MAX - listing->length) {
    return -1;
  }
  size_t needed = listing->length + extra;
  if (needed <= listing->capacity) {
    return 0;
  }
  size_t next = listing->capacity == 0 ? 256u : listing->capacity;
  while (next < needed) {
    if (next > SIZE_MAX / 2u) {
      return -1;
    }
    next *= 2u;
  }
  unsigned char *grown = (unsigned char *)realloc(listing->data, next);
  if (grown == NULL) {
    return -1;
  }
  listing->data = grown;
  listing->capacity = next;
  return 0;
}

static int fs_listing_append(FsListing *listing, const void *bytes,
                             size_t count) {
  if (fs_listing_reserve(listing, count) != 0) {
    return -1;
  }
  memcpy(listing->data + listing->length, bytes, count);
  listing->length += count;
  return 0;
}

static int fs_listing_u32(FsListing *listing, uint32_t value) {
  unsigned char encoded[4];
  encoded[0] = (unsigned char)(value & 0xffu);
  encoded[1] = (unsigned char)((value >> 8) & 0xffu);
  encoded[2] = (unsigned char)((value >> 16) & 0xffu);
  encoded[3] = (unsigned char)((value >> 24) & 0xffu);
  return fs_listing_append(listing, encoded, sizeof(encoded));
}

moonbit_bytes_t emoon_pack_fs_list_dir(int32_t fd) {
  clear_fs_error();
  moonbit_bytes_t empty = moonbit_make_bytes(0, 0);
  if (fd < 0) {
    set_fs_error(EBADF, "invalid directory descriptor");
    return empty;
  }
  int reopened = openat_retry(fd, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC, 0);
  if (reopened < 0) {
    int saved = errno;
    set_fs_error(saved, "cannot reopen directory for listing: %s",
                 strerror(saved));
    return empty;
  }
  DIR *stream = fdopendir(reopened);
  if (stream == NULL) {
    int saved = errno;
    (void)close(reopened);
    set_fs_error(saved, "cannot list directory: %s", strerror(saved));
    return empty;
  }
  FsListing listing = {0};
  int saved = 0;
  uint32_t count = 0;
  if (fs_listing_u32(&listing, 0u) != 0) {
    saved = ENOMEM;
  }
  while (saved == 0) {
    errno = 0;
    struct dirent *item = readdir(stream);
    if (item == NULL) {
      if (errno != 0) {
        saved = errno;
      }
      break;
    }
    const char *child = item->d_name;
    size_t child_length = strlen(child);
    if (strcmp(child, ".") == 0 || strcmp(child, "..") == 0) {
      continue;
    }
    if (child_length == 0 || child_length > 255u ||
        (uint64_t)listing.length + 4u + (uint64_t)child_length >
            (uint64_t)EMOON_MAX_LISTING_BYTES ||
        count >= EMOON_MAX_LISTING_ENTRIES) {
      saved = EOVERFLOW;
      break;
    }
    if (fs_listing_u32(&listing, (uint32_t)child_length) != 0 ||
        fs_listing_append(&listing, child, child_length) != 0) {
      saved = ENOMEM;
      break;
    }
    count += 1;
  }
  (void)closedir(stream);
  if (saved != 0) {
    free(listing.data);
    set_fs_error(saved, "cannot list directory: %s", strerror(saved));
    return empty;
  }
  listing.data[0] = (unsigned char)(count & 0xffu);
  listing.data[1] = (unsigned char)((count >> 8) & 0xffu);
  listing.data[2] = (unsigned char)((count >> 16) & 0xffu);
  listing.data[3] = (unsigned char)((count >> 24) & 0xffu);
  if (listing.length > (size_t)INT32_MAX) {
    free(listing.data);
    set_fs_error(EOVERFLOW, "directory listing is too large");
    return empty;
  }
  moonbit_bytes_t result = moonbit_make_bytes((int32_t)listing.length, 0);
  if (result != NULL && listing.length > 0) {
    memcpy(result, listing.data, listing.length);
  }
  free(listing.data);
  return result;
}

static void put_u32_le(unsigned char *out, uint32_t value) {
  out[0] = (unsigned char)(value & 0xffu);
  out[1] = (unsigned char)((value >> 8) & 0xffu);
  out[2] = (unsigned char)((value >> 16) & 0xffu);
  out[3] = (unsigned char)((value >> 24) & 0xffu);
}

static void put_u64_le(unsigned char *out, uint64_t value) {
  for (int index = 0; index < 8; index++) {
    out[index] = (unsigned char)((value >> (8 * index)) & 0xffu);
  }
}

static moonbit_bytes_t stat_to_bytes(const struct stat *status) {
  moonbit_bytes_t out = moonbit_make_bytes(48, 0);
  if (out == NULL) {
    return out;
  }
  unsigned char *bytes = (unsigned char *)out;
  put_u32_le(bytes + 0, (uint32_t)status->st_mode);
  put_u32_le(bytes + 4, (uint32_t)status->st_uid);
  put_u32_le(bytes + 8, (uint32_t)status->st_gid);
  put_u32_le(bytes + 12, 0u);
  put_u64_le(bytes + 16, (uint64_t)status->st_nlink);
  put_u64_le(bytes + 24,
             status->st_size < 0 ? 0u : (uint64_t)status->st_size);
  put_u64_le(bytes + 32, (uint64_t)status->st_dev);
  put_u64_le(bytes + 40, (uint64_t)status->st_ino);
  return out;
}

moonbit_bytes_t emoon_pack_fs_stat_at(int32_t parent, moonbit_bytes_t name,
                                      int32_t length) {
  clear_fs_error();
  moonbit_bytes_t empty = moonbit_make_bytes(0, 0);
  char *component = copy_component(name, length, "stat name");
  if (component == NULL) {
    return empty;
  }
  struct stat status;
  int result;
  do {
    result = fstatat(parent, component, &status, AT_SYMLINK_NOFOLLOW);
  } while (result != 0 && errno == EINTR);
  if (result != 0) {
    int saved = errno;
    set_fs_error(saved, "cannot stat '%s': %s", component, strerror(saved));
    free(component);
    return empty;
  }
  free(component);
  moonbit_bytes_t encoded = stat_to_bytes(&status);
  if (encoded == NULL) {
    set_fs_error(ENOMEM, "out of memory");
    return empty;
  }
  return encoded;
}

moonbit_bytes_t emoon_pack_fs_stat_fd(int32_t fd) {
  clear_fs_error();
  moonbit_bytes_t empty = moonbit_make_bytes(0, 0);
  if (fd < 0) {
    set_fs_error(EBADF, "invalid descriptor for fstat");
    return empty;
  }
  struct stat status;
  int result;
  do {
    result = fstat(fd, &status);
  } while (result != 0 && errno == EINTR);
  if (result != 0) {
    int saved = errno;
    set_fs_error(saved, "cannot fstat descriptor: %s", strerror(saved));
    return empty;
  }
  moonbit_bytes_t encoded = stat_to_bytes(&status);
  if (encoded == NULL) {
    set_fs_error(ENOMEM, "out of memory");
    return empty;
  }
  return encoded;
}

int32_t emoon_pack_fs_open_read_at(int32_t parent, moonbit_bytes_t name,
                                   int32_t length) {
  clear_fs_error();
  char *component = copy_component(name, length, "file name");
  if (component == NULL) {
    return -1;
  }
  int fd = openat_retry(parent, component, O_RDONLY | O_NOFOLLOW | O_CLOEXEC, 0);
  if (fd < 0) {
    int saved = errno;
    set_fs_error(saved, "cannot open file '%s' for reading: %s", component,
                 strerror(saved));
  }
  free(component);
  return (int32_t)fd;
}

int32_t emoon_pack_fs_open_create_at(int32_t parent, moonbit_bytes_t name,
                                     int32_t length, int32_t mode) {
  clear_fs_error();
  if (mode < 0 || (mode & ~0777) != 0) {
    set_fs_error(EINVAL, "invalid file mode");
    return -1;
  }
  char *component = copy_component(name, length, "file name");
  if (component == NULL) {
    return -1;
  }
  int fd = -1;
  for (int attempt = 0; attempt < EMOON_CREATE_RETRY_ATTEMPTS; attempt++) {
    fd = openat_retry(parent, component,
                      O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,
                      (mode_t)mode);
    if (fd >= 0 || errno != ENOENT) {
      break;
    }
    fs_pause_millis(1L);
  }
  if (fd < 0) {
    int saved = errno;
    set_fs_error(saved, "cannot create file '%s': %s", component,
                 strerror(saved));
  }
  free(component);
  return (int32_t)fd;
}

int32_t emoon_pack_fs_open_lock_at(int32_t parent, moonbit_bytes_t name,
                                   int32_t length) {
  clear_fs_error();
  char *component = copy_component(name, length, "lock name");
  if (component == NULL) {
    return -1;
  }
  int fd = -1;
  for (int attempt = 0; attempt < EMOON_CREATE_RETRY_ATTEMPTS; attempt++) {
    fd = openat_retry(parent, component,
                      O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd >= 0 || errno != ENOENT) {
      break;
    }
    fs_pause_millis(1L);
  }
  if (fd < 0) {
    int saved = errno;
    set_fs_error(saved, "cannot open lock '%s': %s", component,
                 strerror(saved));
  }
  free(component);
  return (int32_t)fd;
}

int32_t emoon_pack_fs_flock_exclusive(int32_t fd) {
  clear_fs_error();
  if (fd < 0) {
    set_fs_error(EBADF, "invalid lock descriptor");
    return -1;
  }
  int result;
  do {
    result = flock(fd, LOCK_EX);
  } while (result != 0 && errno == EINTR);
  if (result != 0) {
    int saved = errno;
    set_fs_error(saved, "cannot acquire exclusive lock: %s", strerror(saved));
  }
  return result;
}

int32_t emoon_pack_fs_read(int32_t fd, moonbit_bytes_t buffer,
                           int32_t buffer_offset, int32_t capacity) {
  clear_fs_error();
  if (fd < 0) {
    set_fs_error(EBADF, "invalid descriptor for read");
    return -1;
  }
  if (buffer == NULL || buffer_offset < 0 || capacity < 0 ||
      buffer_offset > Moonbit_array_length(buffer) ||
      capacity > Moonbit_array_length(buffer) - buffer_offset) {
    set_fs_error(EINVAL, "invalid read buffer range");
    return -1;
  }
  if (capacity == 0) {
    return 0;
  }
  ssize_t count;
  do {
    count = read(fd, (unsigned char *)buffer + (size_t)buffer_offset,
                 (size_t)capacity);
  } while (count < 0 && errno == EINTR);
  if (count < 0) {
    int saved = errno;
    set_fs_error(saved, "cannot read file: %s", strerror(saved));
    return -1;
  }
  if (count > (ssize_t)INT32_MAX) {
    set_fs_error(EOVERFLOW, "read result is too large");
    return -1;
  }
  return (int32_t)count;
}

int32_t emoon_pack_fs_write(int32_t fd, moonbit_bytes_t data,
                            int32_t offset, int32_t length) {
  clear_fs_error();
  if (fd < 0) {
    set_fs_error(EBADF, "invalid descriptor for write");
    return -1;
  }
  if (data == NULL || offset < 0 || length < 0 ||
      offset > Moonbit_array_length(data) ||
      length > Moonbit_array_length(data) - offset) {
    set_fs_error(EINVAL, "invalid write buffer range");
    return -1;
  }
  if (length == 0) {
    return 0;
  }
  const unsigned char *bytes = (const unsigned char *)data + (size_t)offset;
  size_t total = (size_t)length;
  size_t written = 0;
  while (written < total) {
    ssize_t count = write(fd, bytes + written, total - written);
    if (count < 0) {
      if (errno == EINTR) {
        continue;
      }
      int saved = errno;
      set_fs_error(saved, "cannot write file: %s", strerror(saved));
      return -1;
    }
    if (count == 0) {
      set_fs_error(EIO, "cannot write file: write returned zero bytes");
      return -1;
    }
    written += (size_t)count;
  }
  return 0;
}

// Remove one path component without following symlinks. Directories are
// opened with O_NOFOLLOW|O_DIRECTORY and traversed via dirfd; symlinks and
// every non-directory are unlinked with unlinkat. Missing entries succeed.
static int remove_tree_entry(int parent, const char *name, unsigned depth) {
  if (depth > EMOON_MAX_REMOVE_DEPTH) {
    set_fs_error(ELOOP, "cache tree is too deep to remove safely");
    return -1;
  }
  struct stat status;
  int result;
  do {
    result = fstatat(parent, name, &status, AT_SYMLINK_NOFOLLOW);
  } while (result != 0 && errno == EINTR);
  if (result != 0) {
    if (errno == ENOENT) {
      return 0;
    }
    int saved = errno;
    set_fs_error(saved, "cannot inspect '%s' for removal: %s", name,
                 strerror(saved));
    return -1;
  }
  if (!S_ISDIR(status.st_mode)) {
    do {
      result = unlinkat(parent, name, 0);
    } while (result != 0 && errno == EINTR);
    if (result != 0 && errno != ENOENT) {
      int saved = errno;
      set_fs_error(saved, "cannot remove '%s': %s", name, strerror(saved));
      return -1;
    }
    return 0;
  }
  int directory = openat_retry(parent, name,
                               O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC,
                               0);
  if (directory < 0) {
    int saved = errno;
    if (saved == ENOENT) {
      return 0;
    }
    if (saved == ELOOP || saved == ENOTDIR) {
      // Raced from directory to symlink/file: unlink without following.
      do {
        result = unlinkat(parent, name, 0);
      } while (result != 0 && errno == EINTR);
      if (result == 0 || errno == ENOENT) {
        return 0;
      }
      saved = errno;
    }
    set_fs_error(saved, "cannot open '%s' for removal: %s", name,
                 strerror(saved));
    return -1;
  }
  struct stat opened;
  if (fstat(directory, &opened) != 0 || !S_ISDIR(opened.st_mode)) {
    int saved = errno != 0 ? errno : ENOTDIR;
    (void)close(directory);
    set_fs_error(saved, "cannot verify '%s' for removal", name);
    return -1;
  }
  DIR *stream = fdopendir(directory);
  if (stream == NULL) {
    int saved = errno;
    (void)close(directory);
    set_fs_error(saved, "cannot list '%s' for removal: %s", name,
                 strerror(saved));
    return -1;
  }
  int outcome = 0;
  for (;;) {
    errno = 0;
    struct dirent *item = readdir(stream);
    if (item == NULL) {
      if (errno != 0) {
        int saved = errno;
        set_fs_error(saved, "cannot list '%s' for removal: %s", name,
                     strerror(saved));
        outcome = -1;
      }
      break;
    }
    const char *child = item->d_name;
    if (strcmp(child, ".") == 0 || strcmp(child, "..") == 0) {
      continue;
    }
    char child_copy[256];
    size_t child_length = strlen(child);
    if (child_length == 0 || child_length >= sizeof(child_copy)) {
      set_fs_error(ENAMETOOLONG, "unexpected entry name while removing '%s'",
                   name);
      outcome = -1;
      break;
    }
    memcpy(child_copy, child, child_length + 1u);
    if (remove_tree_entry(dirfd(stream), child_copy, depth + 1u) != 0) {
      outcome = -1;
      break;
    }
  }
  (void)closedir(stream);
  if (outcome != 0) {
    return -1;
  }
  do {
    result = unlinkat(parent, name, AT_REMOVEDIR);
  } while (result != 0 && errno == EINTR);
  if (result != 0 && errno != ENOENT) {
    int saved = errno;
    set_fs_error(saved, "cannot remove directory '%s': %s", name,
                 strerror(saved));
    return -1;
  }
  return 0;
}

int32_t emoon_pack_fs_remove_tree_at(int32_t parent, moonbit_bytes_t name,
                                     int32_t length) {
  clear_fs_error();
  char *component = copy_component(name, length, "cleanup name");
  if (component == NULL) {
    return -1;
  }
  int result = remove_tree_entry(parent, component, 0);
  free(component);
  return result;
}

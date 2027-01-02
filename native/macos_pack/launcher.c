#include <errno.h>
#include <fcntl.h>
#include <ftw.h>
#include <inttypes.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include <zlib.h>
#ifdef __APPLE__
#include <CommonCrypto/CommonDigest.h>
#include <mach-o/getsect.h>
#include <mach-o/ldsyms.h>
#endif

// Payload v2 (see payload.py): a 32-byte header followed by independently
// zlib-compressed blocks. The concatenated raw blocks are the record stream:
//   u8 kind (1 dir, 2 file, 3 executable file), u32 path length, u64 size,
//   relative path, contents; terminated by a single zero byte.
#define PAYLOAD_MAGIC "EMOONPK2"
#define PAYLOAD_VERSION 2
#define PAYLOAD_HEADER 32
#define PAYLOAD_BLOCK_MAX (8u << 20)
#define CACHE_MARKER ".emoon-cache-ready"

enum { S_KIND, S_HDR, S_PATH, S_CONTENT, S_DONE };

typedef struct {
    uint64_t inflate_ns;
    uint64_t fs_ns;
    uint64_t files;
    uint64_t dirs;
    uint64_t bytes;
} unpack_stats;

typedef struct {
    unsigned char hdr[13];
    size_t hdr_fill;
    char path[PATH_MAX];
    size_t path_len, path_fill;
    unsigned kind;
    uint64_t remaining;
    int fd;
    int state;
    unpack_stats *stats;
} unpacker;

static int profile_enabled(void) {
    const char *p = getenv("EMOON_PACK_PROFILE");
    if (p && !strcmp(p, "1")) return 1;
    p = getenv("EMOON_STARTUP_PROFILE");
    return p && !strcmp(p, "1");
}

static uint64_t monotonic_ns(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) return 0;
    return (uint64_t)ts.tv_sec * 1000000000ull + (uint64_t)ts.tv_nsec;
}

static double ns_to_ms(uint64_t ns) {
    return (double)ns / 1e6;
}

static uint32_t load_u32(const unsigned char *p) {
    return (uint32_t)p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}

static uint64_t load_u64(const unsigned char *p) {
    return (uint64_t)load_u32(p) | (uint64_t)load_u32(p + 4) << 32;
}

static int parse_header(const unsigned char *data, size_t size,
                        uint64_t *raw_size, uint64_t *block_count) {
    if (!data || size < PAYLOAD_HEADER || memcmp(data, PAYLOAD_MAGIC, 8)) return -1;
    if (load_u32(data + 8) != PAYLOAD_VERSION || load_u32(data + 12) != 0) return -1;
    *raw_size = load_u64(data + 16);
    *block_count = load_u64(data + 24);
    return 0;
}

#ifdef __APPLE__
static void sha256_hex(const unsigned char *data, size_t size, char out[65]) {
    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);
    const unsigned char *p = data;
    size_t left = size;
    while (left > 0) {
        CC_LONG chunk = left > 0x40000000u ? 0x40000000u : (CC_LONG)left;
        CC_SHA256_Update(&ctx, p, chunk);
        p += chunk;
        left -= chunk;
    }
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &ctx);
    static const char hex[] = "0123456789abcdef";
    for (size_t i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
        out[i * 2] = hex[digest[i] >> 4];
        out[i * 2 + 1] = hex[digest[i] & 0x0f];
    }
    out[64] = '\0';
}
#endif

// Consume decompressed record-stream bytes. Only directories and exclusive
// regular files are created in the fresh private tree.
static int feed(unpacker *u, const unsigned char *p, size_t n) {
    while (n) {
        switch (u->state) {
        case S_KIND: {
            unsigned kind = *p++;
            n--;
            if (!kind) { u->state = S_DONE; break; }
            if (kind != 1 && kind != 2 && kind != 3) return -1;
            u->kind = kind;
            u->hdr[0] = (unsigned char)kind;
            u->hdr_fill = 1;
            u->state = S_HDR;
            break;
        }
        case S_HDR: {
            size_t need = 13 - u->hdr_fill;
            size_t take = n < need ? n : need;
            memcpy(u->hdr + u->hdr_fill, p, take);
            u->hdr_fill += take;
            p += take;
            n -= take;
            if (u->hdr_fill == 13) {
                uint32_t plen = load_u32(u->hdr + 1);
                uint64_t size = load_u64(u->hdr + 5);
                if (!plen || plen >= sizeof u->path || (u->kind == 1 && size)) return -1;
                u->path_len = plen;
                u->path_fill = 0;
                u->remaining = size;
                u->state = S_PATH;
            }
            break;
        }
        case S_PATH: {
            size_t need = u->path_len - u->path_fill;
            size_t take = n < need ? n : need;
            memcpy(u->path + u->path_fill, p, take);
            u->path_fill += take;
            p += take;
            n -= take;
            if (u->path_fill == u->path_len) {
                if (memchr(u->path, 0, u->path_len)) return -1;
                u->path[u->path_len] = 0;
                for (char *s = u->path; s;) {
                    size_t len = strcspn(s, "/");
                    if (!len || (len <= 2 && !strncmp(s, "..", len))) return -1;
                    s = s[len] ? s + len + 1 : NULL;
                }
                if (u->kind == 1) {
                    if (mkdir(u->path, 0700)) return -1;
                    if (u->stats) u->stats->dirs++;
                    u->state = S_KIND;
                } else {
                    int fd = open(u->path, O_CREAT | O_EXCL | O_WRONLY, u->kind == 3 ? 0700 : 0600);
                    if (fd < 0) return -1;
                    if (u->stats) u->stats->files++;
                    u->fd = fd;
                    if (u->remaining) {
                        u->state = S_CONTENT;
                    } else {
                        u->fd = -1;
                        if (close(fd)) return -1;
                        u->state = S_KIND;
                    }
                }
            }
            break;
        }
        case S_CONTENT: {
            size_t take = n < u->remaining ? n : (size_t)u->remaining;
            if (take > 1048576) take = 1048576;
            ssize_t count = write(u->fd, p, take);
            if (count <= 0) {
                if (count < 0 && errno == EINTR) break;
                return -1;
            }
            p += count;
            n -= count;
            u->remaining -= (uint64_t)count;
            if (u->stats) u->stats->bytes += (uint64_t)count;
            if (!u->remaining) {
                int fd = u->fd;
                u->fd = -1;
                if (close(fd)) return -1;
                u->state = S_KIND;
            }
            break;
        }
        default:
            return -1;
        }
    }
    return 0;
}

static int unpack(const unsigned char *data, size_t size, unsigned char *raw,
                  unpack_stats *stats, int track_time) {
    uint64_t raw_size = 0, block_count = 0;
    if (parse_header(data, size, &raw_size, &block_count)) return -1;
    const unsigned char *p = data + PAYLOAD_HEADER;
    size_t left = size - PAYLOAD_HEADER;
    unpacker u;
    memset(&u, 0, sizeof u);
    u.fd = -1;
    u.state = S_KIND;
    u.stats = stats;
    uint64_t total = 0;
    for (uint64_t i = 0; i < block_count; i++) {
        if (left < 8) goto fail;
        uint32_t comp_size = load_u32(p);
        uint32_t block_size = load_u32(p + 4);
        p += 8;
        left -= 8;
        if (!block_size || block_size > PAYLOAD_BLOCK_MAX || comp_size > left) goto fail;
        uint64_t t0 = track_time ? monotonic_ns() : 0;
        z_stream zs;
        memset(&zs, 0, sizeof zs);
        if (inflateInit(&zs) != Z_OK) goto fail;
        zs.next_in = (Bytef *)p;
        zs.avail_in = comp_size;
        zs.next_out = raw;
        zs.avail_out = block_size + 1;
        int zr = inflate(&zs, Z_FINISH);
        int ok = zr == Z_STREAM_END && zs.total_out == block_size && zs.avail_in == 0;
        inflateEnd(&zs);
        if (track_time && stats) stats->inflate_ns += monotonic_ns() - t0;
        if (!ok) goto fail;
        p += comp_size;
        left -= comp_size;
        uint64_t t1 = track_time ? monotonic_ns() : 0;
        if (feed(&u, raw, block_size)) goto fail;
        if (track_time && stats) stats->fs_ns += monotonic_ns() - t1;
        total += block_size;
    }
    if (left || total != raw_size || u.state != S_DONE || u.fd >= 0) goto fail;
    return 0;
fail:
    if (u.fd >= 0) close(u.fd);
    return -1;
}

static int discard(const char *path, const struct stat *st, int type, struct FTW *info) {
    (void)st;
    (void)type;
    (void)info;
    return remove(path);
}

static int mkdir_p(const char *path, mode_t mode) {
    char buf[PATH_MAX];
    size_t len = strlen(path);
    if (!len || len >= sizeof buf) return -1;
    memcpy(buf, path, len + 1);
    while (len > 1 && buf[len - 1] == '/') buf[--len] = '\0';
    for (char *p = buf + 1; *p; p++) {
        if (*p == '/') {
            *p = '\0';
            if (mkdir(buf, mode) != 0 && errno != EEXIST) return -1;
            *p = '/';
        }
    }
    if (mkdir(buf, mode) != 0 && errno != EEXIST) return -1;
    struct stat st;
    if (stat(buf, &st) != 0 || !S_ISDIR(st.st_mode)) return -1;
    return 0;
}

static int resolve_base_dir(int cache_disabled, char out[PATH_MAX]) {
    const char *dir = NULL;
    int create_if_missing = 0;
    if (cache_disabled) {
        dir = getenv("EMOON_PACK_TMPDIR");
        if (!dir || !*dir) dir = "/tmp";
    } else {
        dir = getenv("EMOON_PACK_CACHE_DIR");
        if (dir && *dir) {
            create_if_missing = 1;
        } else {
            dir = getenv("EMOON_PACK_TMPDIR");
            if (!dir || !*dir) {
                const char *home = getenv("HOME");
                if (home && home[0] == '/') {
                    char defdir[PATH_MAX];
                    int n = snprintf(defdir, sizeof defdir, "%s/Library/Caches/emoon-pack", home);
                    if (n > 0 && (size_t)n < sizeof defdir &&
                        mkdir_p(defdir, 0700) == 0 && realpath(defdir, out) != NULL) {
                        return 0;
                    }
                }
                char tmpdir[PATH_MAX];
                int tn = snprintf(tmpdir, sizeof tmpdir, "/tmp/emoon-pack-%" PRIu64, (uint64_t)geteuid());
                if (tn > 0 && (size_t)tn < sizeof tmpdir &&
                    (mkdir(tmpdir, 0700) == 0 || errno == EEXIST)) {
                    struct stat tst;
                    if (lstat(tmpdir, &tst) == 0 && S_ISDIR(tst.st_mode) &&
                        tst.st_uid == geteuid() && realpath(tmpdir, out) != NULL) {
                        return 0;
                    }
                }
                return -1;
            }
        }
    }
    if (create_if_missing && mkdir_p(dir, 0700) != 0) return -1;
    if (!realpath(dir, out)) return -1;
    struct stat st;
    if (stat(out, &st) != 0 || !S_ISDIR(st.st_mode)) return -1;
    return 0;
}

static int write_marker(const char *dir, const char *content, size_t len) {
    char path[PATH_MAX];
    int n = snprintf(path, sizeof path, "%s/%s", dir, CACHE_MARKER);
    if (n <= 0 || (size_t)n >= sizeof path) return -1;
    int fd = open(path, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0600);
    if (fd < 0) return -1;
    size_t off = 0;
    while (off < len) {
        ssize_t w = write(fd, content + off, len - off);
        if (w <= 0) {
            if (w < 0 && errno == EINTR) continue;
            close(fd);
            return -1;
        }
        off += (size_t)w;
    }
    if (fsync(fd) != 0) {
        close(fd);
        return -1;
    }
    return close(fd);
}

static int cache_is_valid(const char *cache_dir, const char *expected_marker, size_t expected_len) {
    uid_t uid = geteuid();
    struct stat st;
    if (lstat(cache_dir, &st) != 0 || !S_ISDIR(st.st_mode) || st.st_uid != uid) return 0;
    char path[PATH_MAX];
    int n = snprintf(path, sizeof path, "%s/%s", cache_dir, CACHE_MARKER);
    if (n <= 0 || (size_t)n >= sizeof path) return 0;
    if (lstat(path, &st) != 0 || !S_ISREG(st.st_mode) || st.st_uid != uid ||
        (uint64_t)st.st_size != (uint64_t)expected_len) {
        return 0;
    }
    int fd = open(path, O_RDONLY | O_NOFOLLOW);
    if (fd < 0) return 0;
    char buf[256];
    if (expected_len >= sizeof buf) {
        close(fd);
        return 0;
    }
    size_t got = 0;
    while (got <= expected_len) {
        ssize_t r = read(fd, buf + got, sizeof buf - got);
        if (r < 0) {
            if (errno == EINTR) continue;
            close(fd);
            return 0;
        }
        if (r == 0) break;
        got += (size_t)r;
    }
    close(fd);
    if (got != expected_len || memcmp(buf, expected_marker, expected_len) != 0) return 0;

    n = snprintf(path, sizeof path, "%s/emoon", cache_dir);
    if (n <= 0 || (size_t)n >= sizeof path) return 0;
    if (lstat(path, &st) != 0 || !S_ISREG(st.st_mode) || st.st_uid != uid || !(st.st_mode & 0100)) return 0;

    n = snprintf(path, sizeof path, "%s/emoon-open-dialog", cache_dir);
    if (n <= 0 || (size_t)n >= sizeof path) return 0;
    if (lstat(path, &st) != 0 || !S_ISREG(st.st_mode) || st.st_uid != uid || !(st.st_mode & 0100)) return 0;

    n = snprintf(path, sizeof path, "%s/app", cache_dir);
    if (n <= 0 || (size_t)n >= sizeof path) return 0;
    if (lstat(path, &st) != 0 || !S_ISDIR(st.st_mode) || st.st_uid != uid) return 0;

    return 1;
}

static int remove_invalid_cache_dir(const char *base_dir, const char *cache_dir) {
    struct stat st;
    if (lstat(cache_dir, &st) != 0) return errno == ENOENT ? 0 : -1;
    if (!S_ISDIR(st.st_mode)) return unlink(cache_dir);
    char stale_parent[PATH_MAX], stale_target[PATH_MAX];
    int n = snprintf(stale_parent, sizeof stale_parent, "%s/emoon-cache-stale.XXXXXXXX", base_dir);
    if (n <= 0 || (size_t)n >= sizeof stale_parent) return -1;
    if (!mkdtemp(stale_parent)) return -1;
    n = snprintf(stale_target, sizeof stale_target, "%s/old", stale_parent);
    if (n <= 0 || (size_t)n >= sizeof stale_target) {
        nftw(stale_parent, discard, 16, FTW_DEPTH | FTW_PHYS);
        return -1;
    }
    if (rename(cache_dir, stale_target) != 0) {
        nftw(stale_parent, discard, 16, FTW_DEPTH | FTW_PHYS);
        return -1;
    }
    return nftw(stale_parent, discard, 16, FTW_DEPTH | FTW_PHYS);
}

static int acquire_cache_lock(const char *lock_path) {
    uid_t uid = geteuid();
    for (int attempt = 0; attempt < 64; attempt++) {
        int lock_fd = open(lock_path, O_CREAT | O_RDWR | O_NOFOLLOW, 0600);
        if (lock_fd < 0) return -1;
        while (flock(lock_fd, LOCK_EX) < 0) {
            if (errno != EINTR) {
                close(lock_fd);
                return -1;
            }
        }
        struct stat fd_st, path_st;
        if (fstat(lock_fd, &fd_st) != 0 || !S_ISREG(fd_st.st_mode) || fd_st.st_uid != uid) {
            (void)flock(lock_fd, LOCK_UN);
            close(lock_fd);
            return -1;
        }
        if (lstat(lock_path, &path_st) == 0 &&
            fd_st.st_dev == path_st.st_dev && fd_st.st_ino == path_st.st_ino) {
            return lock_fd;
        }
        (void)flock(lock_fd, LOCK_UN);
        close(lock_fd);
    }
    return -1;
}

static void unlock_and_cleanup_lock(int lock_fd, const char *lock_path) {
    struct stat fd_st, path_st;
    if (fstat(lock_fd, &fd_st) == 0 && lstat(lock_path, &path_st) == 0 &&
        fd_st.st_dev == path_st.st_dev && fd_st.st_ino == path_st.st_ino) {
        (void)unlink(lock_path);
    }
    (void)flock(lock_fd, LOCK_UN);
    (void)close(lock_fd);
}

static int extract_into_dir(const unsigned char *data, size_t size, const char *target_dir,
                            unpack_stats *stats, int track_time) {
    int cwd = open(".", O_RDONLY);
    if (cwd < 0) return -1;
    unsigned char *raw = malloc(PAYLOAD_BLOCK_MAX + 1);
    if (!raw) {
        close(cwd);
        return -1;
    }
    int rc = 0;
    if (chdir(target_dir) != 0 || unpack(data, size, raw, stats, track_time) != 0) {
        rc = -1;
    }
    if (fchdir(cwd) != 0) rc = -1;
    free(raw);
    close(cwd);
    return rc;
}

static int launch(const unsigned char *data, size_t size, int argc, char **argv) {
    int prof = profile_enabled();
    uint64_t raw_size = 0, block_count = 0;
    if (parse_header(data, size, &raw_size, &block_count)) {
        fprintf(stderr, "Cannot extract emoon payload\n");
        return 1;
    }

    const char *no_cache_env = getenv("EMOON_PACK_NO_CACHE");
    int cache_disabled = no_cache_env && !strcmp(no_cache_env, "1");

    char base_dir[PATH_MAX];
    if (resolve_base_dir(cache_disabled, base_dir) != 0) {
        fprintf(stderr, "Cannot extract emoon payload\n");
        return 1;
    }

    char dir[PATH_MAX];
    int should_cleanup_dir = 0;
    const char *cache_state = "disabled";
    unpack_stats stats;
    memset(&stats, 0, sizeof stats);
    uint64_t extract_t0 = prof ? monotonic_ns() : 0;

    if (cache_disabled) {
        int dirn = snprintf(dir, sizeof dir, "%s/emoon.XXXXXXXX", base_dir);
        if (dirn <= 0 || (size_t)dirn >= sizeof dir || !mkdtemp(dir)) {
            fprintf(stderr, "Cannot extract emoon payload\n");
            return 1;
        }
        should_cleanup_dir = 1;
        if (extract_into_dir(data, size, dir, &stats, prof) != 0) {
            fprintf(stderr, "Cannot extract emoon payload\n");
            nftw(dir, discard, 16, FTW_DEPTH | FTW_PHYS);
            return 1;
        }
    } else {
#ifdef __APPLE__
        char digest_hex[65];
        uint64_t hash_t0 = prof ? monotonic_ns() : 0;
        sha256_hex(data, size, digest_hex);
        if (prof) {
            fprintf(stderr, "EMOON_PACK_PROFILE phase=hash ms=%.3f bytes=%zu\n",
                    ns_to_ms(monotonic_ns() - hash_t0), size);
        }
        char expected_marker[256];
        int mlen = snprintf(expected_marker, sizeof expected_marker,
                            "v1\nsha256=%s\nraw_size=%" PRIu64 "\nblock_count=%" PRIu64 "\n",
                            digest_hex, raw_size, block_count);
        if (mlen <= 0 || (size_t)mlen >= sizeof expected_marker) {
            fprintf(stderr, "Cannot extract emoon payload\n");
            return 1;
        }
        int dn = snprintf(dir, sizeof dir, "%s/emoon-cache-%s", base_dir, digest_hex);
        if (dn <= 0 || (size_t)dn >= sizeof dir) {
            fprintf(stderr, "Cannot extract emoon payload\n");
            return 1;
        }
        extract_t0 = prof ? monotonic_ns() : 0;
        if (cache_is_valid(dir, expected_marker, (size_t)mlen)) {
            cache_state = "hit";
        } else {
            char lock_path[PATH_MAX];
            int ln = snprintf(lock_path, sizeof lock_path, "%s/emoon-cache-%s.lock", base_dir, digest_hex);
            if (ln <= 0 || (size_t)ln >= sizeof lock_path) {
                fprintf(stderr, "Cannot extract emoon payload\n");
                return 1;
            }
            int lock_fd = acquire_cache_lock(lock_path);
            if (lock_fd < 0) {
                fprintf(stderr, "Cannot extract emoon payload\n");
                return 1;
            }
            if (cache_is_valid(dir, expected_marker, (size_t)mlen)) {
                cache_state = "hit";
                unlock_and_cleanup_lock(lock_fd, lock_path);
            } else {
                cache_state = "miss";
                char stage_dir[PATH_MAX];
                int sn = snprintf(stage_dir, sizeof stage_dir, "%s/emoon-cache-stage.XXXXXXXX", base_dir);
                if (sn <= 0 || (size_t)sn >= sizeof stage_dir || !mkdtemp(stage_dir)) {
                    unlock_and_cleanup_lock(lock_fd, lock_path);
                    fprintf(stderr, "Cannot extract emoon payload\n");
                    return 1;
                }
                if (extract_into_dir(data, size, stage_dir, &stats, prof) != 0 ||
                    write_marker(stage_dir, expected_marker, (size_t)mlen) != 0) {
                    nftw(stage_dir, discard, 16, FTW_DEPTH | FTW_PHYS);
                    unlock_and_cleanup_lock(lock_fd, lock_path);
                    fprintf(stderr, "Cannot extract emoon payload\n");
                    return 1;
                }
                if (remove_invalid_cache_dir(base_dir, dir) != 0 || rename(stage_dir, dir) != 0) {
                    nftw(stage_dir, discard, 16, FTW_DEPTH | FTW_PHYS);
                    if (!cache_is_valid(dir, expected_marker, (size_t)mlen)) {
                        unlock_and_cleanup_lock(lock_fd, lock_path);
                        fprintf(stderr, "Cannot extract emoon payload\n");
                        return 1;
                    }
                    cache_state = "hit";
                }
                unlock_and_cleanup_lock(lock_fd, lock_path);
            }
        }
#else
        fprintf(stderr, "Cannot extract emoon payload\n");
        return 1;
#endif
    }

    if (prof) {
        fprintf(stderr,
                "EMOON_PACK_PROFILE phase=extract cache=%s ms=%.3f inflate_ms=%.3f fs_ms=%.3f files=%" PRIu64 " dirs=%" PRIu64 " bytes=%" PRIu64 "\n",
                cache_state,
                ns_to_ms(monotonic_ns() - extract_t0),
                ns_to_ms(stats.inflate_ns),
                ns_to_ms(stats.fs_ns),
                stats.files, stats.dirs, stats.bytes);
        fflush(stderr);
    }

    int result = 1;
    char exe[PATH_MAX], app[PATH_MAX];
    int exen = snprintf(exe, sizeof exe, "%s/emoon", dir);
    int appn = snprintf(app, sizeof app, "%s/app", dir);
    if (exen <= 0 || (size_t)exen >= sizeof exe || appn <= 0 || (size_t)appn >= sizeof app) {
        goto done;
    }
    char **args = calloc((size_t)argc + 3, sizeof *args);
    if (!args) goto done;
    args[0] = exe;
    int next = 1;
    const char *node = getenv("ELECTRON_RUN_AS_NODE");
    if (!node || strcmp(node, "1")) {
        if (setenv("EMOON_PACKAGED_APP_DIR", app, 1)) {
            free(args);
            goto done;
        }
        args[next++] = "--app-dir";
        args[next++] = app;
    }
    for (int i = 1; i < argc; i++) args[next++] = argv[i];
    uint64_t exec_t0 = prof ? monotonic_ns() : 0;
    pid_t child = fork();
    if (!child) { execv(exe, args); perror(exe); _exit(127); }
    free(args);
    if (child > 0) {
        int status;
        while (waitpid(child, &status, 0) < 0) if (errno != EINTR) goto done;
        result = WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
        if (prof) {
            fprintf(stderr, "EMOON_PACK_PROFILE phase=child_exec ms=%.3f exit_code=%d\n",
                    ns_to_ms(monotonic_ns() - exec_t0), result);
        }
    }
done:
    {
        uint64_t clean_t0 = prof ? monotonic_ns() : 0;
        if (should_cleanup_dir) {
            nftw(dir, discard, 16, FTW_DEPTH | FTW_PHYS);
        }
        if (prof) {
            fprintf(stderr, "EMOON_PACK_PROFILE phase=cleanup ms=%.3f removed=%d\n",
                    ns_to_ms(monotonic_ns() - clean_t0), should_cleanup_dir);
            fflush(stderr);
        }
    }
    return result;
}

#ifdef __APPLE__
int main(int argc, char **argv) {
    unsigned long size = 0;
    const unsigned char *data = getsectiondata(&_mh_execute_header, "__DATA_CONST", "__emoon", &size);
    return launch(data, size, argc, argv);
}
#endif

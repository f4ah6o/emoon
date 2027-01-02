#include <fcntl.h>
#include <ftw.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>
#include <errno.h>
#include <zlib.h>
#ifdef __APPLE__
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

enum { S_KIND, S_HDR, S_PATH, S_CONTENT, S_DONE };

typedef struct {
    unsigned char hdr[13];
    size_t hdr_fill;
    char path[PATH_MAX];
    size_t path_len, path_fill;
    unsigned kind;
    uint64_t remaining;
    int fd;
    int state;
} unpacker;

static uint32_t load_u32(const unsigned char *p) {
    return (uint32_t)p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}

static uint64_t load_u64(const unsigned char *p) {
    return (uint64_t)load_u32(p) | (uint64_t)load_u32(p + 4) << 32;
}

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
                    u->state = S_KIND;
                } else {
                    int fd = open(u->path, O_CREAT | O_EXCL | O_WRONLY, u->kind == 3 ? 0700 : 0600);
                    if (fd < 0) return -1;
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

static int unpack(const unsigned char *data, size_t size, unsigned char *raw) {
    if (!data || size < PAYLOAD_HEADER || memcmp(data, PAYLOAD_MAGIC, 8)) return -1;
    if (load_u32(data + 8) != PAYLOAD_VERSION || load_u32(data + 12) != 0) return -1;
    uint64_t raw_size = load_u64(data + 16);
    uint64_t block_count = load_u64(data + 24);
    const unsigned char *p = data + PAYLOAD_HEADER;
    size_t left = size - PAYLOAD_HEADER;
    unpacker u;
    memset(&u, 0, sizeof u);
    u.fd = -1;
    u.state = S_KIND;
    uint64_t total = 0;
    for (uint64_t i = 0; i < block_count; i++) {
        if (left < 8) goto fail;
        uint32_t comp_size = load_u32(p);
        uint32_t block_size = load_u32(p + 4);
        p += 8;
        left -= 8;
        if (!block_size || block_size > PAYLOAD_BLOCK_MAX || comp_size > left) goto fail;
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
        if (!ok) goto fail;
        p += comp_size;
        left -= comp_size;
        if (feed(&u, raw, block_size)) goto fail;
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

static uint64_t payload_hash(const unsigned char *data, size_t size) {
    uint64_t h = 14695981039346656037ULL;
    for (size_t i = 0; i < size; i++) {
        h ^= data[i];
        h *= 1099511628211ULL;
    }
    return h;
}

static int mkdir_p(const char *path, mode_t mode) {
    char tmp[PATH_MAX];
    size_t len = strlen(path);
    if (!len || len >= sizeof tmp) return -1;
    memcpy(tmp, path, len + 1);
    for (char *p = tmp + 1; *p; p++) {
        if (*p == '/') {
            *p = 0;
            if (mkdir(tmp, mode) && errno != EEXIST) return -1;
            *p = '/';
        }
    }
    if (mkdir(tmp, mode) && errno != EEXIST) return -1;
    return 0;
}

static int cache_valid(const char *dir, const char *id) {
    char marker[PATH_MAX], exe[PATH_MAX];
    if (snprintf(marker, sizeof marker, "%s/.emoon-pack-cache", dir) >= (int)sizeof marker) return 0;
    if (snprintf(exe, sizeof exe, "%s/emoon", dir) >= (int)sizeof exe) return 0;
    struct stat st;
    if (stat(exe, &st) || !S_ISREG(st.st_mode) || access(exe, X_OK)) return 0;
    FILE *f = fopen(marker, "rb");
    if (!f) return 0;
    char buf[96];
    size_t n = fread(buf, 1, sizeof buf - 1, f);
    fclose(f);
    buf[n] = 0;
    return strcmp(buf, id) == 0;
}

static int write_cache_marker(const char *dir, const char *id) {
    char marker[PATH_MAX];
    if (snprintf(marker, sizeof marker, "%s/.emoon-pack-cache", dir) >= (int)sizeof marker) return -1;
    int fd = open(marker, O_CREAT | O_EXCL | O_WRONLY, 0600);
    if (fd < 0) return -1;
    size_t len = strlen(id);
    size_t off = 0;
    while (off < len) {
        ssize_t w = write(fd, id + off, len - off);
        if (w <= 0) { close(fd); return -1; }
        off += (size_t)w;
    }
    return close(fd);
}

static int launch(const unsigned char *data, size_t size, int argc, char **argv) {
    int result = 1, cwd = open(".", O_RDONLY);
    if (!data || cwd < 0) {
        if (cwd >= 0) close(cwd);
        return 1;
    }
    const char *tmpbase = getenv("EMOON_PACK_TMPDIR");
    const char *cache_off = getenv("EMOON_PACK_CACHE");
    int cache_enabled = !(tmpbase && *tmpbase) && !(cache_off && strcmp(cache_off, "0") == 0);
    char dir[PATH_MAX], final_dir[PATH_MAX] = {0}, temp_dir[PATH_MAX] = {0}, id[96] = {0};
    // mode 0: ephemeral fresh temp (EMOON_PACK_TMPDIR or cache disabled/fallback)
    // mode 1: extract into cache-root temp, then atomically rename to final
    // mode 2: reuse a validated persistent cache
    int mode = 0;
    if (cache_enabled) {
        const char *cache_base = getenv("EMOON_PACK_CACHE_DIR");
        const char *home = getenv("HOME");
        char root[PATH_MAX];
        if (cache_base && *cache_base) {
            if (snprintf(root, sizeof root, "%s", cache_base) >= (int)sizeof root) cache_enabled = 0;
        } else if (home && *home) {
            if (snprintf(root, sizeof root, "%s/Library/Caches/emoon-pack", home) >= (int)sizeof root) cache_enabled = 0;
        } else if (snprintf(root, sizeof root, "/tmp/emoon-pack-cache-%u", (unsigned)getuid()) >= (int)sizeof root) {
            cache_enabled = 0;
        }
        if (cache_enabled) {
            uint64_t h = payload_hash(data, size);
            snprintf(id, sizeof id, "v1-%016llx-%zu", (unsigned long long)h, size);
            if (mkdir_p(root, 0700) || snprintf(final_dir, sizeof final_dir, "%s/%s", root, id) >= (int)sizeof final_dir) {
                cache_enabled = 0;
            } else if (cache_valid(final_dir, id)) {
                snprintf(dir, sizeof dir, "%s", final_dir);
                mode = 2;
            } else if (snprintf(temp_dir, sizeof temp_dir, "%s/.tmp-XXXXXXXX", root) >= (int)sizeof temp_dir || !mkdtemp(temp_dir)) {
                cache_enabled = 0;
            } else {
                snprintf(dir, sizeof dir, "%s", temp_dir);
                mode = 1;
            }
        }
    }
    if (mode == 0) {
        const char *base = (tmpbase && *tmpbase) ? tmpbase : "/tmp";
        if (snprintf(dir, sizeof dir, "%s/emoon.XXXXXXXX", base) >= (int)sizeof dir || !mkdtemp(dir)) {
            close(cwd);
            return 1;
        }
    }
    if (mode != 2) {
        unsigned char *raw = malloc(PAYLOAD_BLOCK_MAX + 1);
        if (!raw) {
            nftw(dir, discard, 16, FTW_DEPTH | FTW_PHYS);
            close(cwd);
            return 1;
        }
        if (chdir(dir) || unpack(data, size, raw) || fchdir(cwd)) {
            fprintf(stderr, "Cannot extract emoon payload\n");
            free(raw);
            (void)fchdir(cwd);
            close(cwd);
            nftw(dir, discard, 16, FTW_DEPTH | FTW_PHYS);
            return 1;
        }
        free(raw);
        if (mode == 1) {
            if (write_cache_marker(dir, id)) {
                close(cwd);
                nftw(temp_dir, discard, 16, FTW_DEPTH | FTW_PHYS);
                return 1;
            }
            if (rename(temp_dir, final_dir) == 0) {
                snprintf(dir, sizeof dir, "%s", final_dir);
            } else if (cache_valid(final_dir, id)) {
                nftw(temp_dir, discard, 16, FTW_DEPTH | FTW_PHYS);
                snprintf(dir, sizeof dir, "%s", final_dir);
            } else {
                // Another process may have created an unusable tree at the final
                // path; use our own extracted tree for this launch and remove it
                // on exit.
                mode = 0;
            }
        }
    }
    close(cwd);
    char exe[PATH_MAX], app[PATH_MAX];
    snprintf(exe, sizeof exe, "%s/emoon", dir);
    snprintf(app, sizeof app, "%s/app", dir);
    char **args = calloc(argc + 3, sizeof *args);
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
    pid_t child = fork();
    if (!child) { execv(exe, args); perror(exe); _exit(127); }
    free(args);
    if (child > 0) {
        int status;
        while (waitpid(child, &status, 0) < 0) if (errno != EINTR) goto done;
        result = WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
    }
done:
    if (mode == 0) nftw(dir, discard, 16, FTW_DEPTH | FTW_PHYS);
    return result;
}

#ifdef __APPLE__
int main(int argc, char **argv) {
    unsigned long size = 0;
    const unsigned char *data = getsectiondata(&_mh_execute_header, "__DATA_CONST", "__emoon", &size);
    return launch(data, size, argc, argv);
}
#endif

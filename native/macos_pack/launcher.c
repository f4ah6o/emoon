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
#ifdef __APPLE__
#include <mach-o/getsect.h>
#include <mach-o/ldsyms.h>
#endif

// Only create directories and exclusive regular files in a fresh private tree.
static int unpack(const unsigned char *p, size_t left) {
    while (left && *p) {
        if (left < 13) return -1;
        unsigned kind = *p;
        uint32_t n;
        uint64_t size;
        memcpy(&n, p + 1, 4);
        memcpy(&size, p + 5, 8);
        p += 13;
        left -= 13;
        char path[PATH_MAX];
        if (!n || n >= sizeof path || n > left || size > left - n || memchr(p, 0, n)) return -1;
        memcpy(path, p, n);
        path[n] = 0;
        for (char *s = path; s;) {
            size_t len = strcspn(s, "/");
            if (!len || (len <= 2 && !strncmp(s, "..", len))) return -1;
            s = s[len] ? s + len + 1 : NULL;
        }
        p += n;
        left -= n;
        if (kind == 1) {
            if (size || mkdir(path, 0700)) return -1;
        } else {
            if (kind != 2 && kind != 3) return -1;
            int fd = open(path, O_CREAT | O_EXCL | O_WRONLY, kind == 3 ? 0700 : 0600);
            if (fd < 0) return -1;
            while (size) {
                ssize_t count = write(fd, p, size > 1048576 ? 1048576 : size);
                if (count <= 0) { close(fd); return -1; }
                p += count;
                left -= count;
                size -= count;
            }
            if (close(fd)) return -1;
        }
    }
    return left == 1 ? 0 : -1;
}

static int discard(const char *path, const struct stat *st, int type, struct FTW *info) {
    return remove(path);
}

static int launch(const unsigned char *data, size_t size, int argc, char **argv) {
    const char *tmpbase = getenv("EMOON_PACK_TMPDIR");
    if (!tmpbase || !*tmpbase) tmpbase = "/tmp";
    char dir[PATH_MAX];
    int dirn = snprintf(dir, sizeof dir, "%s/emoon.XXXXXXXX", tmpbase);
    if (dirn <= 0 || (size_t)dirn >= sizeof dir) return 1;
    int result = 1, cwd = open(".", O_RDONLY);
    if (!data || cwd < 0 || !mkdtemp(dir)) return 1;
    if (chdir(dir) || unpack(data, size) || fchdir(cwd)) {
        fprintf(stderr, "Cannot extract emoon payload\n");
        goto done;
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
    nftw(dir, discard, 16, FTW_DEPTH | FTW_PHYS);
    return result;
}

#ifdef __APPLE__
int main(int argc, char **argv) {
    unsigned long size = 0;
    const unsigned char *data = getsectiondata(&_mh_execute_header, "__DATA_CONST", "__emoon", &size);
    return launch(data, size, argc, argv);
}
#endif

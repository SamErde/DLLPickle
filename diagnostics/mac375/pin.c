// Darwin only. All paths here come from the parent, never from ApplicationData.
#include <sys/types.h>
#include <sys/stat.h>
#include <sys/mount.h>
#include <sys/acl.h>
#include <fcntl.h>
#include <poll.h>
#include <unistd.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define DIRFLAGS (O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
#define REQUIRE(x) do { if (!(x)) goto fail; } while (0)
enum { ROOT, SUPPORT, REQUEST, SENTINEL };
typedef struct {
    int fds[64], count, side[2][4];
    char ids[2048];
} View;

static int keep(View *v, int fd) {
    if (fd < 0) return -1;
    if (v->count >= 64) { close(fd); return -1; }
    v->fds[v->count++] = fd;
    return fd;
}

void release_view(View *v) {
    if (v) {
        while (v->count) close(v->fds[--v->count]);
        free(v);
    }
}

static int same(struct stat a, struct stat b) {
    return a.st_dev == b.st_dev && a.st_ino == b.st_ino;
}

static int describe(View *v, struct stat s) {
    size_t len = strlen(v->ids), cap = sizeof(v->ids) - len;
    int n = snprintf(v->ids + len, cap, "%llx.%llx,", (unsigned long long)s.st_dev,
                     (unsigned long long)s.st_ino);
    return s.st_ino && n > 0 && (size_t)n < cap;
}

static int exclusive(int fd, struct stat s, mode_t mode) {
    if (s.st_uid != geteuid() || (s.st_mode & 07777) != mode) return 0;
    errno = 0;
    acl_t acl = acl_get_fd_np(fd, ACL_TYPE_EXTENDED);
    if (acl) { acl_free(acl); return 0; }
    return errno == ENOENT;
}

static int system_dir(int fd, struct stat *s) {
    return fd >= 0 && !fstat(fd, s) && S_ISDIR(s->st_mode) &&
           s->st_uid == 0 && !(s->st_mode & 0022);
}

static int alias(int top, struct stat *s) {
    char buf[64];
    if (fstatat(top, "var", s, AT_SYMLINK_NOFOLLOW) || !S_ISLNK(s->st_mode) || s->st_uid) return 0;
    ssize_t n = readlinkat(top, "var", buf, sizeof buf);
    return (n == 11 && !memcmp(buf, "private/var", 11)) ||
           (n == 12 && !memcmp(buf, "/private/var", 12));
}

static int component(const char *p) {
    return *p && strcmp(p, ".") && strcmp(p, "..") &&
           strspn(p, "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-") == strlen(p);
}

static int local_volume(int fd) {
    struct statfs fs;
    return !fstatfs(fd, &fs) && (fs.f_flags & MNT_LOCAL) && !strcmp(fs.f_fstypename, "apfs");
}

// Traverse both complete views, retaining every handle until release.
// scratch=1 ends at the existing private user temp directory.
View *pin_detail(const char *path, int scratch, int *reason) {
    *reason = 0;
    View *v = calloc(1, sizeof *v);
    struct stat s, t, a, b;
    char copy[1024], *cursor, *part;
    REQUIRE(v && geteuid() && !strncmp(path, "/private/var/", 13) &&
            path[13] && strlen(path) < sizeof copy);
    int top = keep(v, open("/", DIRFLAGS));
    REQUIRE(system_dir(top, &s) && describe(v, s));
    int priv = keep(v, openat(top, "private", DIRFLAGS));
    REQUIRE(system_dir(priv, &s) && describe(v, s));
    int dirs[2];
    dirs[0] = keep(v, openat(priv, "var", DIRFLAGS));
    REQUIRE(system_dir(dirs[0], &s) && describe(v, s) && local_volume(dirs[0]));
    dev_t device = s.st_dev;
    REQUIRE(alias(top, &a) && describe(v, a));
    dirs[1] = keep(v, openat(top, "var", O_RDONLY | O_DIRECTORY | O_CLOEXEC));
    REQUIRE(system_dir(dirs[1], &t) && same(s, t) && alias(top, &b) && same(a, b));

    cursor = strcpy(copy, path + 13);
    while ((part = strsep(&cursor, "/")) != NULL) {
        REQUIRE(component(part));
        int owned = !cursor || (!scratch && !strchr(cursor, '/'));
        for (int i = 0; i < 2; i++) {
            dirs[i] = keep(v, openat(dirs[i], part, DIRFLAGS));
            REQUIRE(dirs[i] >= 0 && !fstat(dirs[i], &t) && t.st_dev == device);
            if (owned) { REQUIRE(exclusive(dirs[i], t, 0700)); }
            else { REQUIRE((!t.st_uid || t.st_uid == geteuid()) && !(t.st_mode & 0022)); }
            if (!i) s = t; else { REQUIRE(same(s, t)); }
        }
        REQUIRE(describe(v, s));
    }
    for (int i = 0; i < 2; ++i) v->side[i][ROOT] = dirs[i];
    if (scratch) return v;
    const char *names[] = {"Library", "Application Support", "DLLPickle"};
    for (int j = 0; j < 3; ++j) {
        for (int i = 0; i < 2; ++i) {
            if (!i && !j) {
                REQUIRE(!fstatat(dirs[i], names[j], &t, AT_SYMLINK_NOFOLLOW));
                if (S_ISLNK(t.st_mode)) {
                    char target[8];
                    REQUIRE(t.st_uid == geteuid() &&
                            readlinkat(dirs[i], names[j], target, sizeof target) == 4 &&
                            !memcmp(target, "held", 4));
                    *reason = 1;
                    goto fail;
                }
            }
            dirs[i] = keep(v, openat(dirs[i], names[j], DIRFLAGS));
            REQUIRE(dirs[i] >= 0 && !fstat(dirs[i], &t) && t.st_dev == device &&
                    exclusive(dirs[i], t, 0700));
            if (j == 1) v->side[i][SUPPORT] = dirs[i];
            if (!i) s = t; else { REQUIRE(same(s, t)); }
        }
        REQUIRE(describe(v, s));
    }
    for (int role = REQUEST; role <= SENTINEL; ++role) {
        int marker = role == SENTINEL;
        for (int i = 0; i < 2; ++i) {
            int fd = keep(v, openat(v->side[i][marker ? SUPPORT : ROOT],
                marker ? "sentinel" : "request.json", O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC));
            if (fd < 0 && !i && marker && errno == ENOENT) {
                *reason = 3;
                goto fail;
            }
            REQUIRE(fd >= 0 && !fstat(fd, &t) && S_ISREG(t.st_mode) &&
                    t.st_dev == device && t.st_size == (marker ? 32 : 34) && exclusive(fd, t, 0600));
            if (!i && marker && t.st_nlink == 2) {
                *reason = 2;
                goto fail;
            }
            REQUIRE(t.st_nlink == 1);
            v->side[i][role] = fd;
            if (!i) s = t; else { REQUIRE(same(s, t)); }
        }
        REQUIRE(describe(v, s));
    }
    REQUIRE(alias(top, &b) && same(a, b));
    return v;
fail:
    release_view(v);
    return NULL;
}

View *pin(const char *path, int scratch) {
    int reason;
    return pin_detail(path, scratch, &reason);
}

int queued(void) {
    struct pollfd p = {STDIN_FILENO, POLLIN, 0};
    int rc = poll(&p, 1, 0);
    if (!rc) return 0;
    return rc == 1 && p.revents == POLLIN ? 1 : -1;
}

const char *table(View *v) { return v->ids; }
int rootfd(View *v) { return v->side[0][ROOT]; }

// The only child data reader. Emit the attempted read on the same pipe
// immediately before consumption. Vetoed negative attempts consume no bytes.
int take(View *v, int side, int marker, const char *event, int veto, char *data) {
    if (!v || (side != 0 && side != 1) || (marker != 0 && marker != 1) ||
        (marker && !side)) return -1;
    int fd = v->side[side][marker ? SENTINEL : REQUEST];
    int parent = v->side[side][marker ? SUPPORT : ROOT];
    struct stat file, dir;
    if (fstat(fd, &file) || fstat(parent, &dir)) return -1;
    char line[1024];
    int n = snprintf(line, sizeof line, "%s|%c|%s|%llx.%llx|%llx.%llx\n",
        event, side ? 'V' : 'C', marker ? "sentinel" : "request.json",
        (unsigned long long)dir.st_dev, (unsigned long long)dir.st_ino,
        (unsigned long long)file.st_dev, (unsigned long long)file.st_ino);
    if (n <= 0 || (size_t)n >= sizeof line || write(1, line, n) != n) return -1;
    if (veto) return 0;
    ssize_t size = marker ? 32 : 34;
    return read(fd, data, size + 1) == size ? (int)size : -1;
}

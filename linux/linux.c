// The only file that talks to Linux. Nothing here connects to other machines.
// Six calls change something, each only after a yes in the window: bt_ask, bt_kill, bt_unit, bt_write, and bt_wipe and bt_unfold in wipe.h, the only two that delete.
#define _GNU_SOURCE
#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <signal.h>
#include <spawn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include <xcb/xcb.h>

// Times are 100 ns units since 1970, as in the rest of the program.
uint64_t bt_now(void) { struct timespec t; clock_gettime(CLOCK_REALTIME, &t); return (uint64_t)t.tv_sec * 10000000ull + (uint64_t)t.tv_nsec / 100ull; }
uint32_t bt_own_pid(void) { return (uint32_t)getpid(); }

// GNOME draws no frame around a Wayland window of this toolkit, so there the X11 way is used when it is offered.
void bt_prepare(void) {
    const char *d = getenv("XDG_CURRENT_DESKTOP"), *x = getenv("DISPLAY");
    if (d && strstr(d, "GNOME") && x && *x) unsetenv("WAYLAND_DISPLAY");
}

// Reads a small file whole and ends it with 0. -1 if it cannot be read.
static ssize_t slurp(const char *path, char *out, size_t cap) {
    int f = open(path, O_RDONLY | O_CLOEXEC); if (f < 0) return -1;
    size_t n = 0; ssize_t r = 0;
    while (n < cap - 1 && ((r = read(f, out + n, cap - 1 - n)) > 0 || (r < 0 && errno == EINTR))) if (r > 0) n += (size_t)r;
    close(f); if (r < 0) return -1;
    out[n] = 0; return (ssize_t)n;
}

static uint64_t one_tick(void) { static uint64_t v; if (!v) v = 10000000ull / (uint64_t)sysconf(_SC_CLK_TCK); return v; }

// Kept after the first reading: the kernel moves it when the clock is corrected, and start times must not move.
static uint64_t boot(void) {
    static uint64_t v; if (v) return v;
    FILE *f = fopen("/proc/stat", "re"); if (!f) return 0;
    char *line = NULL; size_t cap = 0; unsigned long long s;
    while (getline(&line, &cap, f) > 0) if (sscanf(line, "btime %llu", &s) == 1) { v = s * 10000000ull; break; }
    free(line); fclose(f); return v;
}

// Now, counted the way start times are: from the same boot moment, which Linux gives in whole seconds only.
// The ordinary clock can be a second or more away from that, and a new program would look older than it is.
uint64_t bt_birth_clock(void) { struct timespec t; clock_gettime(CLOCK_BOOTTIME, &t); return boot() + (uint64_t)t.tv_sec * 10000000ull + (uint64_t)t.tv_nsec / 100ull; }

// Used is what programs could not get: total minus available, as in `free`.
int32_t bt_memory(uint64_t *total, uint64_t *used) {
    char b[8192]; if (slurp("/proc/meminfo", b, sizeof b) < 0) return 0;
    char *t = strstr(b, "MemTotal:"), *a = strstr(b, "MemAvailable:"); unsigned long long x, y;
    if (!t || !a || sscanf(t, "MemTotal: %llu", &x) != 1 || sscanf(a, "MemAvailable: %llu", &y) != 1 || y > x) return 0;
    *total = x * 1024; *used = (x - y) * 1024; return 1;
}

// (idle, system including idle, user). Waiting for a disk is idle.
int32_t bt_cpu(uint64_t *idle, uint64_t *kernel, uint64_t *user) {
    char b[512]; unsigned long long v[8] = { 0 };
    if (slurp("/proc/stat", b, sizeof b) < 0) return 0;
    if (sscanf(b, "cpu %llu %llu %llu %llu %llu %llu %llu %llu", v, v + 1, v + 2, v + 3, v + 4, v + 5, v + 6, v + 7) < 4) return 0;
    *idle = (v[3] + v[4]) * one_tick();
    *kernel = *idle + (v[2] + v[5] + v[6] + v[7]) * one_tick();
    *user = (v[0] + v[1]) * one_tick(); return 1;
}

int32_t bt_disk(uint64_t *avail, uint64_t *total) {
    struct statvfs s; if (statvfs("/", &s) != 0) return 0;
    *avail = (uint64_t)s.f_bavail * s.f_frsize; *total = (uint64_t)s.f_blocks * s.f_frsize; return 1;
}

typedef struct { uint64_t parent, born, cpu; int kernel; char name[16]; } Stat;

// 0 if it is gone or already ended.
static int stat_of(uint32_t pid, Stat *o) {
    char p[64], b[1024]; snprintf(p, sizeof p, "/proc/%u/stat", pid);
    if (slurp(p, b, sizeof b) < 0) return 0;
    // The name may hold spaces and brackets, so the last bracket ends it.
    char *l = strchr(b, '('), *r = strrchr(b, ')'); if (!l || !r || r < l) return 0;
    char state; unsigned long long parent, flags, ut, st, start;
    if (sscanf(r + 1, " %c %llu %*d %*d %*d %*d %llu %*u %*u %*u %*u %llu %llu %*d %*d %*d %*d %*d %*d %llu", &state, &parent, &flags, &ut, &st, &start) != 6) return 0;
    if (state == 'Z' || state == 'X') return 0;
    memset(o, 0, sizeof *o); size_t n = (size_t)(r - l - 1); if (n > 16) n = 16; memcpy(o->name, l + 1, n);
    o->parent = parent; o->kernel = (flags & 0x00200000ull) != 0; // PF_KTHREAD
    o->cpu = (ut + st) * one_tick(); o->born = boot() + start * one_tick(); return 1;
}

static uint32_t pid_of(const char *s) { if (!isdigit((unsigned char)*s)) return 0; char *e; unsigned long v = strtoul(s, &e, 10); return *e ? 0 : (uint32_t)v; }

// Nine numbers each: pid, parent, user, start, cpu, memory, readable, and the short name in two.
// Memory is what is the process's own: resident less shared. Returns how many there are, which may be more than fit; -1 if /proc is closed.
int64_t bt_procs(uint64_t *out, size_t cap) {
    DIR *d = opendir("/proc"); if (!d) return -1;
    if (boot() == 0) { closedir(d); return -1; }
    int64_t count = 0; struct dirent *e; uint64_t page = (uint64_t)sysconf(_SC_PAGESIZE);
    while ((e = readdir(d))) {
        uint32_t pid = pid_of(e->d_name); Stat s; if (!pid || !stat_of(pid, &s)) continue;
        if ((size_t)(count + 1) * 9 <= cap) {
            uint64_t *o = out + count * 9; memset(o, 0, 72);
            char p[64], b[128]; struct stat who; unsigned long long res, shared;
            snprintf(p, sizeof p, "/proc/%u", pid); if (stat(p, &who) != 0) continue;
            o[0] = pid; o[1] = s.parent; o[2] = who.st_uid; o[3] = s.born; o[4] = s.cpu;
            snprintf(p, sizeof p, "/proc/%u/statm", pid);
            if (!s.kernel && slurp(p, b, sizeof b) > 0 && sscanf(b, "%*u %llu %llu", &res, &shared) == 2 && res > 0) { o[5] = (res > shared ? res - shared : 0) * page; o[6] = 1; }
            memcpy(o + 7, s.name, 16);
        }
        count++;
    }
    closedir(d); return count;
}

// 0 for programs of other users: Linux shows their files only to an administrator.
uint64_t bt_path(uint32_t pid, uint8_t *out, size_t cap) {
    char p[64]; snprintf(p, sizeof p, "/proc/%u/exe", pid);
    ssize_t n = readlink(p, (char *)out, cap); if (n <= 0 || (size_t)n >= cap) return 0;
    static const char gone[] = " (deleted)"; size_t g = sizeof gone - 1; // updated while running
    if ((size_t)n > g && !memcmp(out + n - g, gone, g)) n -= (ssize_t)g;
    return (uint64_t)n;
}

uint64_t bt_started(uint32_t pid) { Stat s; return stat_of(pid, &s) ? s.born : 0; }

typedef struct { uint64_t inode; uint32_t pid; uint8_t rec[20]; } Sock;
static int by_inode(const void *a, const void *b) { uint64_t x = ((const Sock *)a)->inode, y = ((const Sock *)b)->inode; return x < y ? -1 : x > y; }

static int table(const char *path, int v4, Sock **s, size_t *n, size_t *cap) {
    FILE *f = fopen(path, "re"); if (!f) return errno == ENOENT; // no IPv6 on this machine
    char *line = NULL; size_t room = 0; int ok = 1, first = 1;
    while (getline(&line, &room, f) > 0) {
        if (first) { first = 0; continue; }
        char far[33]; unsigned port, state; unsigned long long inode;
        if (sscanf(line, " %*d: %*[0-9A-Fa-f]:%*x %32[0-9A-Fa-f]:%x %x %*x:%*x %*x:%*x %*x %*u %*u %llu", far, &port, &state, &inode) != 4) { ok = 0; continue; }
        if (state != 1) continue; // established
        if (*n == *cap) { size_t c = *cap ? *cap * 2 : 128; Sock *m = realloc(*s, c * sizeof **s); if (!m) { ok = 0; break; } *s = m; *cap = c; }
        Sock *k = *s + (*n)++; memset(k, 0, sizeof *k); k->inode = inode;
        k->rec[0] = v4 ? 4 : 6; k->rec[2] = (uint8_t)(port >> 8); k->rec[3] = (uint8_t)port;
        // Each group of eight digits is one number in the machine's own byte order.
        for (int i = 0; i < (v4 ? 1 : 4); i++) { char w[9]; memcpy(w, far + i * 8, 8); w[8] = 0; uint32_t x = (uint32_t)strtoul(w, NULL, 16); memcpy(k->rec + 4 + i * 4, &x, 4); }
    }
    free(line); fclose(f); return ok;
}

static uint32_t cams[64]; static size_t cams_n;

// Made-up cameras can have any number, so all names are looked at.
static int camera(void) {
    DIR *d = opendir("/dev"); if (!d) return 1;
    struct dirent *e; int there = 0; while (!there && (e = readdir(d))) there = !strncmp(e->d_name, "video", 5) && isdigit((unsigned char)e->d_name[5]);
    closedir(d); return there;
}

// Every open TCP connection, 24 bytes each: owner's pid (0 if Linux hides it), then 4 or 6, 0, port, address.
// Returns how many there are, which may be more than fit; -1 if they could not all be read.
int64_t bt_tcp(uint8_t *out, size_t cap) {
    Sock *s = NULL; size_t n = 0, room = 0;
    int ok = table("/proc/net/tcp", 1, &s, &n, &room) & table("/proc/net/tcp6", 0, &s, &n, &room);
    // The camera reading comes from the file descriptors, not the TCP tables.
    // Even when a table cannot be read, discard partial TCP data and refresh the cameras.
    if (!ok) { free(s); s = NULL; n = 0; }
    cams_n = 0; int look = camera();
    if (n || look) {
        if (n) qsort(s, n, sizeof *s, by_inode);
        DIR *d = opendir("/proc"); struct dirent *e;
        while (d && (e = readdir(d))) {
            uint32_t pid = pid_of(e->d_name); if (!pid) continue;
            char p[64]; snprintf(p, sizeof p, "/proc/%u/fd", pid); DIR *q = opendir(p); if (!q) continue;
            struct dirent *g;
            while ((g = readdir(q))) {
                char l[64]; ssize_t r = readlinkat(dirfd(q), g->d_name, l, sizeof l - 1); if (r <= 0) continue;
                l[r] = 0; unsigned long long inode;
                if (!strncmp(l, "/dev/video", 10) && cams_n < 64 && (cams_n == 0 || cams[cams_n - 1] != pid)) cams[cams_n++] = pid;
                if (sscanf(l, "socket:[%llu]", &inode) != 1) continue;
                Sock want = { .inode = inode }, *hit = n ? bsearch(&want, s, n, sizeof *s, by_inode) : NULL;
                // A socket shared after a fork counts once, for the first holder.
                if (hit && inode && (hit->pid == 0 || pid < hit->pid)) hit->pid = pid;
            }
            closedir(q);
        }
        if (d) closedir(d);
    }
    for (size_t i = 0; i < n && (i + 1) * 24 <= cap; i++) { memcpy(out + i * 24, &s[i].pid, 4); memcpy(out + i * 24 + 4, s[i].rec, 20); }
    free(s); return ok ? (int64_t)n : -1;
}

// ---- folders and files

static int cpath(const uint8_t *p, size_t n, char out[PATH_MAX]) {
    if (n == 0 || n >= PATH_MAX || memchr(p, 0, n)) return 0;
    memcpy(out, p, n); out[n] = 0; return 1;
}

uint64_t bt_env(const uint8_t *p, size_t n, uint8_t *out, size_t cap) {
    char c[PATH_MAX]; if (!cpath(p, n, c)) return 0;
    const char *v = getenv(c); size_t k = v ? strlen(v) : 0;
    if (k == 0 || k > cap) return 0;
    memcpy(out, v, k); return k;
}

// 0 nothing there, 1 something, 2 a folder itself and not a link to one.
int32_t bt_exists(const uint8_t *p, size_t n) { char c[PATH_MAX]; struct stat s; return cpath(p, n, c) && lstat(c, &s) == 0 ? (S_ISDIR(s.st_mode) ? 2 : 1) : 0; }

static int executable(const char *path) {
    struct stat s;
    return stat(path, &s) == 0 && S_ISREG(s.st_mode) && access(path, X_OK) == 0;
}

// A desktop file's TryExec is an executable path or name, not a command to run.
int32_t bt_try_exec_present(const uint8_t *p, size_t n) {
    char name[PATH_MAX]; if (!cpath(p, n, name)) return 0;
    // Decode the desktop entry string escapes before checking the actual file.
    char *to = name;
    for (char *q = name; *q; q++) {
        char c = *q;
        if (c == '\\') {
            switch (*++q) {
            case 's': c = ' '; break;
            case 'n': c = '\n'; break;
            case 't': c = '\t'; break;
            case 'r': c = '\r'; break;
            case '\\': c = '\\'; break;
            default: return 0;
            }
        }
        *to++ = c;
    }
    *to = 0;
    if (*name == '/') return executable(name);
    if (strchr(name, '/')) return 0;
    const char *path = getenv("PATH"); if (!path) path = "/bin:/usr/bin";
    for (;;) {
        const char *end = strchr(path, ':');
        size_t len = end ? (size_t)(end - path) : strlen(path);
        if (len < PATH_MAX) {
            char file[PATH_MAX];
            int k = len ? snprintf(file, sizeof file, "%.*s/%s", (int)len, path, name) : snprintf(file, sizeof file, "%s", name);
            if (k >= 0 && k < (int)sizeof file && executable(file)) return 1;
        }
        if (!end) break;
        path = end + 1;
    }
    return 0;
}

#include "wipe.h"

// Folder listing: names and sizes only. No file is opened here.
uint64_t bt_dir_open(const uint8_t *p, size_t n) { char c[PATH_MAX]; return cpath(p, n, c) ? (uint64_t)(uintptr_t)opendir(c) : 0; }
void bt_dir_close(uint64_t d) { if (d) closedir((DIR *)(uintptr_t)d); }

// Length of the next name, 0 at the end. `kind`: 0 file, 1 folder, 2 link. `size` is the space it takes on the disk.
// `twin` is the same number for every name of one file, and 0 if it has only one name.
// `id` is the file's number on its disk, `stamp` changes with every change to it. `age` is 0 for anything that is not yours or not a plain file or folder.
uint64_t bt_dir_next(uint64_t d, uint8_t *out, size_t cap, uint64_t *size, uint32_t *kind, uint64_t *twin, uint64_t *id, uint64_t *stamp, uint64_t *age) {
    struct dirent *e;
    while ((e = readdir((DIR *)(uintptr_t)d))) {
        if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, "..")) continue;
        struct stat s; size_t n = strlen(e->d_name);
        if (n > cap || fstatat(dirfd((DIR *)(uintptr_t)d), e->d_name, &s, AT_SYMLINK_NOFOLLOW) != 0) continue;
        memcpy(out, e->d_name, n);
        *size = (uint64_t)s.st_blocks * 512; *kind = S_ISDIR(s.st_mode) ? 1 : S_ISLNK(s.st_mode) ? 2 : 0;
        *twin = *kind == 0 && s.st_nlink > 1 ? (uint64_t)s.st_ino ^ ((uint64_t)s.st_dev << 40) : 0;
        *id = (uint64_t)s.st_ino; *stamp = bt_stamp(&s); *age = s.st_uid == getuid() && (S_ISREG(s.st_mode) || S_ISDIR(s.st_mode)) ? bt_age(&s) : 0;
        return n;
    }
    return 0;
}

// The text of a small startup file. -1 if it is not a plain file, cannot be read or does not fit.
int64_t bt_read(const uint8_t *p, size_t n, uint8_t *out, size_t cap) {
    char c[PATH_MAX]; struct stat s;
    if (!cpath(p, n, c) || stat(c, &s) != 0 || !S_ISREG(s.st_mode) || s.st_size < 0 || (size_t)s.st_size >= cap) return -1;
    return slurp(c, (char *)out, cap);
}

// Puts a startup file in place in one step, so it is never half written. Refuses to replace a link or another user's file.
int32_t bt_write(const uint8_t *dir, size_t dn, const uint8_t *name, size_t nn, const uint8_t *text, size_t tn) {
    char d[PATH_MAX], f[PATH_MAX]; struct stat s;
    if (!cpath(dir, dn, d) || !cpath(name, nn, f) || strchr(f, '/') || nn > 200 || d[0] != '/') return 0;
    for (char *q = d + 1;; q++) if (*q == '/' || !*q) { char was = *q; *q = 0; int bad = mkdir(d, 0700) != 0 && errno != EEXIST; *q = was; if (bad) return 0; if (!was) break; }
    int at = open(d, O_RDONLY | O_DIRECTORY | O_CLOEXEC); if (at < 0) return 0;
    mode_t mode = 0644; int ok = 0;
    if (fstatat(at, f, &s, AT_SYMLINK_NOFOLLOW) == 0) { if (!S_ISREG(s.st_mode) || s.st_uid != getuid()) { close(at); return 0; } mode = s.st_mode & 0777; }
    char tmp[256]; snprintf(tmp, sizeof tmp, ".%s.bloodtrail", f);
    int o = openat(at, tmp, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (o >= 0) {
        size_t n = 0; while (n < tn) { ssize_t r = write(o, text + n, tn - n); if (r < 0 && errno == EINTR) continue; if (r <= 0) break; n += (size_t)r; }
        ok = n == tn && fchmod(o, mode) == 0 && fsync(o) == 0; if (close(o) != 0) ok = 0;
        if (ok) ok = renameat(at, tmp, at, f) == 0;
    }
    close(at); return ok;
}

// ---- other programs of the system, started directly and never through a shell

static uint64_t ms(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return (uint64_t)t.tv_sec * 1000 + (uint64_t)t.tv_nsec / 1000000; }

// Its exit code, or -1 if it is not there or took longer than `wait` ms. `got` is how much it said.
static int run(char *const argv[], const char *extra, uint8_t *out, size_t cap, size_t *got, uint64_t wait) {
    size_t n = 0, e = 0; while (environ[e]) e++;
    char **env = calloc(e + 3, sizeof *env); if (!env) return -1;
    size_t k = 0; for (size_t i = 0; i < e; i++) if (strncmp(environ[i], "LC_ALL=", 7) && strncmp(environ[i], "LANGUAGE=", 9)) env[k++] = environ[i];
    env[k++] = "LC_ALL=C"; if (extra) env[k++] = (char *)extra;
    int fd[2]; if (pipe2(fd, O_CLOEXEC) != 0) { free(env); return -1; }
    posix_spawn_file_actions_t f; posix_spawn_file_actions_init(&f);
    posix_spawn_file_actions_addopen(&f, 0, "/dev/null", O_RDONLY, 0); posix_spawn_file_actions_adddup2(&f, fd[1], 1); posix_spawn_file_actions_addopen(&f, 2, "/dev/null", O_WRONLY, 0);
    pid_t pid; int rc = posix_spawnp(&pid, argv[0], &f, NULL, argv, env);
    posix_spawn_file_actions_destroy(&f); free(env); close(fd[1]);
    if (rc != 0) { close(fd[0]); return -1; }
    uint64_t end = ms() + wait; int late = 0;
    for (;;) {
        uint64_t now = ms(); struct pollfd q = { .fd = fd[0], .events = POLLIN };
        if (now >= end) { late = 1; break; }
        int r = poll(&q, 1, (int)(end - now)); if (r < 0 && errno == EINTR) continue; if (r <= 0) { late = 1; break; }
        uint8_t spill[512]; ssize_t g = n < cap ? read(fd[0], out + n, cap - n) : read(fd[0], spill, sizeof spill);
        if (g < 0 && errno == EINTR) continue; if (g <= 0) break;
        if (n < cap) n += (size_t)g;
    }
    close(fd[0]); if (late) kill(pid, SIGKILL);
    int st = 0; while (waitpid(pid, &st, 0) < 0) if (errno != EINTR) return -1;
    if (got) *got = n;
    return !late && WIFEXITED(st) ? WEXITSTATUS(st) : -1;
}

// The same as `systemctl --user enable` or `disable`: only your own services, and only their next start.
int32_t bt_unit(const uint8_t *p, size_t n, int32_t on) {
    char u[PATH_MAX]; if (!cpath(p, n, u) || u[0] == '-' || strchr(u, '/')) return 0;
    char *argv[] = { "systemctl", "--user", on ? "enable" : "disable", "--", u, NULL };
    return run(argv, NULL, NULL, 0, NULL, 5000) == 0;
}

// What the sound server says about recordings (0) or its sources (1). -1 if there is no server or no `pactl`.
// Asked at most every 3 seconds; in between the last answer stands.
int64_t bt_sound(int32_t what, uint8_t *out, size_t cap) {
    static struct { uint64_t at; int64_t n; uint8_t text[131072]; } last[2];
    int w = what != 0; uint64_t now = ms();
    if (last[w].at == 0 || now - last[w].at >= 3000) {
        char extra[PATH_MAX + 32], sock[PATH_MAX]; const char *dir = getenv("XDG_RUNTIME_DIR"), *set = getenv("PULSE_SERVER"); struct stat s;
        snprintf(sock, sizeof sock, "%s/pulse/native", dir ? dir : ""); snprintf(extra, sizeof extra, "PULSE_SERVER=unix:%s", sock);
        last[w].n = -1;
        // Named outright, so that asking never starts a server.
        if (set || (dir && stat(sock, &s) == 0)) {
            char *a[] = { "pactl", "list", "source-outputs", NULL }, *b[] = { "pactl", "list", "short", "sources", NULL }; size_t n = 0;
            if (run(w ? b : a, set ? NULL : extra, last[w].text, sizeof last[w].text, &n, 700) == 0) last[w].n = (int64_t)n;
        }
        last[w].at = now;
    }
    if (last[w].n < 0 || (size_t)last[w].n > cap) return -1;
    memcpy(out, last[w].text, (size_t)last[w].n); return last[w].n;
}

// Your programs that hold a camera open, as found by the last bt_tcp.
int64_t bt_cams(uint64_t *out, size_t cap) { size_t n = cams_n < cap ? cams_n : cap; for (size_t i = 0; i < n; i++) out[i] = cams[i]; return (int64_t)n; }

// ---- closing programs

static xcb_connection_t *X; static xcb_window_t root;
static int x_open(void) {
    static int tried; if (X) return !xcb_connection_has_error(X);
    const char *d = getenv("DISPLAY"); if (tried || !d || !*d) return 0;
    tried = 1; int at = 0; xcb_connection_t *c = xcb_connect(NULL, &at); if (xcb_connection_has_error(c)) { xcb_disconnect(c); return 0; }
    xcb_screen_iterator_t i = xcb_setup_roots_iterator(xcb_get_setup(c)); while (at-- > 0 && i.rem > 1) xcb_screen_next(&i);
    root = i.data->root; X = c; return 1;
}
static xcb_atom_t atom(const char *s) { xcb_intern_atom_reply_t *r = xcb_intern_atom_reply(X, xcb_intern_atom(X, 0, (uint16_t)strlen(s), s), NULL); xcb_atom_t a = r ? r->atom : 0; free(r); return a; }
// Up to `cap` 32-bit values of a window's property.
static size_t prop(xcb_window_t w, const char *name, uint32_t *out, size_t cap) {
    xcb_get_property_reply_t *r = xcb_get_property_reply(X, xcb_get_property(X, 0, w, atom(name), XCB_ATOM_ANY, 0, (uint32_t)cap), NULL); size_t n = 0;
    if (r && r->format == 32) { n = (size_t)xcb_get_property_value_length(r) / 4; if (n > cap) n = cap; memcpy(out, xcb_get_property_value(r), n * 4); }
    free(r); return n;
}

// Pairs of window and pid, for every window the desktop lists over X11. Wayland does not let programs see each other's windows.
int64_t bt_windows(uint64_t *out, size_t cap) {
    if (!x_open()) return 0;
    uint32_t w[1024]; size_t n = prop(root, "_NET_CLIENT_LIST", w, 1024), k = 0;
    for (size_t i = 0; i < n && (k + 1) * 2 <= cap; i++) {
        uint32_t pid = 0;
        // Programs in a sandbox give the number they have inside it, which is a small one.
        if (prop(w[i], "_NET_WM_PID", &pid, 1) == 1 && pid > 300) { out[k * 2] = w[i]; out[k * 2 + 1] = pid; k++; }
    }
    return (int64_t)k;
}

// The same as the X button of its window. The program may ask to save, or say no.
int32_t bt_ask(uint64_t w) {
    if (!x_open()) return 0;
    xcb_client_message_event_t e = { .response_type = XCB_CLIENT_MESSAGE, .format = 32, .window = (xcb_window_t)w, .type = atom("_NET_CLOSE_WINDOW") };
    e.data.data32[1] = 2; // asked by the person, not by the program itself
    xcb_generic_error_t *bad = xcb_request_check(X, xcb_send_event_checked(X, 0, root, XCB_EVENT_MASK_SUBSTRUCTURE_NOTIFY | XCB_EVENT_MASK_SUBSTRUCTURE_REDIRECT, (const char *)&e));
    int ok = bad == NULL && !xcb_connection_has_error(X); free(bad); return ok;
}

// 0 while this program's own X11 window is minimised. Wayland does not say.
int32_t bt_seen(void) {
    uint64_t w[2048]; int64_t n = bt_windows(w, 2048); if (n <= 0) return 1;
    xcb_atom_t hidden = atom("_NET_WM_STATE_HIDDEN");
    for (int64_t i = 0; i < n; i++) {
        if (w[i * 2 + 1] != (uint64_t)getpid()) continue;
        uint32_t s[32]; size_t k = prop((xcb_window_t)w[i * 2], "_NET_WM_STATE", s, 32);
        for (size_t j = 0; j < k; j++) if (s[j] == hidden) return 0;
    }
    return 1;
}

// 1 ended, 0 refused, -1 the process that started at `born` is already gone.
// It is told to end first and may tidy up; what is still there after a moment is stopped outright.
int32_t bt_kill(uint32_t pid, uint64_t born) {
    static uint64_t begun; uint64_t now = ms(); if (begun == 0 || now - begun > 3000) begun = now; // one patience for a whole app
    if (pid <= 1 || pid == (uint32_t)getpid() || born == 0) return -1;
    int h = (int)syscall(SYS_pidfd_open, (pid_t)pid, 0); if (h < 0) return errno == ESRCH ? -1 : 0;
    // Checked on the handle that is used, so the pid cannot change hands in between.
    if (bt_started(pid) != born) { close(h); return -1; }
    int out = 1;
    if (syscall(SYS_pidfd_send_signal, h, SIGTERM, NULL, 0) != 0) out = errno == ESRCH ? -1 : 0;
    else {
        now = ms(); int left = now - begun < 1500 ? (int)(1500 - (now - begun)) : 0;
        struct pollfd q = { .fd = h, .events = POLLIN };
        if (poll(&q, 1, left) <= 0 && syscall(SYS_pidfd_send_signal, h, SIGKILL, NULL, 0) != 0 && errno != ESRCH) out = 0;
    }
    close(h); return out;
}

// What lies directly under `root` and has something in it that any program of yours has open or loaded, each ended by a zero. -1 if that cannot be told.
int64_t bt_held(const uint8_t *root, size_t rn, uint8_t *out, size_t cap) {
    DIR *d = opendir("/proc"); if (!d) return -1;
    struct dirent *e; size_t at = 0; int ok = 1; char l[PATH_MAX];
    while (ok && (e = readdir(d))) {
        uint32_t pid = pid_of(e->d_name); if (!pid) continue;
        char p[64]; snprintf(p, sizeof p, "/proc/%u/cwd", pid); ssize_t r = readlink(p, l, sizeof l - 1);
        if (r > 0) { l[r] = 0; ok = bt_note(l, root, rn, out, cap, &at); }
        // A loaded library or mapped file is in use although nobody holds it open.
        snprintf(p, sizeof p, "/proc/%u/maps", pid); FILE *m = fopen(p, "re");
        if (m) {
            char *line = NULL; size_t room = 0; ssize_t k;
            while (ok && (k = getline(&line, &room, m)) > 0) {
                char *f = strchr(line, '/'); if (!f) continue;
                if (line[k - 1] == '\n') line[k - 1] = 0;
                ok = bt_note(f, root, rn, out, cap, &at);
            }
            free(line); fclose(m);
        }
        snprintf(p, sizeof p, "/proc/%u/fd", pid); DIR *q = opendir(p); if (!q) continue;
        struct dirent *g;
        while (ok && (g = readdir(q))) { r = readlinkat(dirfd(q), g->d_name, l, sizeof l - 1); if (r > 0) { l[r] = 0; ok = bt_note(l, root, rn, out, cap, &at); } }
        closedir(q);
    }
    closedir(d); return ok ? (int64_t)at : -1;
}

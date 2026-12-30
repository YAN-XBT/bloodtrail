// The only file that talks to Linux. Nothing here deletes files or connects to anything.
// Three calls change something, each only after a yes in the window: bt_quit, bt_kill and bt_switch.
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <pwd.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/statfs.h>
#include <sys/time.h>
#include <sys/types.h>
#include <time.h>
#include <unistd.h>

// Times are 100 ns units, as in the rest of the program. Paths come in as (pointer, length).
static uint64_t ticks(struct timespec t) {
    return (uint64_t)t.tv_sec * 10000000ull + (uint64_t)t.tv_nsec / 100ull;
}

static int cpath(const uint8_t *p, size_t n, char out[PATH_MAX]) {
    if (n == 0 || n >= PATH_MAX || memchr(p, 0, n)) return 0;
    memcpy(out, p, n); out[n] = 0; return 1;
}

static uint64_t put(const char *s, uint8_t *out, size_t cap) {
    size_t n = s ? strlen(s) : 0;
    if (n == 0 || n > cap) return 0;
    memcpy(out, s, n); return n;
}

uint64_t bt_now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return ticks(t); }
uint32_t bt_own_pid(void) { return (uint32_t)getpid(); }

// The way `free` counts it: everything that is not free, so including the kernel and cache.
int32_t bt_memory(uint64_t *total, uint64_t *used) {
    FILE *f = fopen("/proc/meminfo", "r"); if (!f) return 0;
    char line[256]; unsigned long long kb = 0, av = 0;
    while (fgets(line, sizeof line, f)) {
        if (!strncmp(line, "MemTotal:", 9)) kb = strtoull(line + 9, NULL, 10);
        else if (!strncmp(line, "MemAvailable:", 13)) av = strtoull(line + 13, NULL, 10);
    }
    fclose(f);
    if (!kb) return 0;
    *total = kb * 1024; *used = (kb - av) * 1024;
    return 1;
}

// (idle, system including idle, user), 100 ns units. The first line of /proc/stat:
// user nice system idle iowait irq softirq steal guest guest_nice.
int32_t bt_cpu(uint64_t *idle, uint64_t *kernel, uint64_t *user) {
    FILE *f = fopen("/proc/stat", "r"); if (!f) return 0;
    char line[512];
    if (!fgets(line, sizeof line, f)) { fclose(f); return 0; }
    fclose(f);
    unsigned long long v[10] = {0}; int n = 0;
    char *p = line;
    while (*p && *p != ' ') p++; // skip "cpu"
    while (n < 10 && *p) {
        while (*p == ' ') p++;
        if (!*p) break;
        v[n++] = strtoull(p, &p, 10);
    }
    if (n < 4) return 0;
    uint64_t one = 10000000ull / (uint64_t)sysconf(_SC_CLK_TCK);
    uint64_t idle_t = (v[3] + (n > 4 ? v[4] : 0)) * one; // idle + iowait
    uint64_t user_t = (v[0] + (n > 1 ? v[1] : 0)) * one; // user + nice
    uint64_t sys_t = (v[2] + (n > 5 ? v[5] : 0) + (n > 6 ? v[6] : 0) + (n > 7 ? v[7] : 0)) * one; // system + irq + softirq + steal
    *idle = idle_t;
    *kernel = idle_t + sys_t;
    *user = user_t;
    return 1;
}

int32_t bt_disk(uint64_t *avail, uint64_t *total) {
    struct statfs s;
    if (statfs("/", &s) != 0) return 0;
    *avail = s.f_bavail * (uint64_t)s.f_frsize; *total = s.f_blocks * (uint64_t)s.f_frsize; return 1;
}

// The real uid of a process, from /proc/<pid>/status. `fallback` if it would not say.
static uid_t who(uid_t pid, uid_t fallback) {
    char p[64]; snprintf(p, sizeof p, "/proc/%d/status", (int)pid);
    FILE *f = fopen(p, "r"); if (!f) return fallback;
    char line[256]; uid_t r = fallback;
    while (fgets(line, sizeof line, f)) {
        if (!strncmp(line, "Uid:", 4)) { r = (uid_t)strtoul(line + 4, NULL, 10); break; }
    }
    fclose(f);
    return r;
}

// Nine numbers each: pid, parent, user, start, cpu, memory, readable, and the short name in two.
// Returns how many there are, which may be more than fit; -1 if Linux refused.
int64_t bt_procs(uint64_t *out, size_t cap) {
    DIR *d = opendir("/proc"); if (!d) return -1;
    struct dirent *e; int64_t count = 0;
    long hz = sysconf(_SC_CLK_TCK); if (hz <= 0) hz = 100;
    uint64_t one = 10000000ull / (uint64_t)hz;
    uint64_t page = (uint64_t)sysconf(_SC_PAGESIZE);
    while ((e = readdir(d))) {
        char *end; long pid = strtol(e->d_name, &end, 10);
        if (*end != 0 || pid < 0) continue;
        count++;
        if ((size_t)count * 9 > cap) continue; // more than fit; sys.blood retries with room
        char p[64]; snprintf(p, sizeof p, "/proc/%s/stat", e->d_name);
        FILE *f = fopen(p, "r"); if (!f) continue;
        char buf[2048]; size_t n = fread(buf, 1, sizeof buf - 1, f); buf[n] = 0; fclose(f);
        // The name is inside parentheses and may hold spaces; find its end first.
        char *open = strchr(buf, '('); char *close = open ? strrchr(buf, ')') : NULL;
        if (!open || !close || close < open) continue;
        char name[32]; size_t nl = (size_t)(close - open - 1); if (nl > sizeof name - 1) nl = sizeof name - 1;
        memcpy(name, open + 1, nl); name[nl] = 0;
        char *q = close + 1; while (*q == ' ') q++;
        q++; // the state is a single letter (R, S, D, Z, T, ...)
        // Fields after the state, 0-based: ppid(0), pgrp, session, tty, tpgid, flags, minflt,
        // cminflt, majflt, cmajflt, utime(10), stime(11), cutime, cstime, priority, nice,
        // num_threads, itrealvalue, starttime(18).
        unsigned long long f_[32] = {0}; int k = 0;
        while (*q && k < 32) { f_[k++] = strtoull(q, &q, 10); while (*q == ' ') q++; }
        if (k < 19) continue;
        uint64_t *o = out + (count - 1) * 9; memset(o, 0, 72);
        o[0] = (uint64_t)pid;
        o[1] = f_[0]; // ppid
        o[2] = who((uid_t)pid, f_[0]);
        o[3] = (uint64_t)f_[18] * one; // starttime
        o[4] = (f_[10] + f_[11]) * one; // utime + stime
        // Memory: RSS pages from /proc/<pid>/statm, times the page size.
        char s[64]; snprintf(s, sizeof s, "/proc/%s/statm", e->d_name);
        FILE *g = fopen(s, "r");
        if (g) { unsigned long long a, b; if (fscanf(g, "%llu %llu", &a, &b) == 2) o[5] = b * page; fclose(g); }
        o[6] = 1; // readable: /proc/<pid>/stat is world-readable on Linux
        memcpy(o + 7, name, nl < 16 ? nl : 16);
    }
    closedir(d);
    return count;
}

uint64_t bt_path(uint32_t pid, uint8_t *out, size_t cap) {
    char p[64]; snprintf(p, sizeof p, "/proc/%u/exe", pid);
    char buf[PATH_MAX]; ssize_t n = readlink(p, buf, sizeof buf - 1);
    if (n <= 0 || (size_t)n > cap) return 0;
    memcpy(out, buf, (size_t)n); return (uint64_t)n;
}

// 0 if it is gone or was never there.
uint64_t bt_started(uint32_t pid) {
    char p[64]; snprintf(p, sizeof p, "/proc/%u/stat", pid);
    FILE *f = fopen(p, "r"); if (!f) return 0;
    char buf[2048]; size_t n = fread(buf, 1, sizeof buf - 1, f); buf[n] = 0; fclose(f);
    char *open = strchr(buf, '('); char *close = open ? strrchr(buf, ')') : NULL;
    if (!open || !close || close < open) return 0;
    char *q = close + 1; while (*q == ' ') q++;
    q++; // the state is a single letter
    unsigned long long f_[32] = {0}; int k = 0;
    while (*q && k < 32) { f_[k++] = strtoull(q, &q, 10); while (*q == ' ') q++; }
    if (k < 19) return 0;
    long hz = sysconf(_SC_CLK_TCK); if (hz <= 0) hz = 100;
    return (uint64_t)f_[18] * (10000000ull / (uint64_t)hz);
}

// Open TCP connections of this pid to other machines. 20 bytes each: 4 or 6, 0, port, address.
// The port is in network order, as on a Mac. -1 if the table could not be read.
// /proc/net/tcp stores addresses in host byte order, so parsing each 4-byte group and
// copying it back gives the network-order bytes the parser expects.
int64_t bt_tcp(uint32_t pid, uint8_t *out, size_t cap) {
    // Map socket inodes of this pid first.
    char dir[64]; snprintf(dir, sizeof dir, "/proc/%u/fd", pid);
    DIR *d = opendir(dir); if (!d) return 0;
    uint64_t *inodes = malloc(64 * sizeof *inodes); size_t ni = 0, capi = 64;
    if (!inodes) { closedir(d); return -1; }
    struct dirent *e;
    while ((e = readdir(d))) {
        char l[64]; snprintf(l, sizeof l, "/proc/%u/fd/%s", pid, e->d_name);
        char t[64]; ssize_t n = readlink(l, t, sizeof t - 1);
        if (n <= 0) continue;
        t[n] = 0;
        if (strncmp(t, "socket:[", 8)) continue;
        uint64_t ino = strtoull(t + 8, NULL, 10);
        if (ni == capi) { capi *= 2; uint64_t *m = realloc(inodes, capi * sizeof *m); if (!m) break; inodes = m; }
        inodes[ni++] = ino;
    }
    closedir(d);
    int64_t count = 0;
    static const char *files[2] = { "/proc/net/tcp", "/proc/net/tcp6" };
    for (int fi = 0; fi < 2; fi++) {
        FILE *f = fopen(files[fi], "r"); if (!f) continue;
        char line[512]; int first = 1;
        while (fgets(line, sizeof line, f)) {
            if (first) { first = 0; continue; } // header
            // sl local_address rem_address st tx_queue rx_queue tr uid timeout inode
            char la[64], ra[64];
            unsigned int rport, st, uid; unsigned long long ino;
            int got = sscanf(line, "%*d: %63[0-9A-Fa-f]:%*X %63[0-9A-Fa-f]:%X %X %*X:%*X %*X:%*X %*X %u %*u %llu",
                             la, ra, &rport, &st, &uid, &ino);
            if (got < 6) continue;
            if (st != 1) continue; // 1 = ESTABLISHED
            int owned = 0;
            for (size_t i = 0; i < ni; i++) if (inodes[i] == ino) { owned = 1; break; }
            if (!owned) continue;
            if ((size_t)(count + 1) * 20 > cap) break;
            uint8_t *o = out + count * 20; memset(o, 0, 20);
            if (fi == 0) { // IPv4: one 4-byte group
                o[0] = 4;
                uint32_t v = (uint32_t)strtoul(ra, NULL, 16);
                memcpy(o + 4, &v, 4);
            } else { // IPv6: four 4-byte groups. Parse each word separately: a 32-hex-char
                // string overflows strtoul's 64-bit range, which saturates at ULONG_MAX.
                o[0] = 6;
                for (int w = 0; w < 4; w++) {
                    char g[9];
                    memcpy(g, ra + w * 8, 8);
                    g[8] = 0;
                    uint32_t v = (uint32_t)strtoul(g, NULL, 16);
                    memcpy(o + 4 + w * 4, &v, 4);
                }
            }
            o[2] = (uint8_t)(rport >> 8); // port in network order
            o[3] = (uint8_t)(rport & 0xff);
            count++;
        }
        fclose(f);
    }
    free(inodes);
    return count;
}

// Programs of this user that can be asked to quit: processes with a readable path.
// Kernel threads have no path, and neither does anything that runs as another user.
int64_t bt_apps(uint64_t *out, size_t cap) {
    DIR *d = opendir("/proc"); if (!d) return -1;
    struct dirent *e; int64_t count = 0;
    uid_t me = getuid();
    while ((e = readdir(d))) {
        char *end; long pid = strtol(e->d_name, &end, 10);
        if (*end != 0 || pid <= 1) continue;
        char p[64]; snprintf(p, sizeof p, "/proc/%s/exe", e->d_name);
        if (access(p, R_OK) != 0) continue; // not ours to read
        char st[64]; snprintf(st, sizeof st, "/proc/%s/status", e->d_name);
        FILE *f = fopen(st, "r"); if (!f) continue;
        char line[256]; uid_t owner = me; int seen = 0;
        while (fgets(line, sizeof line, f)) {
            if (!strncmp(line, "Uid:", 4)) { owner = (uid_t)strtoul(line + 4, NULL, 10); seen = 1; break; }
        }
        fclose(f);
        if (!seen || owner != me) continue;
        if (count < (int64_t)cap) out[count++] = (uint64_t)pid;
    }
    closedir(d);
    return count;
}

// The same as Quit in its own menu: a graceful SIGTERM. It may ask to save, or say no.
int32_t bt_quit(uint32_t pid) {
    if (pid <= 1 || pid == (uint32_t)getpid()) return 0;
    return kill((pid_t)pid, SIGTERM) == 0 ? 1 : 0;
}

// 1 ended, 0 refused, -1 the process that started at `born` is already gone.
int32_t bt_kill(uint32_t pid, uint64_t born) {
    if (pid <= 1 || pid == (uint32_t)getpid() || born == 0 || bt_started(pid) != born) return -1;
    if (kill((pid_t)pid, SIGKILL) == 0) return 1;
    return errno == ESRCH ? -1 : 0;
}

uint64_t bt_home(uint8_t *out, size_t cap) {
    const char *h = getenv("HOME");
    if (!h) { struct passwd *pw = getpwuid(getuid()); h = pw ? pw->pw_dir : NULL; }
    return h ? put(h, out, cap) : 0;
}

uint64_t bt_temp(uint8_t *out, size_t cap) {
    const char *t = getenv("TMPDIR");
    return put(t && *t ? t : "/tmp", out, cap);
}

int32_t bt_exists(const uint8_t *p, size_t n) { char c[PATH_MAX]; struct stat s; return cpath(p, n, c) && lstat(c, &s) == 0; }

// Folder listing: names and sizes only. No file is ever opened.
uint64_t bt_dir_open(const uint8_t *p, size_t n) { char c[PATH_MAX]; return cpath(p, n, c) ? (uint64_t)(uintptr_t)opendir(c) : 0; }
void bt_dir_close(uint64_t d) { if (d) closedir((DIR *)(uintptr_t)d); }

// Length of the next name, 0 at the end. `kind`: 0 file, 1 folder, 2 link. `size` is the space it takes on the disk.
uint64_t bt_dir_next(uint64_t d, uint8_t *out, size_t cap, uint64_t *size, uint32_t *kind) {
    struct dirent *e;
    while ((e = readdir((DIR *)(uintptr_t)d))) {
        if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, "..")) continue;
        struct stat s; size_t n = strlen(e->d_name);
        if (n > cap || fstatat(dirfd((DIR *)(uintptr_t)d), e->d_name, &s, AT_SYMLINK_NOFOLLOW) != 0) continue;
        memcpy(out, e->d_name, n);
        *size = (uint64_t)s.st_blocks * 512; *kind = S_ISDIR(s.st_mode) ? 1 : S_ISLNK(s.st_mode) ? 2 : 0;
        return n;
    }
    return 0;
}

// The name of one autostart entry. `flags`: 1 it starts by itself, 2 its file says switched off.
// Reads a .desktop file: Name= and Hidden=. NoDisplay= does not switch it off.
uint64_t bt_agent(const uint8_t *p, size_t n, uint8_t *out, size_t cap, uint32_t *flags) {
    char c[PATH_MAX]; *flags = 0; if (!cpath(p, n, c)) return 0;
    FILE *f = fopen(c, "r"); if (!f) return 0;
    char line[1024]; char name[256] = {0}; int hidden = 0;
    while (fgets(line, sizeof line, f)) {
        if (!strncmp(line, "Name=", 5)) {
            char *v = line + 5; char *nl = strchr(v, '\n'); if (nl) *nl = 0;
            strncpy(name, v, sizeof name - 1);
        } else if (!strncmp(line, "Hidden=", 7)) {
            hidden = !strncmp(line + 7, "true", 4);
        }
    }
    fclose(f);
    *flags = (hidden ? 0u : 1u) | (hidden ? 2u : 0u);
    return name[0] ? put(name, out, cap) : 0;
}

// The names of the autostart entries this user has switched off, one per line. -1 if it would not say.
int64_t bt_disabled(uint8_t *out, size_t cap) {
    char home[PATH_MAX]; uint8_t hb[1024];
    uint64_t hn = bt_home(hb, sizeof hb);
    if (hn == 0) return -1;
    memcpy(home, hb, hn); home[hn] = 0;
    char user_dir[PATH_MAX]; snprintf(user_dir, sizeof user_dir, "%s/.config/autostart", home);
    static const char *dirs[2] = { NULL, "/etc/xdg/autostart" };
    dirs[0] = user_dir;
    size_t n = 0;
    for (int i = 0; i < 2; i++) {
        DIR *d = opendir(dirs[i]); if (!d) continue;
        struct dirent *e;
        while ((e = readdir(d))) {
            size_t l = strlen(e->d_name);
            if (l < 8 || strcmp(e->d_name + l - 8, ".desktop")) continue;
            char path[PATH_MAX]; snprintf(path, sizeof path, "%s/%s", dirs[i], e->d_name);
            FILE *f = fopen(path, "r"); if (!f) continue;
            char line[1024]; int hidden = 0;
            while (fgets(line, sizeof line, f)) if (!strncmp(line, "Hidden=", 7)) { hidden = !strncmp(line + 7, "true", 4); break; }
            fclose(f);
            if (!hidden) continue;
            if (n + l + 1 > cap) continue;
            memcpy(out + n, e->d_name, l); n += l; out[n++] = '\n';
        }
        closedir(d);
    }
    return (int64_t)n;
}

// Switches one autostart entry on or off by writing Hidden= to its .desktop file.
// The file stays; nothing is deleted.
int32_t bt_switch(const uint8_t *label, size_t n, int32_t on) {
    char l[PATH_MAX], path[PATH_MAX];
    if (!cpath(label, n, l) || strchr(l, '/')) return 0;
    char home[PATH_MAX]; uint8_t hb[1024];
    uint64_t hn = bt_home(hb, sizeof hb);
    if (hn == 0) return 0;
    memcpy(home, hb, hn); home[hn] = 0;
    snprintf(path, sizeof path, "%s/.config/autostart/%s", home, l);
    FILE *f = fopen(path, "r");
    if (!f) { snprintf(path, sizeof path, "/etc/xdg/autostart/%s", l); f = fopen(path, "r"); }
    if (!f) return 0;
    fclose(f);
    // Rewrite with the Hidden= line set.
    f = fopen(path, "r"); if (!f) return 0;
    char tmp[PATH_MAX + 16]; snprintf(tmp, sizeof tmp, "%s.bt-tmp", path);
    FILE *w = fopen(tmp, "w"); if (!w) { fclose(f); return 0; }
    char line[1024]; int wrote = 0;
    while (fgets(line, sizeof line, f)) {
        if (!strncmp(line, "Hidden=", 7)) { fprintf(w, "Hidden=%s\n", on ? "false" : "true"); wrote = 1; }
        else fputs(line, w);
    }
    if (!wrote) fprintf(w, "Hidden=%s\n", on ? "false" : "true");
    fclose(f); fclose(w);
    if (rename(tmp, path) != 0) { remove(tmp); return 0; }
    return 1;
}

// Processes that use a microphone or a camera at this moment. -1 if it cannot say.
// Reads which devices are open: /dev/snd/* and /dev/video*.
int64_t bt_mic(uint64_t *out, size_t cap) {
    DIR *d = opendir("/proc"); if (!d) return -1;
    struct dirent *e; int64_t count = 0;
    while ((e = readdir(d))) {
        char *end; long pid = strtol(e->d_name, &end, 10);
        if (*end != 0 || pid <= 1) continue;
        char dir[64]; snprintf(dir, sizeof dir, "/proc/%s/fd", e->d_name);
        DIR *fd = opendir(dir); if (!fd) continue;
        struct dirent *f2; int uses = 0;
        while ((f2 = readdir(fd))) {
            char l[64]; snprintf(l, sizeof l, "/proc/%s/fd/%s", e->d_name, f2->d_name);
            char t[64]; ssize_t n = readlink(l, t, sizeof t - 1);
            if (n <= 0) continue;
            t[n] = 0;
            if (!strncmp(t, "/dev/snd/", 9) || !strncmp(t, "/dev/video", 10)) { uses = 1; break; }
        }
        closedir(fd);
        if (uses && count < (int64_t)cap) out[count++] = (uint64_t)pid;
    }
    closedir(d);
    return count;
}
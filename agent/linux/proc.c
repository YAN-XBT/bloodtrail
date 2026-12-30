#define _GNU_SOURCE
#include <dirent.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <time.h>
#include <unistd.h>

uint64_t bt_now(void) {
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
    return (uint64_t)ts.tv_sec * 10000000 + ts.tv_nsec / 100;
}

// /proc/stat and /proc/PID/stat both use USER_HZ. Guest time is already
// included in user/nice, so only sum the first eight columns.
int bt_ticks(uint64_t *total, uint64_t *idle) {
    FILE *f = fopen("/proc/stat", "r");
    if (!f) return 0;
    unsigned long long t[8];
    int n = fscanf(f, "cpu %llu %llu %llu %llu %llu %llu %llu %llu",
                   t, t+1, t+2, t+3, t+4, t+5, t+6, t+7);
    fclose(f);
    if (n != 8) return 0;
    *total = 0;
    for (int i = 0; i < 8; i++) *total += t[i];
    *idle = t[3] + t[4];
    return 1;
}

int bt_disk(uint64_t *avail, uint64_t *total) {
    struct statvfs s;
    if (statvfs("/", &s)) return 0;
    *avail = s.f_bavail * s.f_frsize;
    *total = s.f_blocks * s.f_frsize;
    return 1;
}

static int usage(const char *capacity, const char *available, uint64_t *total, uint64_t *used) {
    FILE *f = fopen("/proc/meminfo", "r");
    if (!f) return 0;
    char line[256], key[64];
    unsigned long long value, size = 0, free_kb = 0;
    int found = 0;
    while (fgets(line, sizeof line, f)) {
        if (sscanf(line, "%63s %llu", key, &value) != 2) continue;
        if (!strcmp(key, capacity)) { size = value; found |= 1; }
        if (!strcmp(key, available)) { free_kb = value; found |= 2; }
        if (found == 3) break;
    }
    fclose(f);
    if (found != 3 || free_kb > size) return 0;
    *total = size * 1024;
    *used = (size - free_kb) * 1024;
    return 1;
}

int bt_memory(uint64_t *total, uint64_t *used) {
    return usage("MemTotal:", "MemAvailable:", total, used);
}

int64_t bt_swap(void) {
    uint64_t total, used;
    return usage("SwapTotal:", "SwapFree:", &total, &used) ? (int64_t)used : -1;
}

// Linux PSI is a stall percentage, not a macOS pressure category.
int bt_pressure(void) { return 0; }
double bt_psi(void) {
    FILE *f = fopen("/proc/pressure/memory", "r");
    if (!f) return -1;
    double value;
    int ok = fscanf(f, "some avg10=%lf", &value);
    fclose(f);
    return ok == 1 ? value : -1;
}

// comm can contain spaces, newlines and parentheses. The last ')' delimits
// field 2; all following fields after the state are numeric.
static int process(int dir, uint64_t *row, long page) {
    char text[4096];
    int fd = openat(dir, "stat", O_RDONLY | O_CLOEXEC);
    if (fd < 0) return 0;
    ssize_t n = read(fd, text, sizeof text - 1);
    close(fd);
    if (n <= 0) return 0;
    text[n] = 0;
    char *start = strchr(text, '('), *end = strrchr(text, ')');
    if (!start || !end || end <= start || end[1] != ' ' || end[2] == 'Z') return 0;
    size_t len = (size_t)(end - start - 1);
    memset(row + 5, 0, 16);
    memcpy(row + 5, start + 1, len < 15 ? len : 15);
    char *save = NULL;
    char *field = strtok_r(end + 1, " ", &save);
    for (int i = 3; i <= 24; i++, field = strtok_r(NULL, " ", &save)) {
        if (!field) return 0;
        if (i == 14) row[3] = strtoull(field, NULL, 10);
        if (i == 15) row[3] += strtoull(field, NULL, 10);
        if (i == 22) row[2] = strtoull(field, NULL, 10);
        if (i == 24) row[4] = strtoull(field, NULL, 10) * page;
    }
    return 1;
}

// Seven 64-bit words per process: pid, uid, start ticks, CPU ticks, RSS, comm.
int64_t bt_procs(uint64_t *out, size_t cap) {
    long page = sysconf(_SC_PAGESIZE);
    if (page <= 0) return -1;
    DIR *proc = opendir("/proc");
    if (!proc) return -1;
    size_t count = 0;
    struct dirent *entry;
    while ((entry = readdir(proc))) {
        char *end;
        unsigned long pid = strtoul(entry->d_name, &end, 10);
        if (!pid || *end) continue;
        int dir = openat(dirfd(proc), entry->d_name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW);
        if (dir < 0) continue;
        struct stat st;
        if (!fstat(dir, &st) && st.st_uid == getuid()) {
            if (count >= cap / 7) count++;
            else if (process(dir, out + 7 * count, page)) {
                out[count * 7] = pid;
                out[count * 7 + 1] = st.st_uid;
                count++;
            }
        }
        close(dir);
    }
    closedir(proc);
    return (int64_t)count;
}

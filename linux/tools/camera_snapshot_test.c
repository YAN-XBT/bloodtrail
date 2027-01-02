// Tests the real Linux TCP/camera sampler without touching /proc, /dev or any actual camera.
// Redirect only the read-only proc/dev paths used by bt_tcp to fixtures.
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

extern int64_t bt_tcp(uint8_t *out, size_t cap);
extern int64_t bt_cams(uint64_t *out, size_t cap);
extern DIR *__real_opendir(const char *path);
extern FILE *__real_fopen(const char *path, const char *mode);

static const char *fixture;
static int network_fails;
static char tcp[] = "sl local_address rem_address st tx_queue rx_queue tr tm->when retrnsmt uid timeout inode\n"
    "0: 0100007F:1F90 017100CB:01BB 01 00000000:00000000 00:00000000 00000000 1000 0 555\n";
static char empty[] = "sl local_address rem_address st\n";

DIR *__wrap_opendir(const char *path) {
    char p[PATH_MAX];
    if (!strcmp(path, "/proc") || !strcmp(path, "/dev") || !strncmp(path, "/proc/", 6)) {
        if (snprintf(p, sizeof p, "%s%s", fixture, path) >= (int)sizeof p) { errno = ENAMETOOLONG; return NULL; }
        return __real_opendir(p);
    }
    return __real_opendir(path);
}

FILE *__wrap_fopen(const char *path, const char *mode) {
    if (!strcmp(path, "/proc/net/tcp") || !strcmp(path, "/proc/net/tcp6")) {
        if (network_fails == 1 || (network_fails == 2 && !strcmp(path, "/proc/net/tcp6"))) { errno = EACCES; return NULL; }
        if (!strcmp(path, "/proc/net/tcp")) return fmemopen(tcp, strlen(tcp), "r");
        return fmemopen(empty, strlen(empty), "r");
    }
    return __real_fopen(path, mode);
}

static int failures;
static void check(const char *name, int ok) {
    printf("%s %s\n", ok ? "ok" : "FAIL", name);
    if (!ok) failures++;
}

static void sample(const char *name, int64_t want_tcp, int64_t want_cams) {
    uint8_t b[48]; memset(b, 0xA5, sizeof b);
    uint64_t cams[2] = {0};
    int64_t n = bt_tcp(b, sizeof b), c = bt_cams(cams, 2);
    printf("%s: TCP=%lld, camera count=%lld, pid=%llu\n", name, (long long)n, (long long)c, (unsigned long long)cams[0]);
    uint32_t owner; memcpy(&owner, b, sizeof owner);
    int unchanged = 1;
    for (size_t i = 0; i < sizeof b; i++) if (b[i] != 0xA5) unchanged = 0;
    check(name, n == want_tcp && c == want_cams && (c != 1 || cams[0] == 1234) &&
        (n >= 0 || unchanged) &&
        (n != 1 || (owner == 1234 && b[4] == 4 && b[6] == 1 && b[7] == 187 && b[8] == 203 && b[9] == 0 && b[10] == 113 && b[11] == 1)));
}

int main(int argc, char **argv) {
    if (argc != 2) return 2;
    fixture = argv[1];
    char link[PATH_MAX], socket[PATH_MAX];
    if (snprintf(link, sizeof link, "%s/proc/1234/fd/0", fixture) >= (int)sizeof link) return 2;
    if (snprintf(socket, sizeof socket, "%s/proc/1234/fd/1", fixture) >= (int)sizeof socket) return 2;
    if (symlink("socket:[555]", socket)) { perror("fixture socket symlink"); return 2; }
    if (symlink("/dev/video0", link)) { perror("fixture camera symlink"); return 2; }
    sample("camera and network visible", 1, 1);
    network_fails = 1;
    if (unlink(link)) { perror("close fixture camera"); return 2; }
    sample("camera stopped while network table unreadable", -1, 0);
    if (symlink("/dev/video0", link)) { perror("reopen fixture camera"); return 2; }
    sample("camera started while network table unreadable", -1, 1);
    if (unlink(link)) return 2;
    sample("camera stopped again on repeated network failure", -1, 0);
    network_fails = 0;
    sample("network recovered without camera", 1, 0);
    network_fails = 2;
    if (symlink("/dev/video0", link)) return 2;
    sample("camera newly started while only IPv6 table unreadable", -1, 1);
    network_fails = 0;
    sample("camera and network recovered", 1, 1);
    if (unlink(link) || unlink(socket)) return 2;
    return failures != 0;
}

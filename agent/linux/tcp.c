#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

typedef struct {
    uint64_t inode;
    uint32_t last_pid;
    uint16_t port;
    uint8_t family;
    uint8_t address[16];
} Socket;

static int compare(const void *a, const void *b) {
    const Socket *x = a, *y = b;
    return (x->inode > y->inode) - (x->inode < y->inode);
}

// The kernel prints IPv4 and IPv6 as native-endian 32-bit words.
static void table(const char *path, int family, Socket *list, size_t *count, size_t cap, uint64_t *partial) {
    FILE *f = fopen(path, "r");
    if (!f) {
        if (family == 4 || errno != ENOENT) *partial = 1;
        return;
    }
    char line[1024];
    while (fgets(line, sizeof line, f)) {
        char hex[33];
        unsigned port, state;
        unsigned long long inode;
        if (sscanf(line, "%*s %*s %32[0-9A-Fa-f]:%x %x %*s %*s %*s %*s %*s %llu",
                   hex, &port, &state, &inode) != 4 || state != 1 || !inode) continue;
        int words = family == 4 ? 1 : 4;
        if (strlen(hex) != (size_t)words * 8) continue;
        if (*count >= cap) { *partial = 1; break; }
        Socket *s = &list[(*count)++];
        s->inode = inode;
        s->port = port;
        s->family = family;
        for (int i = 0; i < words; i++) {
            unsigned word;
            if (sscanf(hex + 8*i, "%8x", &word) != 1) break;
            memcpy(s->address + 4*i, &word, 4);
        }
    }
    if (ferror(f)) *partial = 1;
    fclose(f);
}

// Join the namespace's established TCP sockets to the selected user's file
// descriptors. Return at most one row per (pid, socket), even for dup'd fds.
uint64_t bt_tcp(const uint32_t *ids, size_t n, uint8_t *out, size_t bytes,
                uint64_t *denied, uint64_t *partial) {
    size_t limit = bytes / 24, count = 0, used = 0;
    Socket *list = calloc(limit, sizeof *list);
    if (!list) { *partial = 1; return 0; }
    table("/proc/net/tcp", 4, list, &count, limit, partial);
    table("/proc/net/tcp6", 6, list, &count, limit, partial);
    qsort(list, count, sizeof *list, compare);
    for (size_t i = 0; i < n && count; i++) {
        char path[64];
        snprintf(path, sizeof path, "/proc/%u/fd", ids[i]);
        DIR *dir = opendir(path);
        if (!dir) { if (errno != ENOENT) (*denied)++; continue; }
        struct stat st;
        if (fstat(dirfd(dir), &st) || st.st_uid != getuid()) {
            (*denied)++;
            closedir(dir);
            continue;
        }
        struct dirent *entry;
        while ((entry = readdir(dir))) {
            if (entry->d_name[0] == '.') continue;
            char target[64];
            ssize_t len = readlinkat(dirfd(dir), entry->d_name, target, sizeof target - 1);
            if (len < 0) { if (errno != ENOENT) *partial = 1; continue; }
            target[len] = 0;
            unsigned long long inode;
            if (sscanf(target, "socket:[%llu]", &inode) != 1) continue;
            Socket key = { .inode = inode };
            Socket *s = bsearch(&key, list, count, sizeof *list, compare);
            if (!s || s->last_pid == ids[i]) continue;
            if (used == limit) { *partial = 1; break; }
            s->last_pid = ids[i];
            uint8_t *row = out + 24 * used++;
            memcpy(row, &ids[i], 4);
            memcpy(row+4, &s->port, 2);
            row[6] = s->family;
            memcpy(row+8, s->address, 16);
        }
        closedir(dir);
    }
    free(list);
    return used;
}

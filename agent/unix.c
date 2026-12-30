#ifdef __linux__
#define _GNU_SOURCE
#endif
#include <stdint.h>
#include <stdlib.h>
#include <poll.h>
#include <signal.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/file.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

static int address(const char *dir, struct sockaddr_un *a) {
    struct stat s;
    if (lstat(dir, &s) || !S_ISDIR(s.st_mode) || s.st_uid != getuid() || (s.st_mode & 077))
        return -1;
    memset(a, 0, sizeof *a);
    a->sun_family = AF_UNIX;
#ifdef __APPLE__
    a->sun_len = sizeof *a;
#endif
    int n = snprintf(a->sun_path, sizeof a->sun_path, "%s/v2.sock", dir);
    return n > 0 && (size_t)n < sizeof a->sun_path ? 0 : -1;
}

static int local_listen(const char *dir) {
    struct sockaddr_un a;
    if (mkdir(dir, 0700) && errno != EEXIST) return -1;
    if (address(dir, &a)) return -1;
    // Hold this lock for the process lifetime. Only its owner may replace a stale socket.
    int lock = open(dir, O_RDONLY | O_DIRECTORY | O_NOFOLLOW);
    if (lock < 0) return -1;
    if (flock(lock, LOCK_EX | LOCK_NB)) { close(lock); return -1; }
    struct stat old;
    if (!lstat(a.sun_path, &old) && S_ISSOCK(old.st_mode)) unlink(a.sun_path);
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd >= 0 && !bind(fd, (struct sockaddr *)&a, sizeof a) && !listen(fd, 16)) return fd;
    if (fd >= 0) close(fd);
    close(lock);
    return -1;
}

static int same_user(int fd) {
#ifdef __linux__
    struct ucred peer;
    socklen_t len = sizeof peer;
    return !getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &peer, &len) && peer.uid == getuid();
#else
    uid_t uid;
    gid_t gid;
    return !getpeereid(fd, &uid, &gid) && uid == getuid();
#endif
}

static int check_peer(int fd) {
    if (fd < 0) return -1;
    struct timeval limit = { .tv_usec = 500000 };
    if (!same_user(fd) ||
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, sizeof limit) ||
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &limit, sizeof limit)) {
        close(fd);
        return -1;
    }
    return fd;
}

static int local_connect(const char *dir) {
    struct sockaddr_un a;
    if (address(dir, &a)) return -1;
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    if (!connect(fd, (struct sockaddr *)&a, sizeof a)) return check_peer(fd);
    close(fd);
    return -1;
}

static const char *directory(void) {
    const char *custom = getenv("BT_AGENT_DIR");
    if (custom) return custom;
    static char dir[1024];
#ifdef __linux__
    const char *runtime = getenv("XDG_RUNTIME_DIR");
    if (runtime && *runtime == '/') {
        int n = snprintf(dir, sizeof dir, "%s/bloodtrail-agent-v2", runtime);
        if (n > 0 && (size_t)n + sizeof "/v2.sock" <= sizeof(((struct sockaddr_un *)0)->sun_path)) return dir;
    }
    snprintf(dir, sizeof dir, "/tmp/bloodtrail-agent-%u-v2", (unsigned)getuid());
#else
    if (!confstr(_CS_DARWIN_USER_TEMP_DIR, dir, sizeof dir)) return "";
    strlcat(dir, "bloodtrail-agent-v2", sizeof dir);
#endif
    return dir;
}

int bt_mine(uint32_t pid, uint32_t uid) { (void)pid; return uid == getuid(); }
static int server = -1, peer = -1;
int bt_listen(void) {
    signal(SIGPIPE, SIG_IGN);
    server = local_listen(directory());
    return server >= 0;
}

// 0: timeout, -1: EOF, -(minutes+2): local request, positive: stdin bytes.
int bt_wait(int mcp, int timeout, uint8_t *buf, size_t cap) {
    struct pollfd fds[] = {{mcp ? STDIN_FILENO : -1, POLLIN, 0}, {server, POLLIN, 0}};
    if (poll(fds, 2, timeout) <= 0) return 0;
    if (fds[0].revents) {
        ssize_t n = read(STDIN_FILENO, buf, cap);
        return n > 0 ? (int)n : -1;
    }
    peer = check_peer(accept(server, NULL, NULL));
    if (peer < 0) return 0;
    uint8_t minutes;
    if (read(peer, &minutes, 1) == 1 && minutes <= 60) return -2 - minutes;
    close(peer);
    return 0;
}

void bt_reply(const uint8_t *data, size_t n) {
    while (n > 0) {
        ssize_t sent = write(peer, data, n);
        if (sent <= 0) break;
        n -= sent;
        data += sent;
    }
    close(peer);
}

int bt_request(uint8_t minutes, uint8_t *data, size_t cap) {
    int fd = local_connect(directory());
    if (fd < 0) return 0;
    signal(SIGPIPE, SIG_IGN);
    size_t n = 0;
    if (write(fd, &minutes, 1) == 1) {
        while (n < cap) {
            ssize_t got = read(fd, data + n, cap - n);
            if (got < 0) { n = 0; break; }
            if (!got) break;
            n += got;
        }
    }
    close(fd);
    return n == cap ? 0 : (int)n;
}

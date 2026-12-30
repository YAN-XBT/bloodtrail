#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <sddl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// Neither Windows commit charge nor memory load is a direct equivalent.
int bt_pressure(void) { return 0; }
int64_t bt_swap(void) { return -1; }

static int token_user(HANDLE process, TOKEN_USER *user, DWORD size) {
    HANDLE token;
    DWORD needed;
    if (!OpenProcessToken(process, TOKEN_QUERY, &token)) return 0;
    BOOL ok = GetTokenInformation(token, TokenUser, user, size, &needed);
    CloseHandle(token);
    return ok;
}

static union { TOKEN_USER user; BYTE space[512]; } me;
static int identity(void) {
    return me.user.User.Sid != NULL || token_user(GetCurrentProcess(), &me.user, sizeof me);
}

// Session IDs alone do not identify a Windows user.
int bt_mine(uint32_t pid, uint32_t session) {
    (void)session;
    union { TOKEN_USER user; BYTE space[512]; } other;
    if (!identity()) return 0;
    HANDLE p = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    if (!p) return 0;
    int ok = token_user(p, &other.user, sizeof other) && EqualSid(me.user.User.Sid, other.user.User.Sid);
    CloseHandle(p);
    return ok;
}

static char name[320];
static HANDLE pipe_handle = INVALID_HANDLE_VALUE, connected;
static OVERLAPPED connect_op;

static int pipe_name(char *sid, size_t cap) {
    LPSTR text;
    if (!identity() || !ConvertSidToStringSidA(me.user.User.Sid, &text)) return 0;
    snprintf(sid, cap, "%s", text);
    LocalFree(text);
    DWORD tag = 0;
    const unsigned char *p = (const unsigned char *)getenv("BT_AGENT_DIR");
    if (p) while (*p) tag = tag * 31 + *p++;
    snprintf(name, sizeof name, "\\\\.\\pipe\\BloodTrail.v2.%s.%lu", sid, (unsigned long)tag);
    return 1;
}

static void listen_next(void) {
    ResetEvent(connected);
    ZeroMemory(&connect_op, sizeof connect_op);
    connect_op.hEvent = connected;
    if (ConnectNamedPipe(pipe_handle, &connect_op) || GetLastError() == ERROR_PIPE_CONNECTED)
        SetEvent(connected);
}

int bt_listen(void) {
    char sid[192], acl[256];
    if (!pipe_name(sid, sizeof sid)) return 0;
    snprintf(acl, sizeof acl, "D:P(A;;GA;;;%s)", sid);
    PSECURITY_DESCRIPTOR sd = NULL;
    if (!ConvertStringSecurityDescriptorToSecurityDescriptorA(acl, SDDL_REVISION_1, &sd, NULL)) return 0;
    SECURITY_ATTRIBUTES sa = {sizeof sa, sd, FALSE};
    pipe_handle = CreateNamedPipeA(name, PIPE_ACCESS_DUPLEX | FILE_FLAG_FIRST_PIPE_INSTANCE | FILE_FLAG_OVERLAPPED,
        PIPE_TYPE_MESSAGE | PIPE_READMODE_MESSAGE | PIPE_WAIT | PIPE_REJECT_REMOTE_CLIENTS,
        1, 65536, 16, 500, &sa);
    LocalFree(sd);
    if (pipe_handle == INVALID_HANDLE_VALUE) return 0;
    connected = CreateEventW(NULL, TRUE, FALSE, NULL);
    if (!connected) { CloseHandle(pipe_handle); pipe_handle = INVALID_HANDLE_VALUE; return 0; }
    listen_next();
    return 1;
}

// All local pipe I/O is bounded, including clients which connect but send nothing.
static int transfer(HANDLE h, int write, void *data, DWORD size) {
    OVERLAPPED op = {0};
    op.hEvent = CreateEventW(NULL, TRUE, FALSE, NULL);
    if (!op.hEvent) return 0;
    DWORD n = 0;
    BOOL ok = write ? WriteFile(h, data, size, &n, &op) : ReadFile(h, data, size, &n, &op);
    if (!ok && GetLastError() == ERROR_IO_PENDING) {
        if (WaitForSingleObject(op.hEvent, 500) != WAIT_OBJECT_0) CancelIoEx(h, &op);
        ok = GetOverlappedResult(h, &op, &n, TRUE);
    }
    CloseHandle(op.hEvent);
    return ok ? (int)n : 0;
}

int bt_request(uint8_t minutes, uint8_t *data, size_t cap) {
    char sid[192];
    if (!pipe_name(sid, sizeof sid)) return 0;
    HANDLE h;
    for (int i = 0; i < 4; i++) {
        h = CreateFileA(name, GENERIC_READ | GENERIC_WRITE, 0, NULL, OPEN_EXISTING,
                        FILE_FLAG_OVERLAPPED | SECURITY_SQOS_PRESENT | SECURITY_IDENTIFICATION, NULL);
        if (h != INVALID_HANDLE_VALUE) break;
        if (GetLastError() != ERROR_PIPE_BUSY || !WaitNamedPipeA(name, 500)) return 0;
    }
    if (h == INVALID_HANDLE_VALUE) return 0;
    ULONG pid;
    int n = 0;
    if (GetNamedPipeServerProcessId(h, &pid) && bt_mine(pid, 0) && transfer(h, 1, &minutes, 1)) {
        n = transfer(h, 0, data, (DWORD)cap);
        uint8_t ack = 1;
        transfer(h, 1, &ack, 1);
    }
    CloseHandle(h);
    return n;
}

void bt_reply(const uint8_t *data, size_t n) {
    uint8_t ack;
    if (transfer(pipe_handle, 1, (void *)data, (DWORD)n)) transfer(pipe_handle, 0, &ack, 1);
    DisconnectNamedPipe(pipe_handle);
    listen_next();
}

// Anonymous stdio pipes need a blocking reader. Only the main thread touches Blood.
static HANDLE ready, consumed;
static BYTE input[8192];
static DWORD length;
static DWORD WINAPI reader(void *unused) {
    (void)unused;
    for (;;) {
        if (!ReadFile(GetStdHandle(STD_INPUT_HANDLE), input, sizeof input, &length, NULL)) length = 0;
        SetEvent(ready);
        if (!length) return 0;
        WaitForSingleObject(consumed, INFINITE);
    }
}

int bt_wait(int mcp, int timeout, uint8_t *buf, size_t cap) {
    if (mcp && !ready) {
        ready = CreateEventW(NULL, FALSE, FALSE, NULL);
        consumed = CreateEventW(NULL, FALSE, FALSE, NULL);
        HANDLE worker = CreateThread(NULL, 0, reader, NULL, 0, NULL);
        if (!worker) return -1;
        CloseHandle(worker);
    }
    HANDLE events[2];
    DWORD n = 0;
    if (ready) events[n++] = ready;
    if (connected) events[n++] = connected;
    DWORD event = WaitForMultipleObjects(n, events, FALSE, timeout);
    if (event == WAIT_TIMEOUT) return 0;
    if (event >= n) return -1;
    if (events[event] == ready) {
        DWORD got = length;
        if (!got || got > cap) return -1;
        memcpy(buf, input, got);
        SetEvent(consumed);
        return (int)got;
    }
    uint8_t minutes;
    if (transfer(pipe_handle, 0, &minutes, 1) && minutes <= 60) return -2 - minutes;
    DisconnectNamedPipe(pipe_handle);
    listen_next();
    return 0;
}

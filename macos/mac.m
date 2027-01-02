// The only file that talks to macOS. Nothing here connects to anything.
// Five calls change something, each only after a yes in the window: bt_quit, bt_kill, bt_switch, and bt_wipe and bt_unfold in wipe.h, the only two that delete.
#import <AppKit/AppKit.h>
#import <CoreAudio/CoreAudio.h>
#import <QuartzCore/CAMetalLayer.h>
#import <Security/Security.h>
#include <arpa/inet.h>
#include <dirent.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <signal.h>
#include <spawn.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/proc_info.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <unistd.h>

// Times are 100 ns units, as in the rest of the program. Paths come in as (pointer, length).
static uint64_t ticks(struct timeval t) { return (uint64_t)t.tv_sec * 10000000ull + (uint64_t)t.tv_usec * 10ull; }

static int cpath(const uint8_t *p, size_t n, char out[PATH_MAX]) {
    if (n == 0 || n >= PATH_MAX || memchr(p, 0, n)) return 0;
    memcpy(out, p, n); out[n] = 0; return 1;
}

static uint64_t put(NSString *s, uint8_t *out, size_t cap) {
    const char *u = s.UTF8String; size_t n = u ? strlen(u) : 0;
    if (n == 0 || n > cap) return 0;
    memcpy(out, u, n); return n;
}

uint64_t bt_now(void) { struct timeval t; gettimeofday(&t, NULL); return ticks(t); }
uint32_t bt_own_pid(void) { return (uint32_t)getpid(); }

// Used the way Activity Monitor counts it: apps, wired and compressed.
int32_t bt_memory(uint64_t *total, uint64_t *used) {
    size_t n = sizeof *total;
    if (sysctlbyname("hw.memsize", total, &n, NULL, 0) != 0) return 0;
    vm_statistics64_data_t v; mach_msg_type_number_t c = HOST_VM_INFO64_COUNT; mach_port_t h = mach_host_self();
    kern_return_t rc = host_statistics64(h, HOST_VM_INFO64, (host_info64_t)&v, &c);
    mach_port_deallocate(mach_task_self(), h);
    if (rc != KERN_SUCCESS) return 0;
    uint64_t apps = v.internal_page_count > v.purgeable_count ? v.internal_page_count - v.purgeable_count : 0;
    *used = (apps + v.wire_count + v.compressor_page_count) * (uint64_t)vm_kernel_page_size;
    return 1;
}

// (idle, system including idle, user)
int32_t bt_cpu(uint64_t *idle, uint64_t *kernel, uint64_t *user) {
    host_cpu_load_info_data_t v; mach_msg_type_number_t c = HOST_CPU_LOAD_INFO_COUNT; mach_port_t h = mach_host_self();
    kern_return_t rc = host_statistics(h, HOST_CPU_LOAD_INFO, (host_info_t)&v, &c);
    mach_port_deallocate(mach_task_self(), h);
    if (rc != KERN_SUCCESS) return 0;
    uint64_t one = 10000000ull / (uint64_t)sysconf(_SC_CLK_TCK);
    *idle = v.cpu_ticks[CPU_STATE_IDLE] * one;
    *kernel = *idle + v.cpu_ticks[CPU_STATE_SYSTEM] * one;
    *user = ((uint64_t)v.cpu_ticks[CPU_STATE_USER] + v.cpu_ticks[CPU_STATE_NICE]) * one;
    return 1;
}

int32_t bt_disk(uint64_t *avail, uint64_t *total) {
    struct statfs s;
    if (statfs("/", &s) != 0) return 0;
    *avail = s.f_bavail * (uint64_t)s.f_bsize; *total = s.f_blocks * (uint64_t)s.f_bsize; return 1;
}

// Who a process works for: Safari for its page processes. Not a documented call, so its absence is fine.
static pid_t boss(pid_t pid, pid_t parent) {
    static pid_t (*ask)(pid_t); static dispatch_once_t once;
    dispatch_once(&once, ^{ ask = (pid_t (*)(pid_t))dlsym(RTLD_DEFAULT, "responsibility_get_pid_responsible_for_pid"); });
    pid_t r = ask ? ask(pid) : 0;
    return r > 1 && r != pid ? r : parent;
}

// Nine numbers each: pid, parent, user, start, cpu, memory, readable, and the short name in two.
// Returns how many there are, which may be more than fit; -1 if macOS refused.
int64_t bt_procs(uint64_t *out, size_t cap) {
    int mib[3] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL }; size_t n = 0;
    if (sysctl(mib, 3, NULL, &n, NULL, 0) != 0) return -1;
    n += 64 * sizeof(struct kinfo_proc);
    struct kinfo_proc *k = malloc(n); if (!k) return -1;
    if (sysctl(mib, 3, k, &n, NULL, 0) != 0) { free(k); return -1; }
    static mach_timebase_info_data_t base; if (base.denom == 0) mach_timebase_info(&base);
    int64_t count = 0;
    for (size_t i = 0; i < n / sizeof *k; i++) {
        pid_t pid = k[i].kp_proc.p_pid;
        if (k[i].kp_proc.p_stat == SZOMB) continue;
        if ((size_t)(count + 1) * 9 <= cap) {
            uint64_t *o = out + count * 9; memset(o, 0, 72);
            struct rusage_info_v2 r; int ok = proc_pid_rusage(pid, RUSAGE_INFO_V2, (rusage_info_t *)&r) == 0;
            o[0] = (uint64_t)pid; o[1] = (uint64_t)boss(pid, k[i].kp_eproc.e_ppid); o[2] = k[i].kp_eproc.e_ucred.cr_uid;
            o[3] = ticks(k[i].kp_proc.p_starttime);
            if (ok) { o[4] = (uint64_t)((double)(r.ri_user_time + r.ri_system_time) * base.numer / base.denom / 100.0); o[5] = r.ri_phys_footprint; o[6] = 1; }
            strncpy((char *)(o + 7), k[i].kp_proc.p_comm, 16);
        }
        count++;
    }
    free(k); return count;
}

uint64_t bt_path(uint32_t pid, uint8_t *out, size_t cap) {
    char p[PROC_PIDPATHINFO_MAXSIZE]; int n = proc_pidpath((int)pid, p, sizeof p);
    if (n <= 0 || (size_t)n > cap) return 0;
    memcpy(out, p, (size_t)n); return (uint64_t)n;
}

// 0 if it is gone or was never there.
uint64_t bt_started(uint32_t pid) {
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_PID, (int)pid }; struct kinfo_proc k; size_t n = sizeof k;
    if (sysctl(mib, 4, &k, &n, NULL, 0) != 0 || n < sizeof k || k.kp_proc.p_stat == SZOMB) return 0;
    return ticks(k.kp_proc.p_starttime);
}

// Open TCP connections, 20 bytes each: 4 or 6, 0, port, address. -1 refused, 0 also when it has just exited.
int64_t bt_tcp(uint32_t pid, uint8_t *out, size_t cap) {
    errno = 0; int n = proc_pidinfo((int)pid, PROC_PIDLISTFDS, 0, NULL, 0);
    if (n <= 0) return errno == EPERM ? -1 : 0;
    n += 32 * (int)sizeof(struct proc_fdinfo);
    struct proc_fdinfo *f = malloc((size_t)n); if (!f) return -1;
    n = proc_pidinfo((int)pid, PROC_PIDLISTFDS, 0, f, n);
    int64_t count = 0;
    for (int i = 0; i < n / (int)sizeof *f; i++) {
        if (f[i].proc_fdtype != PROX_FDTYPE_SOCKET) continue;
        struct socket_fdinfo s;
        if (proc_pidfdinfo((int)pid, f[i].proc_fd, PROC_PIDFDSOCKETINFO, &s, sizeof s) < (int)sizeof s) continue;
        if (s.psi.soi_kind != SOCKINFO_TCP || s.psi.soi_proto.pri_tcp.tcpsi_state != TSI_S_ESTABLISHED) continue;
        struct in_sockinfo *a = &s.psi.soi_proto.pri_tcp.tcpsi_ini; int v4 = (a->insi_vflag & INI_IPV4) != 0;
        if ((size_t)(count + 1) * 20 > cap) break;
        uint8_t *o = out + count * 20; memset(o, 0, 20); o[0] = v4 ? 4 : 6;
        uint16_t port = (uint16_t)a->insi_fport; memcpy(o + 2, &port, 2); // already in network order
        if (v4) memcpy(o + 4, &a->insi_faddr.ina_46.i46a_addr4, 4); else memcpy(o + 4, &a->insi_faddr.ina_6, 16);
        // Inside link-local addresses macOS keeps the number of the network interface, which is not part of the address.
        if (!v4 && o[4] == 0xfe && (o[5] & 0xc0) == 0x80) o[6] = o[7] = 0;
        count++;
    }
    free(f); return count;
}

// The toolkit keeps three pictures of the whole window for fast animation, 16 MB each on a Retina screen. Two are enough here.
static void bt_lean(NSView *v) {
    if ([v.layer isKindOfClass:CAMetalLayer.class] && ((CAMetalLayer *)v.layer).maximumDrawableCount > 2) ((CAMetalLayer *)v.layer).maximumDrawableCount = 2;
    for (NSView *in in v.subviews) bt_lean(in);
}

// 0 while no window of this program can be seen: hidden, minimised or fully covered.
int32_t bt_seen(void) {
    @autoreleasepool {
        if (NSApp == nil) return 1;
        for (NSWindow *w in NSApp.windows) if (w.isVisible && (w.occlusionState & NSWindowOcclusionStateVisible)) { bt_lean(w.contentView); return 1; }
        return 0;
    }
}

// Programs with a window or a menu bar icon. These can be asked to quit.
int64_t bt_apps(uint64_t *out, size_t cap) {
    @autoreleasepool {
        size_t n = 0;
        for (NSRunningApplication *a in NSWorkspace.sharedWorkspace.runningApplications)
            if (!a.terminated && a.processIdentifier > 1 && a.activationPolicy != NSApplicationActivationPolicyProhibited && n < cap) out[n++] = (uint64_t)a.processIdentifier;
        return (int64_t)n;
    }
}

// The same as Quit in its own menu. It may ask to save, or say no.
int32_t bt_quit(uint32_t pid) {
    @autoreleasepool {
        if (pid <= 1 || pid == (uint32_t)getpid()) return 0;
        NSRunningApplication *a = [NSRunningApplication runningApplicationWithProcessIdentifier:(pid_t)pid];
        return a && [a terminate] ? 1 : 0;
    }
}

// 1 ended, 0 refused, -1 the process that started at `born` is already gone.
int32_t bt_kill(uint32_t pid, uint64_t born) {
    if (pid <= 1 || pid == (uint32_t)getpid() || born == 0 || bt_started(pid) != born) return -1;
    if (kill((pid_t)pid, SIGKILL) == 0) return 1;
    return errno == ESRCH ? -1 : 0;
}

uint64_t bt_home(uint8_t *out, size_t cap) { @autoreleasepool { return put(NSHomeDirectory(), out, cap); } }
uint64_t bt_temp(uint8_t *out, size_t cap) { @autoreleasepool { return put([NSTemporaryDirectory() stringByStandardizingPath], out, cap); } }

// 0 nothing there, 1 something, 2 a folder itself and not a link to one.
int32_t bt_exists(const uint8_t *p, size_t n) { char c[PATH_MAX]; struct stat s; return cpath(p, n, c) && lstat(c, &s) == 0 ? (S_ISDIR(s.st_mode) ? 2 : 1) : 0; }

#include "wipe.h"

// Folder listing: names and sizes only. No file is ever opened.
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
        *twin = *kind == 0 && s.st_nlink > 1 ? (uint64_t)s.st_ino ^ ((uint64_t)(uint32_t)s.st_dev << 40) : 0;
        *id = (uint64_t)s.st_ino; *stamp = bt_stamp(&s); *age = s.st_uid == getuid() && (S_ISREG(s.st_mode) || S_ISDIR(s.st_mode)) ? bt_age(&s) : 0;
        return n;
    }
    return 0;
}

// The label of one launch agent. `flags`: 1 it starts at sign in, 2 its file says switched off,
// 4 it runs on a schedule, 8 it runs when a file or another program changes, 16 it is not for the desktop session.
uint64_t bt_agent(const uint8_t *p, size_t n, uint8_t *out, size_t cap, uint32_t *flags) {
    @autoreleasepool {
        char c[PATH_MAX]; *flags = 0; if (!cpath(p, n, c)) return 0;
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfURL:[NSURL fileURLWithPath:@(c)] error:NULL];
        id label = d[@"Label"], run = d[@"RunAtLoad"], keep = d[@"KeepAlive"], off = d[@"Disabled"], every = d[@"StartInterval"], at = d[@"StartCalendarInterval"];
        if (![label isKindOfClass:NSString.class]) return 0;
        // Kept alive only while a file or another program is there: that is waiting for a change, not a start at sign in.
        BOOL rules = [keep isKindOfClass:NSDictionary.class], waits = rules && (keep[@"PathState"] || keep[@"OtherJobEnabled"]) && !keep[@"SuccessfulExit"] && !keep[@"Crashed"];
        BOOL starts = ([run isKindOfClass:NSNumber.class] && [run boolValue]) || (rules && !waits) || ([keep isKindOfClass:NSNumber.class] && [keep boolValue]);
        id kind = d[@"LimitLoadToSessionType"]; BOOL desk = !kind || ([kind isKindOfClass:NSString.class] && [kind isEqual:@"Aqua"]) || ([kind isKindOfClass:NSArray.class] && [kind containsObject:@"Aqua"]);
        *flags = (desk ? 0u : 16u) | (starts ? 1u : 0u) | (every || at ? 4u : 0u) | (waits || d[@"WatchPaths"] || d[@"QueueDirectories"] ? 8u : 0u) | ([off isKindOfClass:NSNumber.class] && [off boolValue] ? 2u : 0u);
        return put(label, out, cap);
    }
}

// What a launch agent runs: its arguments in one line, or its program alone.
uint64_t bt_agent_runs(const uint8_t *p, size_t n, uint8_t *out, size_t cap) {
    @autoreleasepool {
        char c[PATH_MAX]; if (!cpath(p, n, c)) return 0;
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfURL:[NSURL fileURLWithPath:@(c)] error:NULL];
        id args = d[@"ProgramArguments"], one = d[@"Program"]; NSMutableArray<NSString *> *words = [NSMutableArray array];
        if ([args isKindOfClass:NSArray.class]) for (id a in args) if ([a isKindOfClass:NSString.class]) [words addObject:a];
        // `Program` is what really starts; the first argument is then only a name.
        if ([one isKindOfClass:NSString.class]) { if (words.count) words[0] = one; else [words addObject:one]; }
        NSString *s = [words componentsJoinedByString:@" "]; if (s.length > 600) s = [s substringToIndex:600];
        return s.length ? put(s, out, cap) : 0;
    }
}

// The program file an agent starts, if its file gives the full address.
uint64_t bt_agent_program(const uint8_t *p, size_t n, uint8_t *out, size_t cap) {
    @autoreleasepool {
        char c[PATH_MAX]; if (!cpath(p, n, c)) return 0;
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfURL:[NSURL fileURLWithPath:@(c)] error:NULL];
        id args = d[@"ProgramArguments"], one = d[@"Program"];
        if (!one && [args isKindOfClass:NSArray.class] && [args count]) one = args[0];
        return [one isKindOfClass:NSString.class] && [one hasPrefix:@"/"] ? put(one, out, cap) : 0;
    }
}

static BOOL meets(SecStaticCodeRef code, CFStringRef rule) {
    SecRequirementRef r = NULL; if (SecRequirementCreateWithString(rule, kSecCSDefaultFlags, &r) != errSecSuccess) return NO;
    OSStatus rc = SecStaticCodeCheckValidity(code, kSecCSDoNotValidateResources | kSecCSNoNetworkAccess, r); CFRelease(r); return rc == errSecSuccess;
}

// 1: signed by the name in `out`. 2: not signed. 3: changed after signing. 4: signed, but not by anyone Apple vouches for. 5: signed without a name. 0: unknown.
// Only the program itself is checked, not the pictures and texts beside it.
int32_t bt_signer(const uint8_t *p, size_t n, uint8_t *out, size_t cap, uint64_t *len) {
    @autoreleasepool {
        char c[PATH_MAX]; struct stat s; struct statfs f; *len = 0;
        if (!cpath(p, n, c) || stat(c, &s) != 0 || !S_ISREG(s.st_mode) || statfs(c, &f) != 0 || !(f.f_flags & MNT_LOCAL)) return 0;
        SecStaticCodeRef code = NULL; if (SecStaticCodeCreateWithPath((__bridge CFURLRef)[NSURL fileURLWithPath:@(c)], kSecCSDefaultFlags, &code) != errSecSuccess) return 0;
        OSStatus rc = SecStaticCodeCheckValidity(code, kSecCSDoNotValidateResources | kSecCSNoNetworkAccess, NULL); int32_t say = 0;
        if (rc == errSecCSUnsigned) say = 2;
        else if (rc == errSecCSSignatureFailed) say = 3;
        else if (rc == errSecSuccess) {
            CFDictionaryRef raw = NULL;
            if (SecCodeCopySigningInformation(code, kSecCSSigningInformation, &raw) == errSecSuccess && raw) {
                NSDictionary *d = CFBridgingRelease(raw); NSArray *certs = d[(__bridge NSString *)kSecCodeInfoCertificates]; NSString *who = nil;
                if (meets(code, CFSTR("anchor apple"))) who = @"Apple";
                else if (certs.count == 0) say = 5;
                else if (!meets(code, CFSTR("anchor apple generic"))) say = 4;
                else who = CFBridgingRelease(SecCertificateCopySubjectSummary((__bridge SecCertificateRef)certs[0]));
                // "Developer ID Application: Some Company (ABCDE12345)"
                NSRange colon = who ? [who rangeOfString:@": "] : NSMakeRange(NSNotFound, 0); if (colon.location != NSNotFound) who = [who substringFromIndex:NSMaxRange(colon)];
                if (who) { *len = put(who, out, cap); say = *len ? 1 : 5; }
            }
        }
        CFRelease(code); return say;
    }
}

// Runs /bin/launchctl directly, never through a shell. Returns its exit code, or -1.
static int launchctl(const char *verb, const char *what, uint8_t *out, size_t cap, size_t *got) {
    int fd[2]; if (pipe(fd) != 0) return -1;
    posix_spawn_file_actions_t f; posix_spawn_file_actions_init(&f);
    posix_spawn_file_actions_adddup2(&f, fd[1], 1); posix_spawn_file_actions_addclose(&f, fd[0]); posix_spawn_file_actions_addclose(&f, fd[1]);
    posix_spawn_file_actions_addopen(&f, 2, "/dev/null", O_WRONLY, 0);
    char *argv[] = { "launchctl", (char *)verb, (char *)what, NULL }, *env[] = { NULL }; pid_t pid;
    int rc = posix_spawn(&pid, "/bin/launchctl", &f, NULL, argv, env);
    posix_spawn_file_actions_destroy(&f); close(fd[1]);
    size_t n = 0; char spill[512];
    if (rc == 0) for (;;) {
        ssize_t r = n < cap ? read(fd[0], out + n, cap - n) : read(fd[0], spill, sizeof spill);
        if (r < 0 && errno == EINTR) continue;
        if (r <= 0) break;
        if (n < cap) n += (size_t)r;
    }
    close(fd[0]); if (rc != 0) return -1;
    int st = 0; while (waitpid(pid, &st, 0) < 0) if (errno != EINTR) return -1;
    if (got) *got = n;
    return WIFEXITED(st) ? WEXITSTATUS(st) : -1;
}

// What launchctl says about switched off agents of this user. -1 if it would not say.
int64_t bt_disabled(uint8_t *out, size_t cap) {
    char what[64]; size_t n = 0; snprintf(what, sizeof what, "gui/%u", getuid());
    return launchctl("print-disabled", what, out, cap, &n) == 0 ? (int64_t)n : -1;
}

int32_t bt_switch(const uint8_t *label, size_t n, int32_t on) {
    char l[PATH_MAX], what[PATH_MAX + 32]; if (!cpath(label, n, l) || strchr(l, '/')) return 0;
    snprintf(what, sizeof what, "gui/%u/%s", getuid(), l);
    return launchctl(on ? "enable" : "disable", what, NULL, 0, NULL) == 0;
}

// Processes that use a microphone at this moment. -1 before macOS 14.2, which cannot say.
int64_t bt_mic(uint64_t *out, size_t cap) {
    if (@available(macOS 14.2, *)) {
        AudioObjectPropertyAddress a = { kAudioHardwarePropertyProcessObjectList, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
        UInt32 size = 0; if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &a, 0, NULL, &size) != noErr) return -1;
        if (size == 0) return 0;
        AudioObjectID *o = malloc(size); if (!o) return -1;
        if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, 0, NULL, &size, o) != noErr) { free(o); return -1; }
        size_t n = 0;
        for (UInt32 i = 0; i < size / sizeof *o && n < cap; i++) {
            UInt32 on = 0, s = sizeof on; pid_t pid = 0; a.mSelector = kAudioProcessPropertyIsRunningInput;
            if (AudioObjectGetPropertyData(o[i], &a, 0, NULL, &s, &on) != noErr || !on) continue;
            s = sizeof pid; a.mSelector = kAudioProcessPropertyPID;
            if (AudioObjectGetPropertyData(o[i], &a, 0, NULL, &s, &pid) == noErr && pid > 0) out[n++] = (uint64_t)pid;
        }
        free(o); return (int64_t)n;
    }
    return -1;
}

// What lies directly under `root` and has something in it that any program of yours has open or loaded, each ended by a zero. -1 if that cannot be told.
int64_t bt_held(const uint8_t *root, size_t rn, uint8_t *out, size_t cap) {
    int n = proc_listpids(PROC_UID_ONLY, getuid(), NULL, 0); if (n <= 0) return -1;
    n += 256 * (int)sizeof(pid_t); pid_t *p = malloc((size_t)n); if (!p) return -1;
    n = proc_listpids(PROC_UID_ONLY, getuid(), p, n); size_t at = 0; int ok = n > 0;
    // 22 goes from mapped file to mapped file, the documented way through all memory, which takes seconds on an Intel Mac.
    struct proc_regionwithpathinfo g; int files = proc_pidinfo(getpid(), 22, 0, &g, sizeof g) == (int)sizeof g && g.prp_vip.vip_path[0] ? 22 : PROC_PIDREGIONPATHINFO;
    for (int i = 0; ok && i < n / (int)sizeof *p; i++) {
        if (p[i] <= 0) continue;
        struct proc_vnodepathinfo v; if (proc_pidinfo(p[i], PROC_PIDVNODEPATHINFO, 0, &v, sizeof v) == (int)sizeof v) ok = bt_note(v.pvi_cdir.vip_path, root, rn, out, cap, &at);
        // A loaded library or mapped file is in use although nobody holds it open.
        uint64_t from = 0;
        while (ok && proc_pidinfo(p[i], files, from, &g, sizeof g) == (int)sizeof g) {
            if (g.prp_vip.vip_path[0]) ok = bt_note(g.prp_vip.vip_path, root, rn, out, cap, &at);
            uint64_t next = g.prp_prinfo.pri_address + g.prp_prinfo.pri_size; if (next <= from) break;
            from = next;
        }
        int m = proc_pidinfo(p[i], PROC_PIDLISTFDS, 0, NULL, 0); if (m <= 0) continue;
        m += 32 * (int)sizeof(struct proc_fdinfo); struct proc_fdinfo *f = malloc((size_t)m); if (!f) { ok = 0; break; }
        m = proc_pidinfo(p[i], PROC_PIDLISTFDS, 0, f, m);
        for (int k = 0; ok && k < m / (int)sizeof *f; k++) {
            struct vnode_fdinfowithpath w; if (f[k].proc_fdtype != PROX_FDTYPE_VNODE) continue;
            if (proc_pidfdinfo(p[i], f[k].proc_fd, PROC_PIDFDVNODEPATHINFO, &w, sizeof w) == (int)sizeof w) ok = bt_note(w.pvip.vip_path, root, rn, out, cap, &at);
        }
        free(f);
    }
    free(p); return ok ? (int64_t)at : -1;
}

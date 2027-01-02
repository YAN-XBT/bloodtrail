// A made-up Mac, so the tests and the text report also run on a Windows PC. Never part of a Mac build.
#include <stdint.h>
#include <string.h>
typedef uint64_t u; typedef uint8_t b;
static struct { u pid, parent, user, mem, ok; const char *path; } P[] = {
  {1,0,0,0,0,"/sbin/launchd"}, {300,1,501,90000000,1,"/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder"},
  {400,1,501,700000000,1,"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"},
  {401,400,501,400000000,1,"/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper"},
  {500,1,501,300000000,1,"/System/Applications/Notes.app/Contents/MacOS/Notes"}, {600,1,501,60000000,1,"/Applications/BloodTrail.app/Contents/MacOS/BloodTrail"} };
enum { N = sizeof P / sizeof *P }; static u clock_ = 1000000000; static int at;
static u put(const char *s, b *o, size_t c) { size_t n = strlen(s); if (n > c) return 0; memcpy(o, s, n); return n; }
u bt_now(void) { return clock_ += 10000000; } uint32_t bt_own_pid(void) { return 600; }
int32_t bt_memory(u *t, u *s) { *t = 17179869184ull; *s = 9000000000ull; return 1; }
int32_t bt_cpu(u *i, u *k, u *s) { *i = clock_ * 6; *k = clock_ * 7; *s = clock_; return 1; }
int32_t bt_disk(u *a, u *t) { *a = 200000000000ull; *t = 500000000000ull; return 1; }
int64_t bt_procs(u *o, size_t c) { for (int i = 0; i < N && (size_t)(i + 1) * 9 <= c; i++, o += 9) { memset(o, 0, 72); o[0] = P[i].pid; o[1] = P[i].parent; o[2] = P[i].user; o[3] = P[i].pid; o[4] = clock_ / 10; o[5] = P[i].mem; o[6] = P[i].ok; memcpy(o + 7, "short", 5); } return N; }
u bt_path(uint32_t p, b *o, size_t c) { for (int i = 0; i < N; i++) if (P[i].pid == p) return put(P[i].path, o, c); return 0; }
u bt_started(uint32_t p) { for (int i = 0; i < N; i++) if (P[i].pid == p) return p; return 0; }
int64_t bt_tcp(uint32_t p, b *o, size_t c) { (void)c; if (p != 401) return 0; memset(o, 0, 40); o[0] = 4; o[2] = 1; o[3] = 187; o[4] = 192; o[6] = 2; o[7] = 10; o[20] = 4; o[24] = 127; return 2; }
int64_t bt_apps(u *o, size_t c) { (void)c; o[0] = 400; o[1] = 500; return 2; }
int32_t bt_quit(uint32_t p) { (void)p; return 0; } int32_t bt_kill(uint32_t p, u t) { (void)p; (void)t; return 0; }
u bt_home(b *o, size_t c) { return put("/Users/test", o, c); } u bt_temp(b *o, size_t c) { return put("/tmp/test", o, c); }
int32_t bt_exists(const b *p, size_t n) { return n == 9 && !memcmp(p, "/tmp/test", 9) ? 2 : 0; }
u bt_dir_open(const b *p, size_t n) { at = 0; return bt_exists(p, n); } void bt_dir_close(u d) { (void)d; }
u bt_dir_next(u d, b *o, size_t c, u *s, uint32_t *k, u *w, u *i, u *m, u *g) { (void)d; if (at++ > 2) return 0; *s = 4096; *k = 0; *w = 0; *i = 7; *m = 0; *g = 0; return put("file", o, c); }
u bt_agent(const b *p, size_t n, b *o, size_t c, uint32_t *f) { (void)p; (void)n; (void)o; (void)c; *f = 0; return 0; }
u bt_agent_runs(const b *p, size_t n, b *o, size_t c) { (void)p; (void)n; (void)o; (void)c; return 0; }
u bt_agent_program(const b *p, size_t n, b *o, size_t c) { (void)p; (void)n; (void)o; (void)c; return 0; } int32_t bt_signer(const b *p, size_t n, b *o, size_t c, u *l) { (void)p; (void)n; *l = put("Some Company (ABCDE12345)", o, c); return 1; }
int64_t bt_disabled(b *o, size_t c) { (void)o; (void)c; return 0; } int32_t bt_switch(const b *l, size_t n, int32_t v) { (void)l; (void)n; (void)v; return 0; }
int32_t bt_seen(void) { return 1; }
u bt_real(const b *p, size_t n, b *o, size_t c) { (void)p; (void)n; (void)o; (void)c; return 0; }
int32_t bt_wipe(const b *r, size_t m, const b *p, size_t n, u i, u m2, u a, int32_t y, u *q) { (void)r; (void)m; (void)p; (void)n; (void)i; (void)m2; (void)a; (void)y; *q = 0; return 0; }
int32_t bt_unfold(const b *r, size_t m, const b *p, size_t n, int32_t y) { (void)y; (void)r; (void)m; (void)p; (void)n; return 0; }
int64_t bt_held(const b *r, size_t m, b *o, size_t c) { (void)r; (void)m; (void)o; (void)c; return -1; }
int64_t bt_mic(u *o, size_t c) { (void)c; o[0] = 401; return 1; }

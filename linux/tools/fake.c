// A made-up Linux, so the tests and the text report also run on a Windows or Mac PC. Never part of a Linux build.
#include <stdint.h>
#include <string.h>
typedef uint64_t u; typedef uint8_t b;
static struct { u pid, parent, user, mem, ok; const char *path; } P[] = {
  {1,0,0,0,0,"/usr/lib/systemd/systemd"}, {300,1,1000,90000000,1,"/usr/bin/firefox"},
  {400,1,1000,700000000,1,"/usr/bin/BraveBrowser/brave"},
  {401,400,1000,400000000,1,"/usr/lib/brave/brave"},
  {500,1,1000,300000000,1,"/usr/bin/code"}, {600,1,1000,60000000,1,"/opt/BloodTrail/bloodtrail"} };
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
u bt_home(b *o, size_t c) { return put("/home/test", o, c); } u bt_temp(b *o, size_t c) { return put("/tmp/test", o, c); }
int32_t bt_exists(const b *p, size_t n) { return n == 9 && !memcmp(p, "/tmp/test", 9); }
u bt_dir_open(const b *p, size_t n) { at = 0; return bt_exists(p, n); } void bt_dir_close(u d) { (void)d; }
u bt_dir_next(u d, b *o, size_t c, u *s, uint32_t *k) { (void)d; if (at++ > 2) return 0; *s = 4096; *k = 0; return put("file", o, c); }
u bt_agent(const b *p, size_t n, b *o, size_t c, uint32_t *f) { (void)p; (void)n; (void)o; (void)c; *f = 0; return 0; }
int64_t bt_disabled(b *o, size_t c) { (void)o; (void)c; return 0; } int32_t bt_switch(const b *l, size_t n, int32_t v) { (void)l; (void)n; (void)v; return 0; }
int64_t bt_mic(u *o, size_t c) { (void)c; o[0] = 401; return 1; }

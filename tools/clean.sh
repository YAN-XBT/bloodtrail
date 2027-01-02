#!/bin/bash
# Cleans a made-up home full of traps and checks that nothing else is gone.  Usage: bash tools/clean.sh PATH-TO-TRYCLEAN
# Everything is inside a new folder named bt-fake-..., and the program under test drops all other places. Only for GitHub's machines.
[ "$CI" = true ] || { echo "Only for GitHub's machines."; exit 1; }
B=$(cd "$(dirname "$1")" && pwd)/$(basename "$1"); me=$(cd "$(dirname "$0")" && pwd)/clean.sh; mac=; [ "$(uname)" = Darwin ] && mac=1
if [ -z "$BT_IN" ]; then
  X=$(mktemp -d "$HOME/bt-fake-XXXXXX"); X=$(cd "$X" && pwd -P); T="$X/tmp"; [ $mac ] && T="$X/var/folders/ab/cd/T"; mkdir -p "$T/.bt-fake"
  # The program's clock runs 30 days ahead, so what is made now is old to it. Nothing else can make a file look untouched.
  if [ $mac ]; then
    cat > "$X/clock.c" <<'C'
#include <time.h>
#include <sys/time.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
static time_t later(time_t *t) { struct timeval v; gettimeofday(&v, 0); time_t r = v.tv_sec + 2592000; if (t) *t = r; return r; }
static size_t conf(int n, char *b, size_t c) { const char *t = getenv("TMPDIR"); if (n == _CS_DARWIN_USER_TEMP_DIR && t) { if (b) strlcpy(b, t, c); return strlen(t) + 1; } return confstr(n, b, c); }
__attribute__((used, section("__DATA,__interpose"))) static struct { void *a, *b; } swap[] = { { (void *)later, (void *)time }, { (void *)conf, (void *)confstr } };
C
    clang -dynamiclib -o "$X/clock.so" "$X/clock.c" || exit 1; BT_IN="$X" bash "$me" "$B"; r=$?
  else
    printf '#include <time.h>\ntime_t time(time_t *t) { struct timespec s; clock_gettime(CLOCK_REALTIME, &s); time_t r = s.tv_sec + 2592000; if (t) *t = r; return r; }\n' > "$X/clock.c"
    cc -shared -fPIC -o "$X/clock.so" "$X/clock.c" || exit 1
    # The made-up temp folder takes the place of /tmp for this script alone.
    sudo unshare -m bash -c "mount --bind '$T' /tmp && exec sudo -u '$(id -un)' CI=true BT_IN='$X' bash '$me' '$B'"; r=$?
  fi
  case "$X" in */bt-fake-*) rm -rf "${X:?}";; esac
  exit $r
fi
X=$BT_IN; H="$X/home"; T=/tmp; [ $mac ] && T="$X/var/folders/ab/cd/T"; C="$H/.cache"; S="$H/.config"; bad=0
G="$C/google-chrome"; GS="$S/google-chrome"; V="$C/vivaldi"; Z="$C/zen"; D="$S/discord"
if [ $mac ]; then C="$H/Library/Caches"; S="$H/Library/Application Support"; G="$C/Google/Chrome"; GS="$S/Google/Chrome"; V="$C/Vivaldi"; Z="$C/zen/Profiles"; D="$S/discord"; fi
go=(); stay=(); f() { mkdir -p "$(dirname "$1")"; head -c 9000 /dev/zero > "$1"; }; g() { f "$1"; go+=("$1"); }; s() { f "$1"; stay+=("$1"); }
new() { if [ $mac ]; then touch -t "$(date -v+${2}d +%Y%m%d%H%M)" "$1"; else touch -d "+$2 days" "$1"; fi; }
W="$H/Documents"; s "$W/thesis.docx"; s "$W/photos/cat.jpg"; s "$W/keep.bin"; s "$W/trap/x.txt"
g "$T/old.tmp"; g "$T/oldset/a.txt"; g "$T/oldset/in/b.txt"; g "$T/Old ю set.txt"; U="$T"; [ $mac ] || U="$X/tmp"; ln "$W/keep.bin" "$U/hard.tmp" || bad=1; go+=("$T/hard.tmp")
s "$T/new.tmp"; new "$T/new.tmp" 25; s "$T/read.txt"; if [ $mac ]; then touch -a -t "$(date -v+25d +%Y%m%d%H%M)" "$T/read.txt"; else touch -a -d "+25 days" "$T/read.txt"; fi; s "$T/mixed/old.txt"; s "$T/mixed/new.txt"; new "$T/mixed/new.txt" 29; s "$T/withlink/old.txt"; ln -s "$W" "$T/withlink/docs"; ln -s "$W" "$T/doclink"
s "$T/open/held.txt"; s "$T/open/other.txt"; s "$T/cwd/other.txt"; s "$T/purse/wallet.dat"; s "$T/purse/old.txt"; s "$T/.hidden/old.txt"; s "$T/changed.tmp"; f "$T/turned/x.txt"; mkdir -p "$T/pipe"; mkfifo "$T/pipe/p"; s "$T/pipe/old.txt"
[ $mac ] && s "$T/com.apple.thing/old.txt" || s "$T/systemd-private-x/old.txt"
# A folder goes whole or stays whole, whatever keeps one part of it.
s "$T/twins/one"; ln "$T/twins/one" "$T/twins/two" || bad=1; stay+=("$T/twins/two"); s "$T/twins/other"
s "$T/grew/old1"; s "$T/grew/old2"; mkdir -p "$T/grew/empty"; s "$T/ro/top"; s "$T/ro/sub/y"; chmod 555 "$T/ro/sub"; mkdir -p "$T/hollow/a" "$T/hollow/b"; g "$T/whole/a"; mkdir -p "$T/whole/empty"
s "$T/lib/data"; s "$T/locked/x"; s "$T/locked/y"; if [ $mac ]; then chflags uchg "$T/locked/y"; s "$T/acl/x"; s "$T/acl/y"; chmod +a "everyone deny delete" "$T/acl/y"; else sudo chattr +i "$T/locked/y" || bad=1; fi
mkdir -p "$X/bin"; printf 'int x;\n' > "$X/l.c"; cc -shared -fPIC -o "$T/lib/l.so" "$X/l.c"; stay+=("$T/lib/l.so")
printf '#include <dlfcn.h>\n#include <unistd.h>\nint main(int n, char **a) { if (!dlopen(a[1], RTLD_NOW)) return 1; sleep(90); }\n' > "$X/load.c"; cc -o "$X/bin/load" "$X/load.c" $([ $mac ] || echo -ldl); "$X/bin/load" "$T/lib/l.so" & o=$!
if [ ! $mac ]; then f "$T/roots.txt"; sudo chown root "$T/roots.txt"; stay+=("$T/roots.txt"); fi
g "$G/Default/Cache/Cache_Data/f_01"; g "$G/Default/Code Cache/js/x_0"; g "$GS/Default/GPUCache/data_1"; g "$GS/ShaderCache/data_0"; ln -s "$W" "$G/Default/Cache/deeper"
s "$GS/Default/Cookies"; s "$GS/Default/History"; s "$GS/Default/Login Data"; s "$GS/Local State"; s "$G/Profile 1/Cache/Cookies"; s "$G/Profile 1/Cache/f_02"; mkdir -p "$G/Profile 2"; ln -s "$W" "$G/Profile 2/Cache"
s "$V/Default/Cache/f_03"; g "$Z/ab.default/cache2/entries/AA"; s "$Z/ab.default/cookies.sqlite"; g "$D/Cache/Cache_Data/f_04"; s "$D/Local Storage/token"; s "$H/.npm/_cacache/index"; s "$C/pip/x"
# What the person marked: a whole cache, one cache file, and something deep in an old temp folder.
s "$G/Guest Profile/Cache/f_05"; s "$G/Guest Profile/Cache/in/f_06"; s "$GS/Default/GPUCache/mine"; s "$T/mine/deep/x"; s "$T/mine/other"
K="$S/bloodtrail/keep.txt"; [ $mac ] && K="$S/BloodTrail/keep.txt"
# A cache file that is open, one that changes after the look, one that gets odd company, and a folder that is a link one level higher.
s "$D/Code Cache/js/held"; s "$D/Code Cache/js/beside"; g "$D/Code Cache/wasm/free"; s "$D/GPUCache/changed"; g "$D/GPUCache/same"; s "$Z/cd.default/cache2/entries/BB"; s "$W/linked/Cache/work"; ln -s "$W/linked" "$S/discordcanary"
if [ ! $mac ]; then g "$H/snap/chromium/12/.config/chromium/Default/GPUCache/data"; ln -s 12 "$H/snap/chromium/current"; fi
mkdir -p "$X/bin"; cp "$(command -v python3 | xargs realpath 2>/dev/null || command -v python3)" "$X/bin/none" 2>/dev/null
printf '#include <unistd.h>\nint main(void) { sleep(90); }\n' > "$X/v.c"; cc -o "$X/bin/vivaldi" "$X/v.c"; "$X/bin/vivaldi" & v=$!; sleep 90 9< "$T/open/held.txt" & h=$!; sleep 90 9< "$D/Code Cache/js/held" & h2=$!; (cd "$T/cwd" && exec sleep 90) & w=$!; sleep 1
all() { (cd / && { find "$H" ! -type d; find "$T/" ! -type d | sed 's#//#/#'; } | sort); }
run() { if [ $mac ]; then CFFIXED_USER_HOME="$H" HOME="$H" TMPDIR="$1/" DYLD_INSERT_LIBRARIES="$X/clock.so" "$B" "$2"; else env -u XDG_CACHE_HOME -u XDG_CONFIG_HOME -u XDG_DATA_HOME HOME="$H" TMPDIR="$1" LD_PRELOAD="$X/clock.so" "$B" "$2"; fi; }
ok() { if [ "$2" = "$3" ]; then echo "  ok   $1"; else echo "  BAD  $1: got '$2', wanted '$3'"; bad=1; fi; }
run "$W" look > "$X/docs"; ok "a temp setting that points at documents is refused" "$(grep -c 'Temp.*unusual place' "$X/docs"),$(grep -c 'would.*Temp files' "$X/docs")" 1,0
# A list of marks that is there but cannot be read: nothing may be cleaned.
mkdir -p "$K"; run "$T" look > "$X/blind"; ok "marks that cannot be read stop all cleaning" "$(grep -c '^would' "$X/blind"),$(grep -c 'Cannot read what you chose' "$X/blind" | sed 's/[1-9].*/some/')" 0,some; rmdir "$K"
printf '# words\n%s\n%s\n%s\n' "$G/Guest Profile/Cache" "$GS/Default/GPUCache/mine" "$([ $mac ] && cd "$T" && pwd -P || echo "$T")/mine/deep/x" > "$K"
all > "$X/a"; run "$T" "$X/go" > "$X/said" & p=$!; for i in $(seq 100); do grep -q '^ready' "$X/said" && break; sleep 0.2; done; all > "$X/b"
ok "looking deletes nothing" "$(diff "$X/a" "$X/b")" ""; ok "a program that is open keeps its cache" "$(grep -c 'note.*Vivaldi.*open' "$X/said")" 1; ok "a cache behind a linked folder is refused" "$(grep -c 'note.*Discord Canary: an unusual place' "$X/said")" 1
# Between the look and the yes: one file is written to, one folder becomes a link, one file is new.
echo x >> "$T/changed.tmp"; new "$T/changed.tmp" 30; rm -r "$T/turned"; ln -s "$W/trap" "$T/turned"; s "$G/Default/Cache/Cache_Data/f_new"
s "$T/grew/NEW"; new "$T/grew/NEW" 30; f "$T/hollow/b/NEW"; new "$T/hollow/b/NEW" 30; stay+=("$T/hollow/b/NEW")
echo x >> "$D/GPUCache/changed"; s "$Z/cd.default/cache2/entries/Cookies"
all > "$X/b"; mkdir "$X/go"; wait $p; all > "$X/c"
comm -23 "$X/b" "$X/c" > "$X/gone"; printf '%s\n' "${go[@]}" | sort > "$X/want"; ok "exactly the expected files are gone ($(wc -l < "$X/gone" | tr -d ' ') of $(wc -l < "$X/b" | tr -d ' '))" "$(diff "$X/gone" "$X/want")" ""
lost=; for q in "${stay[@]}"; do [ -e "$q" ] || lost="$lost $q"; done; ok "every trap is still there (${#stay[@]})" "$lost" ""
grep '^would' "$X/said" | cut -f3 | sort > "$X/would"; ok "the list shown is the list deleted" "$(comm -23 "$X/gone" "$X/would")" ""
ok "an emptied old folder is removed" "$(ls -d "$T/oldset" "$T/whole" 2>/dev/null)" ""; ok "empty folders of one that stays, stay" "$(ls -d "$T/grew/empty" "$T/hollow/a" | wc -l | tr -d ' ')" 2; ok "the library was loaded all along" "$(kill -0 $o && echo yes)" yes; ok "cache folders themselves stay" "$(ls -d "$G/Default/Cache/Cache_Data")" "$G/Default/Cache/Cache_Data"
grep -E '^(done|note)' "$X/said"; kill $v $h $h2 $w $o
if [ $mac ]; then chflags nouchg "$T/locked/y"; chmod -N "$T/acl/y"; else sudo chattr -i "$T/locked/y"; fi; chmod 755 "$T/ro/sub"
echo "a look at $(ps -e | wc -l | tr -d ' ') processes:"; time run "$T" look > /dev/null; time run "$T" look > /dev/null; exit $bad

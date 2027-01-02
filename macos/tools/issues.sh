#!/bin/bash
# Repeats the reports from GitHub in a made-up home folder, never your own.  Usage: bash macos/tools/issues.sh
cd "$(dirname "$0")/../.."; B=$PWD/out/macos/dist/bt; [ -x "$B" ] || { echo "Build first: bash macos/build.sh release"; exit 1; }
H=$(cd "$(mktemp -d)" && pwd -P); trap 'rm -rf "${H:?}"' EXIT; C="$H/Library/Caches"; S="$H/Library/Application Support"; A="$H/Library/LaunchAgents"; bad=0
f() { mkdir -p "$1"; dd if=/dev/zero of="$1/file" bs=1024 count=64 2>/dev/null; }
mkdir -p "$C/Homebrew" "$A"; dd if=/dev/zero of="$C/Homebrew/a" bs=1048576 count=20 2>/dev/null; for i in 1 2 3 4; do ln "$C/Homebrew/a" "$C/Homebrew/l$i"; done
f "$C/Google/Chrome/Guest Profile/Cache"; f "$C/zen/Profiles/x.default/cache2"; f "$S/discordptb/Cache"; f "$S/discordcanary/Cache"; f "$C/pnpm"; f "$C/CocoaPods"
f "$H/elsewhere"; ln -s "$H/elsewhere" "$C/Yarn"
agent() { printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>Label</key><string>test.bt.%s</string><key>ProgramArguments</key><array><string>/usr/bin/true</string></array>%s</dict></plist>' "$1" "$2" > "$A/test.bt.$1.plist"; }
agent login '<key>RunAtLoad</key><true/>'; agent every '<key>StartInterval</key><integer>60</integer>'; agent daily '<key>StartCalendarInterval</key><dict><key>Hour</key><integer>3</integer></dict>'
agent watch '<key>WatchPaths</key><array><string>/tmp/none</string></array>'; agent path '<key>KeepAlive</key><dict><key>PathState</key><dict><key>/tmp/none</key><true/></dict></dict>'; agent asked ''
only() { agent "$1" "<key>RunAtLoad</key><true/><key>LimitLoadToSessionType</key>$2"; }; only desk '<string>Aqua</string>'; only door '<string>LoginWindow</string>'; only back '<string>Background</string>'; only both '<array><string>LoginWindow</string><string>Aqua</string></array>'
printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>Label</key><string>test.bt.named</string><key>RunAtLoad</key><true/><key>Program</key><string>/usr/bin/true</string><key>ProgramArguments</key><array><string>name</string><string>--ю</string></array></dict></plist>' > "$A/test.bt.named.plist"
printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>Label</key><string>test.bt.bare</string><key>RunAtLoad</key><true/></dict></plist>' > "$A/test.bt.bare.plist"
CFFIXED_USER_HOME="$H" "$B" --tsv > "$H/out"
ok() { if [ "$2" = "$3" ]; then echo "  ok   $1"; else echo "  BAD  $1: got '$2', wanted '$3'"; bad=1; fi; }
# macOS calls the same place /var and /private/var.
kb() { awk -F'\t' -v p="${1#/private}" '{sub(/^\/private/,"",$7)}$1=="junk"&&$7==p{print $4/1024}' "$H/out"; }
when() { awk -F'\t' -v n="$1" '$1=="start"&&$2==n{print $4","$5}' "$H/out"; }
ok "a file with five names counts once" "$(kb "$C/Homebrew")" "$(du -sk "$C/Homebrew" | cut -f1)"
for p in "$C/Google/Chrome/Guest Profile/Cache" "$C/zen/Profiles/x.default/cache2" "$S/discordptb/Cache" "$S/discordcanary/Cache" "$C/pnpm" "$C/CocoaPods"; do ok "found ${p#"$H/Library/"}" "$(kb "$p")" 64; done
ok "a folder that is a link is left out" "$(kb "$C/Yarn")" ""
runs() { awk -F'\t' -v n="$1" '$1=="start"&&$2==n{sub(/^\/private/,"",$7);print $6"|"$7}' "$H/out"; }
ok "what an agent runs" "$(runs login)" "/usr/bin/true|${A#/private}/test.bt.login.plist"; ok "its program before its name" "$(runs named)" "/usr/bin/true --ю|${A#/private}/test.bt.named.plist"; ok "nothing said, nothing claimed" "$(runs bare)" "|${A#/private}/test.bt.bare.plist"
# Signatures: of macOS, of a company, without a name, none, and broken. Checked on copies.
signed() { awk -F'\t' -v n="$1" '$1=="start"&&$2==n{print $8}' "$H/sig"; }
prog() { printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>Label</key><string>test.bt.%s</string><key>RunAtLoad</key><true/><key>ProgramArguments</key><array><string>%s</string><string>-x</string></array></dict></plist>' "$1" "$2" > "$A/test.bt.$1.plist"; }
printf 'int main(void) { return 0; }\n' > "$H/p.c"; cc -o "$H/plain" "$H/p.c"; codesign --force --sign - "$H/plain" 2>/dev/null; cp "$H/plain" "$H/bare"; codesign --remove-signature "$H/bare"
# One letter inside the signed part, in the name of a library it loads.
LC_ALL=C sed 's/libSystem\.B/libSystem.X/' "$H/plain" > "$H/broken"; chmod +x "$H/broken"; codesign --verify "$H/broken" 2>&1 | head -1
prog plain "$H/plain"; prog nosig "$H/bare"; prog broken "$H/broken"; prog gone "$H/no such program"; prog short "true"
G="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"; [ -f "$G" ] && prog company "$G"
CFFIXED_USER_HOME="$H" "$B" --tsv > "$H/sig"
ok "signed by Apple" "$(signed login)" "true is signed by Apple"; ok "signed without a name" "$(signed plain)" "plain is signed without a name"; ok "not signed" "$(signed nosig)" "bare is not signed"; ok "changed after signing" "$(signed broken)" "broken was changed after it was signed"
ok "a program that is not there" "$(signed gone)" "Who signed it: unknown"; ok "no full address" "$(signed short)" "Who signed it: unknown"
[ -f "$G" ] && ok "signed by a company" "$(signed company)" "Google Chrome is signed by $(codesign -dvv "$G" 2>&1 | sed -n 's/^Authority=Developer ID Application: //p' | head -1)"
ok "agent at sign in" "$(when login)" "on,"; ok "agent every minute" "$(when every)" "on,scheduled"; ok "agent every day" "$(when daily)" "on,scheduled"
ok "agent watching a folder" "$(when watch)" "on,watching"; ok "agent waiting for a path" "$(when path)" "on,watching"; ok "agent that waits to be asked" "$(when asked)" ""
ok "agent for the desktop" "$(when desk)" "on,"; ok "agent for the desktop too" "$(when both)" "on,"; ok "agent for the login screen only" "$(when door)" ""; ok "agent for no desktop" "$(when back)" ""
# A connection to this Mac's own link-local address: the number of the interface is not part of it.
cat > "$H/six.py" <<'P'
import socket, subprocess, sys, time
out = subprocess.run(['ifconfig'], capture_output=True, text=True).stdout
for a in [w.split()[1] for w in out.splitlines() if w.strip().startswith('inet6 fe80') and '%lo0' not in w]:
    try:
        to = socket.getaddrinfo(a, 0, socket.AF_INET6, socket.SOCK_STREAM)[0][4]; l = socket.socket(socket.AF_INET6); l.bind(to); l.listen(); c = socket.create_connection((a, l.getsockname()[1]), 3); s = l.accept()
    except OSError: continue
    print(a.split('%')[0], l.getsockname()[1], flush=True); time.sleep(20); sys.exit()
print('none 0', flush=True)
P
python3 "$H/six.py" > "$H/six" & k=$!; sleep 3; read -r six port < "$H/six"
if [ "$six" = none ]; then echo "  --   no link-local address here to connect to"; else "$B" --tsv > "$H/net"; ok "a link-local address is shown as it is" "$(grep -oiE 'fe80:[0-9a-f:]+' "$H/net" | sort -u | grep -cx "$six"),$(grep -ciE 'fe80:[0-9a-f]+::' "$H/net")" 1,0; fi; kill $k 2>/dev/null
# An app of which only an extension runs, then the app itself as well.
X="$H/Applications/Papers.app/Contents"; mkdir -p "$X/MacOS" "$X/PlugIns/Thumb.appex/Contents/MacOS"; printf '#include <unistd.h>\nint main(void) { sleep(60); }\n' > "$H/s.c"
cc -o "$X/MacOS/Papers" "$H/s.c"; cp "$X/MacOS/Papers" "$X/PlugIns/Thumb.appex/Contents/MacOS/Thumb"
# Started by launchd, or macOS would count it as part of the program this script runs in.
own() { launchctl submit -l "test.bt.$1" -- "$2"; sleep 2; }
papers() { "$B" --tsv | awk -F'\t' '$1=="app"&&/Papers/' ; }
own thumb "$X/PlugIns/Thumb.appex/Contents/MacOS/Thumb"; papers > "$H/one"; own papers "$X/MacOS/Papers"; papers > "$H/two"; launchctl remove test.bt.thumb; launchctl remove test.bt.papers; cat "$H/one" "$H/two"
ok "only its extension runs" "$(grep -c 'Papers (extension)' "$H/one")" 1; ok "the app itself runs too" "$(grep -c . "$H/two"),$(grep -c '(extension)' "$H/two")" 1,0
exit $bad

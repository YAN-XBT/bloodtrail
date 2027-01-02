#!/bin/bash
# Tries everything that changes something, on programs and files made up for it.  Usage: bash linux/tools/try.sh [folder with bt and try]
# Needs an X11 desktop, xterm, pulseaudio and a throwaway machine: it makes a pretend camera and services, so it runs only on GitHub.
[ "$CI" = true ] || { echo "Only for GitHub's machines."; exit 1; }
cd "$(dirname "$0")/../.."; D=$(realpath "${1:-out/linux/dist}"); T="$D/try"; H=$(mktemp -d); bad=0
ok() { if [ "$2" = "$3" ]; then echo "  ok   $1"; else echo "  BAD  $1: got '$2', wanted '$3'"; bad=1; fi; }
alive() { [ -d "/proc/$1" ] && ! grep -q '^State:.Z' "/proc/$1/status" && echo yes || echo no; }
f() { mkdir -p "$1"; dd if=/dev/zero of="$1/file" bs=1024 count=64 2>/dev/null; }
# Started the way a desktop does it, on its own. What this script starts itself counts as part of the same app as the script.
own() { setsid -f "$@" >/dev/null 2>&1; sleep 0.5; pgrep -n -f -- "^$(printf '%s' "$1 $2")"; }
echo "== inside our own app"
sleep 300 & i=$!; sleep 0.5; ok "what BLOOD TRAIL runs inside is never stopped" "$("$T" force $i)" 0,0; ok "and goes on" "$(alive $i)" yes; kill $i
echo "== closing"
x=$(own xterm -e sleep 300); cp /usr/bin/sleep "$H/quiet"; q=$(own "$H/quiet" 300)
cp "$(realpath /usr/bin/python3)" "$H/stubborn"; s=$(own "$H/stubborn" -c 'import signal,time; signal.signal(signal.SIGTERM, signal.SIG_IGN); time.sleep(300)'); sleep 2; ps -o pid,ppid,args -p "$x,$q,$s"
ok "a window is found" "$("$T" windows $x)" 1; ok "a program without one has none" "$("$T" windows $q)" 0
ok "the window is asked" "$("$T" close $x)" 1,0; sleep 1; ok "and closes" "$(alive $x)" no
ok "a quiet program is stopped" "$("$T" force $q)" 1,0; ok "and is gone" "$(alive $q)" no
ok "one that ignores the request too" "$("$T" force $s)" 1,0; sleep 0.3; ok "and is gone" "$(alive $s)" no
echo "== microphone and camera"
pulseaudio --start --exit-idle-time=-1; pactl load-module module-null-source source_name=mic >/dev/null; pactl load-module module-null-sink sink_name=out >/dev/null; sudo mknod -m 666 /dev/video10 c 1 3
m=$(own parecord -d mic /dev/null); o=$(own parecord -d out.monitor /dev/null); cp /usr/bin/sleep "$H/cammy"; c=$(own bash -c "exec '$H/cammy' 300 3</dev/video10"); c=$(pgrep -f "^$H/cammy"); sleep 2
pactl list source-outputs | grep -E '^Source|Source:|process.id'
# Both recorders are one program, so the second is looked at after the first has stopped.
ok "a microphone in use" "$("$T" devices $m)" "IN USE NOW,unknown"; ok "a camera in use" "$("$T" devices $c)" "unknown,IN USE NOW"
ok "and without any connection" "$(sudo unshare -n sudo -u "$(id -un)" "$T" devices $c | cut -d, -f2)" "IN USE NOW"
kill $m; sleep 1; ok "recording the speakers is not a microphone" "$("$T" devices $o)" "unknown,unknown"; kill $o $c
echo "== a program started between two readings shows its work at once"
cp "$(realpath /usr/bin/python3)" "$H/burner"; seen=
for i in 1 2 3 4 5 6; do
  "$D/bt" --tsv > "$H/burn" & r=$!; sleep "0.$((i + 2))"; setsid -f "$H/burner" -c 'import time; e=time.time()+4
while time.time()<e: pass' >/dev/null 2>&1; wait $r; b=$(awk -F'\t' '$1=="app"&&$9~/burner$/{print $4}' "$H/burn"); echo "  cpu ${b:-not listed}"; [ "${b:-0}" -gt 0 ] && seen="$seen+"; pkill -f "^$H/burner"; sleep 0.37
done; ok "all six times" "$seen" "++++++"
echo "== work of 100 readings, $(ls -d /proc/[0-9]* | wc -l) processes"; time "$T" samples "$(printf "%0100d" 0)"
echo "== startup files"
export HOME_WAS=$HOME; X="$H/home"; U="$X/.config/autostart"; mkdir -p "$X" "$H/xdg/autostart"
printf '[Desktop Entry]\nType=Application\nName=For all\nExec=true\n' > "$H/xdg/autostart/all.desktop"; printf '[Desktop Entry]\nName=Plumbing\nNoDisplay=true\n' > "$H/xdg/autostart/hid.desktop"; cp -r "$H/xdg" "$H/xdg.was"
bt() { HOME=$X XDG_CONFIG_HOME= XDG_CACHE_HOME= XDG_DATA_HOME= XDG_CONFIG_DIRS="$H/xdg" "$@"; }; state() { bt "$D/bt" --tsv | awk -F'\t' -v n="$1" '$1=="start"&&$2==n{print $4","$5}'; }
ok "an entry for all users is on" "$(state 'For all')" on,; ok "what it runs and where it is" "$(bt "$D/bt" --tsv | awk -F'\t' '$1=="start"&&$2=="For all"{print $6"|"$7}')" "true|$H/xdg/autostart/all.desktop"; ok "no signature is claimed" "$(bt "$D/bt" --tsv | awk -F'\t' '$1=="start"&&$2=="For all"{print $8}')" "Linux programs carry no signature to check"; ok "a hidden part of the desktop is not listed" "$(state Plumbing)" ""
printf '[Desktop Entry]\nName=Gone\nTryExec=/nonexistent/program\n' > "$H/xdg/autostart/gone.desktop"; ok "an entry whose program is gone is not listed" "$(state Gone)" ""; rm "$H/xdg/autostart/gone.desktop"
ok "it switches off" "$(bt "$T" off all.desktop)" true; ok "and says so" "$(state 'For all')" off,; ok "in a file of yours" "$(sed -n 2p "$U/all.desktop")" Hidden=true
ok "it switches on" "$(bt "$T" on all.desktop)" true; ok "and says so" "$(state 'For all')" on,; ok "the one for all users is untouched" "$(diff -r "$H/xdg" "$H/xdg.was")" ""
printf '[Desktop Entry]\nName=Linked\n' > "$H/real"; ln -s "$H/real" "$U/linked.desktop"; ok "a linked file is left alone" "$(bt "$T" off linked.desktop)" false; ok "no leftovers" "$(ls -A "$U" | tr '\n' ' ')" "all.desktop linked.desktop "
echo "== services"
sudo loginctl enable-linger "$(id -un)"; export XDG_RUNTIME_DIR=/run/user/$(id -u); sleep 2; S=~/.config/systemd/user; mkdir -p "$S"
printf '[Service]\nExecStart=/usr/bin/true\n[Install]\nWantedBy=default.target\n' > "$S/btone.service"; printf '[Timer]\nOnCalendar=daily\n[Install]\nWantedBy=timers.target\n' > "$S/bttwo.timer"; printf '[Service]\nExecStart=/usr/bin/true\n' > "$S/bttwo.service"; systemctl --user daemon-reload
unit() { "$D/bt" --tsv | awk -F'\t' -v n="$1" '$1=="start"&&$2==n{print $4","$5}'; }
ok "a service is off" "$(unit btone)" off,; ok "it switches on" "$("$T" on btone.service)" true; ok "systemd agrees" "$(systemctl --user is-enabled btone.service)" enabled; ok "and so does the list" "$(unit btone)" on,
ok "it switches off" "$("$T" off btone.service)" true; ok "systemd agrees" "$(systemctl --user is-enabled btone.service)" disabled; ok "the file stays" "$(ls "$S/btone.service")" "$S/btone.service"
ok "what the service and the timer start" "$("$D/bt" --tsv | awk -F'\t' '$1=="start"&&$2~/^bt(one|two)$/{print $6}' | sort | tr '\n' ' ')" "/usr/bin/true bttwo.service "; ok "a timer is scheduled, its helper not listed" "$(unit bttwo)" off,scheduled
echo "== folders"
C="$X/.cache"; mkdir -p "$C/pip"; dd if=/dev/zero of="$C/pip/a" bs=1M count=20 2>/dev/null; for i in 1 2 3; do ln "$C/pip/a" "$C/pip/l$i"; done
P=("$C/google-chrome/Default/Cache" "$C/google-chrome/Guest Profile/Code Cache" "$X/.config/google-chrome/Profile 1/GPUCache" "$C/mozilla/firefox/x.default/cache2" "$X/snap/firefox/common/.cache/mozilla/firefox/y/cache2" "$X/.var/app/com.discordapp.Discord/config/discord/Cache" "$X/.config/discordcanary/Cache" "$X/.npm/_cacache" "$X/.local/share/Trash/files")
for p in "${P[@]}"; do f "$p"; done; f "$H/away"; ln -s "$H/away" "$C/yarn"; bt "$D/bt" --tsv | grep ^junk > "$H/junk"
size() { awk -F'\t' -v p="$1" '$7==p{print $4/1024}' "$H/junk"; }
ok "a file with four names counts once" "$(size "$C/pip")" "$(du -sk --apparent-size "$C/pip/a" | cut -f1)"; ok "a folder that is a link is left out" "$(size "$C/yarn")" ""
for p in "${P[@]:0:8}" "$X/.local/share/Trash"; do ok "found ${p#"$X/"}" "$(size "$p")" 64; done
rm -rf "${H:?}"; exit $bad

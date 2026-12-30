#!/bin/bash
# Compares BLOOD TRAIL's numbers with Linux's own tools and prints every mismatch.  Usage: bash linux/tools/verify.sh
cd "$(dirname "$0")/../.."; T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT; B=out/linux/dist/bt; [ -x "$B" ] || { echo "Build first: bash linux/build.sh release"; exit 1; }
free > "$T/free" & ps -eo pid,rss,comm > "$T/ps" & ss -t -n state established > "$T/ss" 2>/dev/null & df -k / > "$T/df" & "$B" --tsv > "$T/bt"; wait
echo "== memory (free vs bt)"
awk -F'\t' '$1=="mem_total"{t=$2}$1=="mem_used"{u=$2}END{printf "  ours %.1f GB total, %.1f GB used\n",t/1073741824,u/1073741824}' "$T/bt"
awk 'NR==2{printf "  free %.1f GB total, %.1f GB used\n",$2/1048576,$3/1048576}' "$T/free"
echo "== processes (ps vs bt, pid sets)"
awk -F'\t' '$1=="proc"{print $2}' "$T/bt" | sort -u > "$T/a"
awk 'NR>1 && $1~/^[0-9]+$/{print $1}' "$T/ps" | sort -u > "$T/b"
echo "  ours $(wc -l < "$T/a"), ps $(wc -l < "$T/b")"; comm -23 "$T/a" "$T/b" | head -3; echo "  (ps-only: $(comm -13 "$T/a" "$T/b" | wc -l))"
echo "== connections (< ours only, > ss only; addresses normalised)"
python3 - "$T/bt" "$T/ss" <<'EOF'
import sys, ipaddress
bt = set()
for line in open(sys.argv[1]):
    p = line.rstrip('\n').split('\t')
    if p and p[0] == 'conn':
        try: bt.add(str(ipaddress.ip_address(p[2])))
        except ValueError: bt.add(p[2])
ss = set()
for line in open(sys.argv[2]).readlines()[1:]:
    f = line.split()
    if len(f) >= 4:
        peer = f[3]
        if peer.startswith('['): peer = peer[1:peer.index(']')]
        elif ':' in peer: peer = peer.rsplit(':', 1)[0]
        if peer.startswith('127.'): continue
        try: ss.add(str(ipaddress.ip_address(peer)))
        except ValueError: ss.add(peer)
for a in sorted(bt - ss)[:8]: print("  < " + a)
for a in sorted(ss - bt)[:8]: print("  > " + a)
print(f"  ours {len(bt)}, ss {len(ss)}")
EOF
echo "== disk free"; awk -F'\t' '$1=="disk_free"{printf "  ours %d KB\n",$2/1024}' "$T/bt"; df -k / | awk 'NR==2{print "  df   "$4" KB"}'
echo "== cpu"; awk -F'\t' '$1=="cpu_total"{t=$2}$1=="cpu_busy"{b=$2}END{printf "  ours %.1f%% busy\n",b*100/t}' "$T/bt"; top -bn2 -d0.5 | grep 'Cpu(s)' | tail -1 | sed 's/.*,\s*\([0-9.]*\)\s*id.*/  top \1% idle/'

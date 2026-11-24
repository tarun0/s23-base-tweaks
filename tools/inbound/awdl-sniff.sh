#!/bin/sh
# Sniff the Mac's AWDL on channel 149 from the phone while opening Finder's AirDrop window.
# Usage: tools/inbound/awdl-sniff.sh [seconds]
set -u
SECS=${1:-35}
HERE=$(cd "$(dirname "$0")" && pwd)
LOCKDIR=${PHONE_LOCK:-${TMPDIR:-/tmp}/s23-phone.lock}
mkdir -p "$(dirname "$LOCKDIR")"
waited=0
while ! mkdir "$LOCKDIR" 2>/dev/null; do
  pid=$(cat "$LOCKDIR/pid" 2>/dev/null)
  [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null && { rm -rf "$LOCKDIR"; continue; }
  waited=$((waited+2)); [ $waited -ge 600 ] && { echo "phone lock timeout" >&2; exit 3; }
  sleep 2
done
trap 'rm -rf "$LOCKDIR"' EXIT INT TERM
echo $$ > "$LOCKDIR/pid"

S=$(adb devices 2>/dev/null | awk 'NR>1 && $2=="device" && $1 !~ /:/ {print $1; exit}')
[ -z "$S" ] && S=$(adb devices 2>/dev/null | awk 'NR>1 && $2=="device" {print $1; exit}')
[ -n "$S" ] || { echo "no adb device" >&2; exit 4; }
a() { adb -s "$S" "$@"; }

a shell 'mkdir -p /data/local/tmp/inbound'
adb -s "$S" push "$HERE/mon" /data/local/tmp/inbound/mon >/dev/null
adb -s "$S" push "$HERE/awdl-sniff-phone.sh" /data/local/tmp/inbound/ >/dev/null
a shell 'su -c "chmod 755 /data/local/tmp/inbound/mon /data/local/tmp/inbound/awdl-sniff-phone.sh; rm -f /data/local/tmp/inbound/sniff.txt"'
a shell "su -c 'setsid sh /data/local/tmp/inbound/awdl-sniff-phone.sh $SECS > /data/local/tmp/inbound/sniff.txt 2>&1 &'"

# wait for mon0 to exist, then open the Mac's AirDrop so sharingd advertises AWDL
n=15; while [ $n -gt 0 ]; do
  a shell 'ip link show mon0' >/dev/null 2>&1 && break
  n=$((n-1)); sleep 1
done
osascript -e 'tell application "Finder" to activate' \
          -e 'tell application "System Events" to keystroke "r" using {command down, shift down}' \
          >/dev/null 2>&1 || true
echo "sniffing ${SECS}s on 5745 while Finder AirDrop is open..."

n=$((SECS + 20)); out=""
while [ $n -gt 0 ]; do
  sleep 2
  out=$(a shell 'cat /data/local/tmp/inbound/sniff.txt 2>/dev/null' | tr -d '\r')
  case "$out" in *SNIFF-DONE*) break;; esac
  n=$((n-2))
done
printf '%s\n' "$out"

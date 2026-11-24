#!/bin/sh
# Host wrapper for wonder-wait-test.sh (poll provider, then load wonder).
# Usage: wonder-wait-test-host.sh <driver.ko> <wonder.ko> <probe.ko> [keep]
set -u
[ $# -ge 3 ] || { echo "usage: $0 <driver.ko> <wonder.ko> <probe.ko> [keep]" >&2; exit 2; }
DRV=$1; WON=$2; PROBE=$3; KEEP=${4:-1}
HERE=$(cd "$(dirname "$0")" && pwd)
LOCKDIR=${PHONE_LOCK:-${TMPDIR:-/tmp}/s23-phone.lock}
mkdir -p "$(dirname "$LOCKDIR")"
while ! mkdir "$LOCKDIR" 2>/dev/null; do
  pid=$(cat "$LOCKDIR/pid" 2>/dev/null)
  [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null && { rm -rf "$LOCKDIR"; continue; }
  sleep 2
done
trap 'rm -rf "$LOCKDIR"' EXIT INT TERM
echo $$ > "$LOCKDIR/pid"
S=$(adb devices 2>/dev/null | awk 'NR>1 && $2=="device" && $1 !~ /:/ {print $1; exit}')
[ -z "$S" ] && S=$(adb devices 2>/dev/null | awk 'NR>1 && $2=="device" {print $1; exit}')
[ -n "$S" ] || { echo "no adb device" >&2; exit 4; }
adb -s "$S" shell 'mkdir -p /data/local/tmp/inbound'
adb -s "$S" push "$DRV" /data/local/tmp/inbound/drv.ko >/dev/null || exit 5
adb -s "$S" push "$WON" /data/local/tmp/inbound/wonder.ko >/dev/null || exit 5
adb -s "$S" push "$PROBE" /data/local/tmp/inbound/probe.ko >/dev/null || exit 5
adb -s "$S" push "$HERE/wonder-wait-test.sh" /data/local/tmp/inbound/wonder-wait-test.sh >/dev/null || exit 5
adb -s "$S" shell 'su -c "chmod 644 /data/local/tmp/inbound/drv.ko /data/local/tmp/inbound/wonder.ko /data/local/tmp/inbound/probe.ko; rm -f /data/local/tmp/inbound/wonder-wait.log"'
adb -s "$S" shell "su -c 'nsenter -t 1 -m -- setsid sh /data/local/tmp/inbound/wonder-wait-test.sh /data/local/tmp/inbound/drv.ko /data/local/tmp/inbound/wonder.ko /data/local/tmp/inbound/probe.ko $KEEP > /data/local/tmp/inbound/wonder-wait.log 2>&1 &'"
echo "harness started; following /data/local/tmp/inbound/wonder-wait.log"
n=90; shown=0
while [ $n -gt 0 ]; do
  sleep 2
  out=$(adb -s "$S" shell 'cat /data/local/tmp/inbound/wonder-wait.log 2>/dev/null' 2>/dev/null | tr -d '\r')
  [ -n "$out" ] && { printf '%s\n' "$out" | tail -n +$((shown+1)); shown=$(printf '%s\n' "$out" | grep -c ''); }
  case "$out" in *RESULT*|*FAILED*) break;; esac
  n=$((n-1))
done

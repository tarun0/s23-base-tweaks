#!/bin/sh
# Host-side: push the Wondertap driver + wonder.ko, run the phone harness detached, follow the log.
# Usage: tools/inbound/wondertap-test.sh <driver.ko> <wonder.ko> [keep]
set -u
[ $# -ge 2 ] || { echo "usage: $0 <driver.ko> <wonder.ko> [keep]" >&2; exit 2; }
DRV=$1; WON=$2; KEEP=${3:-1}
[ -f "$DRV" ] && [ -f "$WON" ] || { echo "missing artefact" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
LOCKDIR=${PHONE_LOCK:-${TMPDIR:-/tmp}/s23-phone.lock}
mkdir -p "$(dirname "$LOCKDIR")"
waited=0
while ! mkdir "$LOCKDIR" 2>/dev/null; do
  pid=$(cat "$LOCKDIR/pid" 2>/dev/null)
  [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null && { rm -rf "$LOCKDIR"; continue; }
  waited=$((waited+2)); [ $waited -ge 900 ] && { echo "phone lock timeout" >&2; exit 3; }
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
adb -s "$S" push "$HERE/test-wondertap.sh" /data/local/tmp/inbound/test-wondertap.sh >/dev/null || exit 5
adb -s "$S" shell 'su -c "chmod 644 /data/local/tmp/inbound/drv.ko /data/local/tmp/inbound/wonder.ko; rm -f /data/local/tmp/inbound/wondertap.log"'
adb -s "$S" shell "su -c 'nsenter -t 1 -m -- setsid sh /data/local/tmp/inbound/test-wondertap.sh /data/local/tmp/inbound/drv.ko /data/local/tmp/inbound/wonder.ko $KEEP > /data/local/tmp/inbound/wondertap.log 2>&1 &'"

echo "harness started detached; following /data/local/tmp/inbound/wondertap.log"
n=120; shown=0
while [ $n -gt 0 ]; do
  sleep 3
  out=$(adb -s "$S" shell 'cat /data/local/tmp/inbound/wondertap.log 2>/dev/null' 2>/dev/null | tr -d '\r')
  [ -n "$out" ] && { printf '%s\n' "$out" | tail -n +$((shown+1)); shown=$(printf '%s\n' "$out" | grep -c ''); }
  case "$out" in *RESULT*|*FAILED*|*rollback*) break;; esac
  n=$((n-1))
done

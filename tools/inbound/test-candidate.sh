#!/bin/sh
# Load one candidate kernel module on the phone, capture the result, and unload it again.
# Usage: tools/inbound/test-candidate.sh <local.ko> [insmod args...]
#   KEEP=1   leave the module loaded (for a deliberate interface test)
#   NAME=... expected module name in `lsmod` (default: .ko basename)
# Every phone command goes through phone-run.sh (exclusive lock). Never touches partitions.
set -u
[ $# -ge 1 ] || { echo "usage: $0 <local.ko> [args...]" >&2; exit 2; }
KO=$1; shift
[ -f "$KO" ] || { echo "no such file: $KO" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
PR=$HERE/phone-run.sh
NAME=${NAME:-$(basename "$KO" .ko)}
D=/data/local/tmp/inbound
ARGS="$*"

$PR "su -c 'mkdir -p $D'" >/dev/null || exit 1
adb push "$KO" "$D/$NAME.ko" >/dev/null || exit 1
$PR "su -c 'chmod 644 $D/$NAME.ko'"

echo "== identity =="
$PR "su -c 'uname -r; id'"
echo "== before =="
$PR "su -c 'lsmod | grep -c \"^$NAME \" || true; dmesg | wc -l'" | tr -d '\r'

echo "== insmod $NAME $ARGS =="
$PR "su -c 'insmod $D/$NAME.ko $ARGS; echo insmod_rc=\$?'" | tr -d '\r'
sleep 4

echo "== after =="
$PR "su -c 'lsmod | grep \"^$NAME \" || echo not-loaded; ip -o link | grep -iE \"wonder|mon|wlan0\" ; dmesg | tail -30'" | tr -d '\r'

if [ "${KEEP:-0}" != 1 ]; then
  echo "== rmmod =="
  $PR "su -c 'rmmod $NAME 2>&1; echo rmmod_rc=\$?'" | tr -d '\r'
fi

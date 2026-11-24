#!/bin/sh
# Serialize phone access across agents. Usage:
#   tools/inbound/phone-run.sh '<shell command>'
# The command is run with `adb -s <device> shell "<command>"`; include `su -c '...'` yourself.
# A mkdir-based lock (macOS has no flock) makes concurrent agents queue instead of fighting over the
# phone. Every command is appended to tools/inbound/phone.log.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
LOCKDIR=${PHONE_LOCK:-${TMPDIR:-/tmp}/s23-phone.lock}
LOG=$HERE/phone.log
mkdir -p "$(dirname "$LOCKDIR")"
[ $# -ge 1 ] || { echo "usage: $0 '<shell command>'" >&2; exit 2; }

waited=0
while ! mkdir "$LOCKDIR" 2>/dev/null; do
  pid=$(cat "$LOCKDIR/pid" 2>/dev/null)
  if [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; then rm -rf "$LOCKDIR"; continue; fi
  waited=$((waited+2)); [ $waited -ge 900 ] && { echo "phone lock timeout" >&2; exit 3; }
  sleep 2
done
trap 'rm -rf "$LOCKDIR"' EXIT INT TERM
echo $$ > "$LOCKDIR/pid"

S=$(adb devices 2>/dev/null | awk 'NR>1 && $2=="device" && $1 !~ /:/ {print $1; exit}')
[ -z "$S" ] && S=$(adb devices 2>/dev/null | awk 'NR>1 && $2=="device" {print $1; exit}')
[ -n "$S" ] || { echo "no adb device" >&2; exit 4; }
printf '%s [%s] %s\n' "$(date '+%F %T')" "$S" "$*" >> "$LOG"
adb -s "$S" shell "$1"

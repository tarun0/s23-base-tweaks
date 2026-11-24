#!/bin/sh
# Ensure adb has root after a boot/soft reboot. If KernelSU userspace is not up, launch DFRoot and tap
# LAUNCH ROOT (the button is df.root:id/btnRun at 540,618 on this phone). Holds the phone lock.
# Usage: tools/inbound/root-if-needed.sh [serial]
set -u
SER=${1:-$(adb get-serialno)}
LOCKDIR=${PHONE_LOCK:-${TMPDIR:-/tmp}/s23-phone.lock}
mkdir -p "$(dirname "$LOCKDIR")"
waited=0
while ! mkdir "$LOCKDIR" 2>/dev/null; do
  pid=$(cat "$LOCKDIR/pid" 2>/dev/null)
  [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null && { rm -rf "$LOCKDIR"; continue; }
  waited=$((waited+2)); [ $waited -ge 300 ] && { echo "phone lock timeout" >&2; exit 3; }
  sleep 2
done
trap 'rm -rf "$LOCKDIR"' EXIT INT TERM
echo $$ > "$LOCKDIR/pid"

a() { adb -s "$SER" "$@"; }
root(){ [ "$(a shell 'su -c id -u' 2>/dev/null | tr -d '\r')" = 0 ]; }

n=90; while [ $n -gt 0 ]; do
  adb devices | awk -v s="$SER" 'NR>1 && $1==s && $2=="device"{f=1} END{exit !f}' && break
  n=$((n-1)); sleep 2
done
[ $n -gt 0 ] || { echo "no usb device"; exit 4; }

root && { echo "root: already ok"; exit 0; }
a shell 'input keyevent KEYCODE_WAKEUP' >/dev/null 2>&1
a shell 'wm dismiss-keyguard' >/dev/null 2>&1
a shell 'input swipe 540 1900 540 600 200' >/dev/null 2>&1
a shell 'am start -n df.root/.MainActivity' >/dev/null 2>&1
sleep 3
# find LAUNCH ROOT by resource id (fallback to the last known spot)
a shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
b=$(a exec-out cat /sdcard/ui.xml 2>/dev/null | tr '>' '\n' | grep 'df.root:id/btnRun' | sed -nE 's/.*bounds="\[([0-9]+),([0-9]+)\]\[([0-9]+),([0-9]+)\]".*/\1 \2 \3 \4/p')
set -- $b; x=$(( ${1:-108} / 2 + ${3:-972} / 2 )); y=$(( ${2:-551} / 2 + ${4:-686} / 2 ))
a shell "input tap $x $y" >/dev/null 2>&1
n=30; while [ $n -gt 0 ] && ! root; do n=$((n-1)); sleep 2; done
root && { echo "root: ok after LAUNCH ROOT"; exit 0; }
echo "root: FAILED"; exit 1

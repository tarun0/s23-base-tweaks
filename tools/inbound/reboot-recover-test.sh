#!/bin/sh
# Controlled reboot + unattended recovery test.
# Holds the phone lock for the whole sequence, reboots, unlocks (no secure lock), waits for root,
# falls back to tapping DFRoot's LAUNCH ROOT, then verifies the mosey_airdrop module.
# Usage: tools/inbound/reboot-recover-test.sh [serial]
set -u
SER=${1:-$(adb get-serialno)}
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

a() { adb -s "$SER" "$@"; }
root_ok() { [ "$(a shell 'su -c id -u' 2>/dev/null | tr -d '\r')" = 0 ]; }
wait_usb() {
  n=$1; while [ $n -gt 0 ]; do
    adb devices | awk -v s="$SER" 'NR>1 && $1==s && $2=="device"{f=1} END{exit !f}' && return 0
    n=$((n-1)); sleep 2
  done; return 1
}

echo "== pre =="
a shell 'uptime; su -c "id -u; ps -A -o ARGS | grep -c \"[m]osey_server\""' 2>&1

echo "== reboot =="
a reboot
n=0; wait_usb 90 && echo "usb up after ~$((n*2))s" || { echo "usb did not return"; exit 4; }
a wait-for-device

echo "== boot/wake/unlock =="
n=120
while [ $n -gt 0 ]; do
  bc=$(a shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')
  [ "$bc" = 1 ] && break
  n=$((n-1)); sleep 2
done
a shell 'input keyevent KEYCODE_WAKEUP' >/dev/null 2>&1
a shell 'wm dismiss-keyguard' >/dev/null 2>&1
a shell 'input swipe 540 1900 540 600 200' >/dev/null 2>&1

echo "== wait for root (DFRoot Start at Boot) =="
n=60
while [ $n -gt 0 ] && ! root_ok; do n=$((n-1)); sleep 2; done
if ! root_ok; then
  echo "root not up; restarting adbd and retrying"
  a usb >/dev/null 2>&1; sleep 3; a wait-for-device
  n=20; while [ $n -gt 0 ] && ! root_ok; do n=$((n-1)); sleep 2; done
fi
if ! root_ok; then
  echo "root still absent; tapping DFRoot LAUNCH ROOT"
  a shell 'am start -n df.root/.MainActivity' >/dev/null 2>&1; sleep 3
  a shell 'input tap 540 618' >/dev/null 2>&1
  n=20; while [ $n -gt 0 ] && ! root_ok; do n=$((n-1)); sleep 2; done
fi
root_ok && echo "root: ok" || echo "root: STILL ABSENT"

echo "== module state =="
a shell 'su -c "ls /data/adb/modules/mosey_airdrop 2>/dev/null | tr \"\\n\" \" \"; echo; mount | grep -c mosey_; pm path com.google.android.mosey; service check com.google.android.moseyservice.IMoseyService/default; ps -A -o ARGS | grep -c \"[m]osey_server\"; cmd wifi status | head -2"' 2>&1
echo "== done =="

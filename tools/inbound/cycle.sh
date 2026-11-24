#!/bin/sh
# Host: reboot the phone, re-root via DFRoot, wait for the soft reboot, then bring up inbound with <driver.ko>.
# Usage: tools/inbound/cycle.sh <local driver.ko>      Undo: reboot (stock returns)
set -u
KO=$1; T=/data/local/tmp/inbound
here=$(cd "$(dirname "$0")" && pwd)
rooted() { [ "$(adb shell 'su -c id -u' 2>/dev/null | tr -d '\r')" = 0 ]; }
booted() { [ "$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ]; }
adb push "$KO" $T/drv-cycle.ko >/dev/null || exit 1
adb reboot; sleep 15; adb wait-for-device
until booted; do sleep 3; done; echo "booted"; sleep 8
# a failed DFRoot run can only be retried after a fresh boot: reboot and try up to 3 times
try=1; until sh "$here/root-if-needed.sh"; do
  [ $try -ge 3 ] && exit 2; try=$((try+1)); echo "root failed; rebooting for attempt $try"
  adb reboot; sleep 15; adb wait-for-device; until booted; do sleep 3; done; sleep 8
done
# DFRoot soft-reboots after LAUNCH ROOT; wait for it to finish and root to return
sleep 25; until booted && rooted; do sleep 3; done; sleep 20
until rooted && [ "$(adb shell su -c '/system/bin/ps -A -o ARGS' 2>/dev/null | grep -c '[w]hile true; do .*moseyrun')" -ge 1 ]; do sleep 3; done
echo "rooted, module up; loops=$(adb shell su -c '/system/bin/ps -A -o ARGS' | grep -c '[w]hile true; do .*moseyrun')"
adb shell su -c "rm -f $T/up.log"; adb shell su -c "\"setsid sh $T/inbound-up.sh $T/drv-cycle.ko 0 </dev/null >$T/up.log 2>&1 &\""
until adb shell su -c "cat $T/up.log" 2>/dev/null | grep -qE "t=5 |failed|broke|FAILED"; do sleep 4; done
adb shell su -c "cat $T/up.log" | cut -c1-200

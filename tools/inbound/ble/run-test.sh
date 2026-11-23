#!/bin/sh
# Drive the bledrop experiment on the phone. Every phone command goes through
# tools/inbound/phone-run.sh, which takes the exclusive PHONE.LOCK.
#
#   tools/inbound/ble/run-test.sh install        install the APK
#   tools/inbound/ble/run-test.sh adv [mode]     start advertising (default ble+mdns+http)
#   tools/inbound/ble/run-test.sh scan <secs>    scan BLE and dump what the Mac advertises
#   tools/inbound/ble/run-test.sh logs            recent bledrop log lines
#   tools/inbound/ble/run-test.sh stop            stop everything
#   tools/inbound/ble/run-test.sh uninstall       remove the app (full revert)
#
# Everything this app does is runtime-only: no partition writes, no system properties, no
# mounts. `uninstall` (or a reboot) leaves the phone exactly as it was.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
PR=$ROOT/tools/inbound/phone-run.sh
APK=$ROOT/out/bledrop.apk
PKG=net.s23tweaks.bledrop

cmd=${1:-adv}
case "$cmd" in
install)
    sh "$PR" "su -c 'id'" >/dev/null
    adb install -r -g "$APK"
    sh "$PR" "pm grant $PKG android.permission.BLUETOOTH_ADVERTISE; \
           pm grant $PKG android.permission.BLUETOOTH_SCAN; \
           pm grant $PKG android.permission.BLUETOOTH_CONNECT; \
           pm grant $PKG android.permission.ACCESS_FINE_LOCATION; \
           pm grant $PKG android.permission.POST_NOTIFICATIONS; \
           dumpsys package $PKG | grep -E 'granted=true|versionName' | head -8; \
           settings get global bluetooth_on; cmd bluetooth_manager get-state 2>/dev/null"
    ;;
adv)
    mode=${2:-ble+mdns+http}
    sh "$PR" "am force-stop $PKG; \
           am start -n $PKG/.MainActivity --es mode '$mode' >/dev/null; \
           sleep 3; logcat -d -s bledrop:* | tail -40"
    ;;
scan)
    secs=${2:-30}
    sh "$PR" "am force-stop $PKG; \
           am start -n $PKG/.MainActivity --es mode scan >/dev/null; \
           sleep $secs; logcat -d -s bledrop:* | tail -200"
    ;;
logs)
    sh "$PR" "logcat -d -s bledrop:* | tail -100"
    ;;
stop)
    sh "$PR" "am force-stop $PKG; logcat -d -s bledrop:* | tail -10"
    ;;
uninstall)
    sh "$PR" "am force-stop $PKG; pm uninstall $PKG; pm list packages | grep -c bledrop || true"
    ;;
*)
    echo "usage: $0 {install|adv [mode]|scan [secs]|logs|stop|uninstall}" >&2
    exit 2
    ;;
esac

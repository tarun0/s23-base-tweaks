#!/system/bin/sh
# With the patched qca6490 already loaded (Wi-Fi may be connected): load wonder.ko, then drive Mosey
# update+start and record kernel + daemon logs. Undo: rmmod wonder (or reboot).
# Usage (root, detached): wt-start-test.sh <wonder.ko> [channels] [bix_hex] [hold_s]
D=/data/local/tmp/inbound
WON=$1; CH=${2:-6,44,149}; BIX=${3:-4802}; HOLD=${4:-15}
grep -q '^wonder ' /proc/modules || insmod "$WON" || { echo "wonder insmod FAILED"; exit 1; }
ls /sys/class/ieee80211/
dmesg -w > $D/wt-kmsg.log 2>&1 & KP=$!
logcat -c; logcat -v time -s mosey_daemon mosey_server > $D/wt-mosey.log 2>&1 & LP=$!
sleep 1
/data/local/tmp/moseyctl run US "$CH" "$BIX" "$HOLD"; echo "moseyctl rc=$?"
sleep 3
ip -br link | grep -E "wonder|wlan0"
cmd wifi status 2>/dev/null | grep -m1 -E "connected|disabled"
grep -cE "mhi_process_sfr|reason RDDM" $D/wt-kmsg.log | sed 's/^/fw crashes: /'
kill $KP $LP
echo DONE

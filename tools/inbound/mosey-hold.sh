#!/system/bin/sh
# Driver + wonder already loaded: run Mosey on given channels for N s, logging daemon + kernel.
# Usage: mosey-hold.sh <channels> <bix_hex> <hold_s>
D=/data/local/tmp/inbound
dmesg -w > $D/hold-kmsg.log 2>&1 & KP=$!
logcat -c; logcat -v time -s mosey_daemon mosey_server > $D/hold-mosey.log 2>&1 & LP=$!
/data/local/tmp/moseyctl run US "$1" "$2" "$3"; echo "moseyctl rc=$?"
grep -cE "mhi_process_sfr|reason RDDM" $D/hold-kmsg.log | sed 's/^/fw crashes: /'
kill $KP $LP; echo DONE

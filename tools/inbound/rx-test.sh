#!/system/bin/sh
# Stop Mosey + wonder, create mon0 on 5745 first, load wonder-rxbridge (rxbridge=mon0), start Mosey on 149.
# Undo: tools/inbound/to-stock.sh (or reboot).
D=/data/local/tmp/inbound; T=$D/nl80211tool
pkill -f "moseyctl run"; sleep 3
rmmod wonder; echo "rmmod wonder rc=$?"
P=$(cat /sys/class/net/wlan0/phy80211/index); $T addmon $P mon0; echo "addmon rc=$?"
ip link set mon0 up; echo "5745 0" > /sys/class/net/mon0/monitor_mode_channel; echo "chan rc=$?"
insmod $D/wonder-rxbridge.ko rxbridge=mon0; echo "insmod rc=$?"
cat /sys/module/wonder/parameters/rxbridge
dmesg -w > $D/rx-kmsg.log 2>&1 &
logcat -c; logcat -v time -s mosey_daemon mosey_server > $D/rx-mosey.log 2>&1 &
(/data/local/tmp/moseyctl run US 149 4800 600 > $D/rx-moseyctl.log 2>&1 &)
for i in 1 2 3 4 5 6; do sleep 5
 echo "t=$((i*5)) mon0 rx=$(cat /sys/class/net/mon0/statistics/rx_packets 2>/dev/null) bridged=$(cat /sys/module/wonder/parameters/rxbridge_count) wt rx=$(cat /sys/class/net/wondertap0/statistics/rx_packets 2>/dev/null) tx=$(cat /sys/class/net/wondertap0/statistics/tx_packets 2>/dev/null) mosey0 rx=$(cat /sys/class/net/mosey0/statistics/rx_packets 2>/dev/null)"
done
grep -cE "mhi_process_sfr|reason RDDM" $D/rx-kmsg.log | sed 's/^/fw crashes: /'

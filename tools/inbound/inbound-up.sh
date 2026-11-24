#!/system/bin/sh
# Clean bring-up of the inbound AirDrop radio on the S23 (qca6490):
# patched driver -> wonder-rxbridge -> mon0 (5745, otherbss) -> bridge -> Mosey on ch 149.
# Usage: inbound-up.sh <driver.ko> [hold_s]   (hold_s=0: don't start Mosey; let Quick Share Receive drive it)     Undo: to-stock.sh (or reboot)
D=/data/local/tmp/inbound; T=$D/nl80211tool; DRV=$1; HOLD=${2:-600}
pkill -f "moseyctl run"; sleep 3
ip link set mon0 down 2>/dev/null; $T del mon0 2>/dev/null
rmmod wonder 2>/dev/null
sh $D/test-qca-driver.sh "$DRV" 1 || exit 1
insmod $D/wonder-rxbridge.ko || { echo "wonder insmod failed"; exit 1; }
P=$(cat /sys/class/net/wlan0/phy80211/index); $T addmon $P mon0 otherbss || { echo "addmon failed"; exit 1; }
ip link set mon0 up; echo "5745 0" > /sys/class/net/mon0/monitor_mode_channel || echo "chan failed"
echo mon0 > /sys/module/wonder/parameters/rxbridge || echo "bridge attach failed"
logcat -c; (logcat -v time -s mosey_daemon mosey_server > $D/up-mosey.log 2>&1 &)
[ "$HOLD" != 0 ] && (/data/local/tmp/moseyctl run US 149 4800 $HOLD > $D/up-moseyctl.log 2>&1 &)
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do sleep 5; echo "t=$((i*5)) mon0 rx=$(cat /sys/class/net/mon0/statistics/rx_packets) bridged=$(cat /sys/module/wonder/parameters/rxbridge_count) wt rx=$(cat /sys/class/net/wondertap0/statistics/rx_packets 2>/dev/null) tx=$(cat /sys/class/net/wondertap0/statistics/tx_packets 2>/dev/null) mosey0 rx=$(cat /sys/class/net/mosey0/statistics/rx_packets 2>/dev/null) tx=$(cat /sys/class/net/mosey0/statistics/tx_packets 2>/dev/null)"; done
ip -br link | grep -E "mon0|wonder|mosey|wlan0"

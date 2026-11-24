#!/system/bin/sh
# With wondertap up on 5745: add mon0 on 5745, count RX for 10 s, check wondertap0 + fw health.
# Undo: ip link set mon0 down; /data/local/tmp/inbound/nl80211tool del mon0
T=/data/local/tmp/inbound/nl80211tool
c() { echo "$1: mon0 rx=$(cat /sys/class/net/mon0/statistics/rx_packets 2>/dev/null) wt rx=$(cat /sys/class/net/wondertap0/statistics/rx_packets 2>/dev/null) tx=$(cat /sys/class/net/wondertap0/statistics/tx_packets 2>/dev/null)"; }
dmesg -c >/dev/null 2>&1
P=$(cat /sys/class/net/wlan0/phy80211/index); echo "phy=$P"; $T addmon $P mon0; echo "addmon rc=$?"
ip link set mon0 up; echo "up rc=$?"
echo "5745 0" > /sys/class/net/mon0/monitor_mode_channel; echo "chan rc=$?"
c t0; sleep 10; c t10
ip -br link | grep -E "wonder|mon0|wlan0"
dmesg | grep -cE "mhi_process_sfr|reason RDDM" | sed 's/^/fw crashes: /'
dmesg | grep -iE "mon|wondertap" | grep -iE "fail|err|busy|not allowed|conc" | tail -8

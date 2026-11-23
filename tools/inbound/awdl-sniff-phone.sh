#!/system/bin/sh
# Sniff AWDL channel 149 (5745 MHz) on mon0 for N seconds. Run detached on the phone.
unset ASH_STANDALONE
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
SECS=${1:-35}
D=/data/local/tmp/inbound
T=$D/nl80211tool; M=$D/mon
PHY=$(ls /sys/class/ieee80211 2>/dev/null | sed -n 's/^phy//p' | head -1); PHY=${PHY:-0}
$T del mon0 2>/dev/null
$T addmon $PHY mon0 || { echo "addmon $PHY failed"; echo SNIFF-DONE; exit 1; }
ip link set mon0 up; sleep 1
echo "5745 0" > /sys/class/net/mon0/monitor_mode_channel || echo "set channel failed"
sleep 2
echo "channel=$(cat /sys/class/net/mon0/monitor_mode_channel 2>/dev/null)"
$M sniff mon0 "$SECS"
$T del mon0 2>/dev/null
echo SNIFF-DONE

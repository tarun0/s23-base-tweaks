#!/system/bin/sh
# Minimal, low-risk proof: tune mon0 through the driver sysfs path once and capture real frames.
# Usage: mon-cap1.sh [freq] [seconds]
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
D=/data/local/tmp/inbound
T=$D/nl80211tool; I=$D/inject
F=${1:-5745}; S=${2:-6}
L=$D/cap.log
: > $L
log() { echo "$@" | tee -a $L; }
cnt() { log "   rx=$(cat /sys/class/net/mon0/statistics/rx_packets) tx=$(cat /sys/class/net/mon0/statistics/tx_packets)"; }

[ -e /sys/class/net/mon0 ] || { $T addmon 0 mon0; log "addmon rc=$?"; }
ip link set mon0 up; log "up rc=$?"
sleep 2
log "== tune $F 0"
dmesg -c >/dev/null 2>&1
echo "$F 0" > /sys/class/net/mon0/monitor_mode_channel
sleep 2
cnt
log "-- capture $S s"
$I capture mon0 $S >> $L 2>&1
cnt
log "-- inject probe request"
$I inject mon0 >> $L 2>&1
sleep 1
cnt
log "-- oper=$(cat /sys/class/net/mon0/operstate) mtu=$(cat /sys/class/net/mon0/mtu)"
log "== dmesg since tune (wlan only)"
dmesg | grep -iE 'qca6490' | tail -25 >> $L
log "done $(date)"

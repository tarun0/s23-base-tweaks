#!/system/bin/sh
# Validate the RX parser and test whether a frame sent on mon0 really goes on air.
#  1. tune 2437, wait past the driver's 12 s "monitor vdev up" timeout, then sniff (beacons?)
#  2. send 20 broadcast probe requests and look for probe RESPONSES addressed to mon0's MAC
#  3. show the counters and the wlan dmesg for the window
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
D=/data/local/tmp/inbound
T=$D/nl80211tool; M=$D/mon
L=$D/tx.log
F=${1:-2437}
: > $L
log() { echo "$@" | tee -a $L; }

[ -e /sys/class/net/mon0 ] || { $T addmon 0 mon0; }
ip link set mon0 up
MAC=$(cat /sys/class/net/mon0/address)
log "mon0 mac $MAC"
dmesg -c >/dev/null 2>&1
echo "$F 0" > /sys/class/net/mon0/monitor_mode_channel
log "== tuned $F, waiting 15 s (past the 12 s vdev-up timeout)"
sleep 15
$M stats mon0 | tee -a $L
log "== sniff 5 s (after timeout)"
$M sniff mon0 5 | tee -a $L

log "== 20 probe requests + concurrent sniff"
( $M sniff mon0 6 > $D/txsniff.txt 2>&1 ) &
sleep 1
i=0
while [ $i -lt 20 ]; do $M send mon0 >/dev/null; i=$((i+1)); done
$M send mon0 | tee -a $L
wait
cat $D/txsniff.txt >> $L
log "== dmesg since tune"
dmesg | grep -iE 'qca6490' | grep -viE 'POLICY_MGR|tdls' | tail -25 >> $L
log done

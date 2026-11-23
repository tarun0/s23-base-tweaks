#!/system/bin/sh
# Definitive monitor proof on one channel: radiotap channel readout, RX histogram, TX attempt.
# Usage: mon-proof.sh [freq]
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
D=/data/local/tmp/inbound
T=$D/nl80211tool; M=$D/mon
F=${1:-5745}
L=$D/proof.log
: > $L
log() { echo "$@" | tee -a $L; }

[ -e /sys/class/net/mon0 ] || { $T addmon 0 mon0; }
ip link set mon0 up
sleep 1
dmesg -c >/dev/null 2>&1
echo "$F 0" > /sys/class/net/mon0/monitor_mode_channel
sleep 2
log "== tuned $F: $($M stats mon0)"
log "== sniff 6 s on $F"
$M sniff mon0 6 | tee -a $L

log "== tx test: sniff in background, send one probe request"
( $M sniff mon0 4 > $D/txsniff.txt 2>&1 ) &
sleep 1
$M send mon0 | tee -a $L
wait
cat $D/txsniff.txt >> $L

log "== dmesg (wlan errors/raw/monitor)"
dmesg | grep -iE 'qca6490.*(raw|monitor|mon_|drop|not supported|xmit)' | tail -15 >> $L
log "done"

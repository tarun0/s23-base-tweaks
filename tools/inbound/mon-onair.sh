#!/system/bin/sh
# Does anything we send on mon0 reach the air? Send broadcast probe requests for 5 s while
# sniffing for any management frame addressed to mon0's own MAC (an AP's probe response would be).
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
D=/data/local/tmp/inbound
M=$D/mon
L=$D/onair.log
F=${1:-2437}
: > $L
log() { echo "$@" | tee -a $L; }

[ -e /sys/class/net/mon0 ] || { $D/nl80211tool addmon 0 mon0; }
ip link set mon0 up
echo "$F 0" > /sys/class/net/mon0/monitor_mode_channel
sleep 1
MAC=$(cat /sys/class/net/mon0/address)
log "mon0 $MAC on $F; $($M stats mon0)"

( $M sniff mon0 8 $MAC > $D/onair.sniff 2>&1 ) &
sleep 1
i=0
while [ $i -lt 25 ]; do $M send mon0 >/dev/null 2>&1; sleep 0.2 2>/dev/null || usleep 200000 2>/dev/null; i=$((i+1)); done
wait
log "== sniffer result"
cat $D/onair.sniff >> $L
log "== after: $($M stats mon0)"
log "== tx_queue: $(cat /sys/class/net/mon0/queues/tx-0/byte_queue_limits/limit 2>&1)"
log done

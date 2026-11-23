#!/system/bin/sh
# Is the frame stuck in a stopped TX queue, or dropped inside the driver?
# Flood mon0 with frames: a stopped queue would trip the NETDEV watchdog; a driver drop would not.
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
D=/data/local/tmp/inbound
M=$D/mon
L=$D/flood.log
: > $L
log() { echo "$@" | tee -a $L; }

[ -e /sys/class/net/mon0 ] || { $D/nl80211tool addmon 0 mon0; }
ip link set mon0 up
echo "2437 0" > /sys/class/net/mon0/monitor_mode_channel
sleep 1
dmesg -c >/dev/null 2>&1
log "start: $($M stats mon0)"
i=0
while [ $i -lt 1500 ]; do $M send mon0 >/dev/null 2>&1; i=$((i+1)); done
log "after 1500 sends: $($M stats mon0)"
sleep 8
log "== kernel messages mentioning mon0 / tx timeout / watchdog"
dmesg | grep -iE 'watchdog|transmit queue|mon0|mon.*(drop|fail)|tx.*timeout' | tail -20 >> $L
log "== end: $($M stats mon0)"
log done

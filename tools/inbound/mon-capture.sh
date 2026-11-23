#!/system/bin/sh
# Prove whether the stock monitor vdev actually captures and injects once it has been tuned
# through the driver-native sysfs path (echo "<freq> <bw-enum>" > monitor_mode_channel).
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
D=/data/local/tmp/inbound
T=$D/nl80211tool; I=$D/inject
L=$D/cap.log
: > $L
log() { echo "$@" | tee -a $L; }
cnt() { log "   rx=$(cat /sys/class/net/mon0/statistics/rx_packets) tx=$(cat /sys/class/net/mon0/statistics/tx_packets) drops=$(cat /sys/class/net/mon0/statistics/rx_dropped 2>/dev/null)"; }

[ -e /sys/class/net/mon0 ] || { $T addmon 0 mon0; ip link set mon0 up; sleep 1; }
dmesg -c >/dev/null 2>&1

for f in 5745 2437; do
  log "== tune $f"
  echo "$f 0" > /sys/class/net/mon0/monitor_mode_channel
  sleep 2
  cnt
  log "-- capture 6 s on $f"
  $I capture mon0 6 | tee -a $L
  cnt
  log "-- inject probe request on $f"
  $I inject mon0 | tee -a $L
  sleep 1
  cnt
done

log "== dmesg (monitor/vdev/lim) since tune"
dmesg | grep -iE 'mon_open|monitor|vdev_start|vdev_up|lim_|mon_chan|hdmm' | tail -30 >> $L

#!/system/bin/sh
# Try to bring the stock qca6490 monitor vdev up and tune it, without nl80211's
# set_monitor_channel (which cfg80211 refuses with -EBUSY while a non-monitor wdev exists).
# Order that matters: ip link up  ->  sysfs monitor_mode_channel (driver-native path,
# wlan_hdd_set_mon_chan -> sme_send_channel_change_req -> monitor vdev up event).
# Everything is logged; the interface is left in place for inspection.
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
D=/data/local/tmp/inbound
T=$D/nl80211tool
L=$D/mon.log
: > $L
log() { echo "$@" | tee -a $L; }
dm()  { dmesg | grep -iE "$1" | tail -n ${2:-25} >> $L; }

log "== $(date) start"
log "-- before: $(ip -o link show mon0 2>&1 | head -1)"
[ -e /sys/class/net/mon0 ] && $T del mon0
dmesg -c >/dev/null 2>&1

log "-- addmon"
$T addmon 0 mon0; log "addmon rc=$?"
[ -e /sys/class/net/mon0 ] || { log "!! no mon0, abort"; exit 1; }
log "-- sysfs dir: $(ls /sys/class/net/mon0 | tr '\n' ' ')"

log "-- ip link set mon0 up"
ip link set mon0 up; log "up rc=$?"
sleep 2
log "-- state: $(ip -o link show mon0)"
log "== dmesg after up"
dm 'mon|hdd_wlan_start|vdev' 40

log "-- nl80211 setchan 2437 (expected EBUSY: cfg80211 monitors-only)"
$T setchan mon0 2437; log "setchan rc=$?"

for spec in "2437 20" "5745 20" "2412 20"; do
  ch=${spec%% *}
  log "-- sysfs write '$spec'"
  echo "$spec" > /sys/class/net/mon0/monitor_mode_channel 2>$D/e
  log "sysfs write rc=$? err=$(cat $D/e)"
  log "-- sysfs read: $(cat /sys/class/net/mon0/monitor_mode_channel 2>&1)"
  sleep 13
  log "== dmesg after '$spec'"
  dm 'mon|chan' 30
done

log "== counters: rx=$(cat /sys/class/net/mon0/statistics/rx_packets) tx=$(cat /sys/class/net/mon0/statistics/tx_packets) oper=$(cat /sys/class/net/mon0/operstate)"
log "== tail dmesg"
dm 'mon|vdev' 40
log "== $(date) done"

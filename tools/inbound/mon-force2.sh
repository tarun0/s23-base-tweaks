#!/system/bin/sh
# Second attempt: sysfs monitor_mode_channel takes <channel> <bw-enum>, where the bandwidth is
# qcacld's channel width enum (0 = 20 MHz, 1 = 40, 2 = 80, 3 = 160, 4 = 80+80), NOT Hz/MHz.
# The store always returns the byte count, so its return value says nothing: read dmesg.
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
D=/data/local/tmp/inbound
T=$D/nl80211tool
L=$D/mon2.log
: > $L
log() { echo "$@" | tee -a $L; }
dm()  { dmesg -T | grep -iE "$1" | tail -n ${2:-25} >> $L; }

log "== $(date) start (mon0 present: $([ -e /sys/class/net/mon0 ] && echo yes || echo no))"
[ -e /sys/class/net/mon0 ] || { $T addmon 0 mon0; log "addmon rc=$?"; }
ip link set mon0 up; log "up rc=$?"
sleep 1
log "-- state: $(ip -o link show mon0)"

for spec in "2437 0" "5745 0" "2412 0" "5180 0"; do
  log "-- write '$spec'"
  dmesg -c >/dev/null 2>&1
  echo "$spec" > /sys/class/net/mon0/monitor_mode_channel
  log "   write rc=$?"
  # wait longer than the driver's 12 s monitor-vdev-up timeout
  sleep 14
  log "   oper=$(cat /sys/class/net/mon0/operstate) rx=$(cat /sys/class/net/mon0/statistics/rx_packets) tx=$(cat /sys/class/net/mon0/statistics/tx_packets)"
  log "   dmesg(qca monitor):"
  dmesg | grep -iE 'set_mon_chan|monitor|vdev|lim_|POLICY_MGR' | grep -vE 'sec_bat|max77705|PASS-THROUGH|nwd_hv|hwvault|PM: monitor' | tail -20 >> $L
done

log "== final state"
ip -o link show mon0 >> $L
log "== $(date) done"

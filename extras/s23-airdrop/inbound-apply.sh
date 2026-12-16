# S23 AirDrop (inbound): boot-time driver swap, then the watcher.
# Runs detached in init's mount namespace.
unset ASH_STANDALONE
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
MODDIR=${0%/*}; S=/data/adb/s23_airdrop; L=$S/inbound.log; CFG=$S/config
STOCK=/vendor_dlkm/lib/modules/qca_cld3_qca6490.ko
log() { echo "$(cut -d' ' -f1 /proc/uptime) $*" >> $L; echo "inbound: $*" > /dev/kmsg; }
fail() { log "ABORT: $*"; sed -i 's/^INBOUND=.*/INBOUND=0/' $CFG; rm -f $S/inbound.attempt; exit 1; }

wifi_off() {
  cmd wifi set-wifi-enabled disabled
  n=20; while [ $n -gt 0 ] && ! cmd wifi status | grep -q "Wifi is disabled"; do n=$((n-1)); sleep 1; done
  stop wpa_supplicant; stop vendor.wifi_hal_legacy; stop vendor.wifi_hal_ext
  n=20; while [ $n -gt 0 ] && [ "$(getprop init.svc.vendor.wifi_hal_legacy)" != stopped ]; do n=$((n-1)); sleep 1; done
  sleep 2
}
wifi_on() {
  start vendor.wifi_hal_ext; start vendor.wifi_hal_legacy; start wpa_supplicant
  sleep 3
  n=10; while [ $n -gt 0 ] && ! cmd wifi status 2>/dev/null | grep -q "Wifi is enabled"; do
    cmd wifi set-wifi-enabled enabled; n=$((n-1)); sleep 2
  done
  n=60; while [ $n -gt 0 ] && [ ! -e /sys/class/net/wlan0 ]; do n=$((n-1)); sleep 1; done
  sleep 4
}

n=300; while [ "$(getprop sys.boot_completed)" != 1 ] && [ $n -gt 0 ]; do n=$((n-1)); sleep 1; done
sleep 60
n=60; while [ "$(getprop init.svc.vendor.wifi_hal_legacy)" != running ] && [ $n -gt 0 ]; do n=$((n-1)); sleep 1; done
case "$(uname -r)" in 5.15.197-android13-8-34343818-abS911U1UEU8GZIF|5.15.197-android13-8-34343818-abS916BXXUAGZIF) ;; *) fail "kernel changed: $(uname -r)" ;; esac
(cd $MODDIR && sha256sum -c payload.sha256 >/dev/null 2>&1) || fail "payload hash mismatch"
[ -f "$STOCK" ] || fail "stock driver missing"

if grep -q '^qca6490 ' /proc/modules && [ -f /sys/module/qca6490/parameters/passthru_rx_filter ]; then
  log "patched driver already loaded"
else
  log "swapping driver"
  wifi_off
  if ! rmmod qca6490; then wifi_on; fail "cannot unload stock qca6490"; fi
  if ! insmod $MODDIR/ko/qca6490-inbound.ko passthru_rx_filter=0 passthru_amsdu_max=1; then
    log "insmod patched FAILED: $(dmesg | tail -2 | tr '\n' ' ')"
    insmod $STOCK; wifi_on; fail "restored stock driver"
  fi
  wifi_on
  n=60; while [ $n -gt 0 ] && ! cmd wifi status 2>/dev/null | grep -q "Wifi is connected"; do n=$((n-1)); sleep 1; done
  [ $n -gt 0 ] && log "Wi-Fi connected" || log "Wi-Fi not connected after 60 s (continuing)"
fi
[ -d /sys/module/wonder ] || insmod $MODDIR/ko/wonder.ko || fail "insmod wonder failed"
rm -f $S/inbound.attempt; touch $S/inbound.ok
log "ok: patched driver and wonder loaded"
# Samsung ships proactive compaction off (0); the patched driver needs 64 KB contiguous blocks for new
# interfaces (hotspot, Wi-Fi on, mon0), so let the kernel keep some free. Runtime only; reset at reboot.
[ -w /proc/sys/vm/compaction_proactiveness ] && echo 20 > /proc/sys/vm/compaction_proactiveness
exec sh $MODDIR/inbound-watch.sh

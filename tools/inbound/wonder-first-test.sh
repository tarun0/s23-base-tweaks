#!/system/bin/sh
# Phone-side: load the Wondertap driver, then wonder.ko immediately (before Wi-Fi bring-up),
# and report whether the wonder phy registers. Run as root in init's mount namespace.
# Usage: wonder-first-test.sh <driver.ko> <wonder.ko> [keep]
unset ASH_STANDALONE
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
DRV=$1; WON=$2; KEEP=${3:-0}
STOCK=/vendor_dlkm/lib/modules/qca_cld3_qca6490.ko
[ -f "$DRV" ] && [ -f "$WON" ] && [ -f "$STOCK" ] || { echo "missing artefact/stock"; exit 1; }

wifi_off() {
  cmd wifi set-wifi-enabled disabled
  n=20; while [ $n -gt 0 ] && ! cmd wifi status | grep -q "Wifi is disabled"; do n=$((n-1)); sleep 1; done
  stop wpa_supplicant; stop vendor.wifi_hal_legacy; stop vendor.wifi_hal_ext
  n=20; while [ $n -gt 0 ] && [ "$(getprop init.svc.vendor.wifi_hal_legacy)" != stopped ]; do n=$((n-1)); sleep 1; done
  sleep 2
}
rollback() {
  echo "== rollback to stock =="
  wifi_off
  rmmod wonder 2>/dev/null
  rmmod qca6490 2>/dev/null
  insmod "$STOCK" || echo "STOCK insmod FAILED"
  start vendor.wifi_hal_ext; start vendor.wifi_hal_legacy; start wpa_supplicant
  cmd wifi set-wifi-enabled enabled
  sleep 5
  cmd wifi status | grep -m1 "Wifi is" || true
}

cp "$STOCK" /data/local/tmp/inbound/stock-qca6490.ko
wifi_off
rmmod qca6490 || { echo "cannot unload stock"; exit 1; }
if ! insmod "$DRV"; then
  echo "DRIVER insmod FAILED"
  dmesg | tail -20
  insmod "$STOCK"; exit 1
fi
echo "driver loaded"
insmod "$WON"; rc=$?
echo "wonder rc=$rc"
sleep 2
echo "modules: $(grep -E '^(qca6490|wonder) ' /proc/modules | tr '\n' ';')"
echo "phys: $(ls /sys/class/ieee80211/ 2>/dev/null | tr '\n' ' ')"
echo "net: $(ls /sys/class/net/ 2>/dev/null | grep -E 'wonder|wlan|radiotap' | tr '\n' ' ')"
echo "dmesg:"
dmesg | grep -iE 'wonder|wondertap|provider|capab|register mac80211' | tail -50
if [ "$rc" -ne 0 ]; then
  echo "RESULT: wonder failed"
  [ "$KEEP" = 1 ] || rollback
  exit 1
fi
echo "RESULT: wonder loaded"
[ "$KEEP" = 1 ] || rollback

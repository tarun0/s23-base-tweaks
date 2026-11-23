#!/system/bin/sh
# Phone-side: swap in the Wondertap qca6490 driver, verify Wi-Fi, load wonder.ko, report.
# Usage: test-wondertap.sh <driver.ko> <wonder.ko> [keep]
# Run as root in init's mount namespace:
#   su -c "nsenter -t 1 -m -- sh test-wondertap.sh /data/local/tmp/inbound/drv.ko /data/local/tmp/inbound/wonder.ko 1"
unset ASH_STANDALONE
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
DRV=$1; WON=$2; KEEP=${3:-0}
STOCK=/vendor_dlkm/lib/modules/qca_cld3_qca6490.ko
[ -f "$DRV" ] || { echo "missing driver $DRV"; exit 1; }
[ -f "$WON" ] || { echo "missing wonder $WON"; exit 1; }
[ -f "$STOCK" ] || { echo "missing stock $STOCK"; exit 1; }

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
  n=60; while [ $n -gt 0 ] && ! ls /sys/class/net/wlan* >/dev/null 2>&1; do n=$((n-1)); sleep 1; done
  sleep 4
}
status() { cmd wifi status 2>/dev/null | grep -m1 "Wifi is connected" || echo "not connected"; }
wait_conn() { n=60; while [ $n -gt 0 ]; do
  cmd wifi status 2>/dev/null | grep -q "Wifi is connected" && return 0
  n=$((n-1)); sleep 1
done; return 1; }
report() {
  echo "  wifi: $(status)"
  echo "  service: $(service check com.google.android.moseyservice.IMoseyService/default 2>&1 | head -1)"
  echo "  modules: $(grep -E '^(qca6490|wonder) ' /proc/modules | tr '\n' ';')"
}
rollback() {
  echo "== rollback to stock =="
  wifi_off
  rmmod wonder 2>/dev/null
  rmmod qca6490 2>/dev/null
  insmod "$STOCK" || echo "STOCK insmod FAILED"
  wifi_on
  report
}

echo "== driver =="; strings -a "$DRV" | grep -m2 -E "^vermagic=|^name="
cp "$STOCK" /data/local/tmp/inbound/stock-qca6490.ko
wifi_off
rmmod qca6490 || { echo "cannot unload stock qca6490"; wifi_on; exit 1; }
if ! insmod "$DRV"; then
  echo "DRIVER insmod FAILED"
  dmesg | tail -25
  insmod "$STOCK"; wifi_on; report
  exit 1
fi
echo "driver loaded"
wifi_on
report
if ! wait_conn; then
  echo "RESULT: driver broke Wi-Fi"
  dmesg | grep -iE 'qca6490|wlan|cnss|vdev' | tail -40
  [ "$KEEP" = 1 ] || rollback
  exit 1
fi

echo "== wonder =="
if ! insmod "$WON"; then
  echo "WONDER insmod FAILED"
  dmesg | tail -25
  [ "$KEEP" = 1 ] || rollback
  exit 1
fi
sleep 3
echo "wonder loaded"
report
echo "phys: $(ls /sys/class/ieee80211/ 2>/dev/null | tr '\n' ' ')"
echo "links:"
ip link 2>/dev/null | grep -E 'wonder|wlan|aware' | head
echo "dmesg:"
dmesg | grep -iE 'wonder|wondertap|qca6490|vdev' | tail -50
echo "RESULT: driver+wonder loaded"
if [ "$KEEP" != 1 ]; then rollback; fi

#!/system/bin/sh
# Swap in a candidate qca_cld3_qca6490.ko, verify Wi-Fi, and roll back to the stock module.
# Usage: test-qca-driver.sh <candidate.ko> [keep]
# Run as root in init's mount namespace (so the bound NAN ini is visible):
#   su -c "nsenter -t 1 -m -- sh test-qca-driver.sh /data/local/tmp/inbound/qca-control.ko"
unset ASH_STANDALONE
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
CAND=$1; KEEP=${2:-0}
STOCK=/vendor_dlkm/lib/modules/qca_cld3_qca6490.ko
[ -f "$CAND" ] || { echo "missing candidate $CAND"; exit 1; }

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
status() { cmd wifi status 2>/dev/null | grep -m1 "Wifi is connected" || echo "not connected"; }
wait_conn() { n=60; while [ $n -gt 0 ]; do
  cmd wifi status 2>/dev/null | grep -q "Wifi is connected" && return 0
  n=$((n-1)); sleep 1
done; return 1; }
report() {
  echo "  wifi: $(status)"
  echo "  service: $(service check com.google.android.moseyservice.IMoseyService/default 2>&1 | head -1)"
  echo "  modules: $(grep -c '^qca6490 ' /proc/modules)"
}

echo "== candidate =="; strings -a "$CAND" | grep -m2 -E "^vermagic=|^name="
wifi_off
rmmod qca6490 || { echo "cannot unload stock"; wifi_on; exit 1; }
if ! insmod "$CAND"; then
  echo "insmod candidate FAILED: $(dmesg | tail -2 | tr '\n' ' ')"
  insmod "$STOCK"; wifi_on; report; exit 1
fi
echo "candidate loaded"
wifi_on
report
if wait_conn; then echo "RESULT: candidate works"; ok=1; else echo "RESULT: candidate broke Wi-Fi"; ok=0; fi

if [ "$KEEP" != 1 ] || [ "$ok" != 1 ]; then
  echo "== rollback to stock =="
  wifi_off; rmmod qca6490; insmod "$STOCK"; wifi_on; report
fi

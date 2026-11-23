#!/system/bin/sh
# Enable NAN in the qca6490 driver config with a bind-mounted ini, then reload the driver.
# The stock ini has no gEnableNanSupport; the driver defaults it off, which makes WifiAware attach
# fail with "Unable to send NAN Enable request". Run in init's mount namespace as root.
# Wi-Fi drops during the reload; USB stays. A reboot restores stock.
unset ASH_STANDALONE
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
V=/data/adb/s23us/nan; mkdir -p $V
INI=/vendor/etc/wifi/qca6490/WCNSS_qcom_cfg.ini
KO=/vendor_dlkm/lib/modules/qca_cld3_qca6490.ko

cp $INI $V/ini || exit 1
grep -q '^gEnableNanSupport=' $V/ini || sed -i '/^END$/i gEnableNanSupport=1' $V/ini
grep -q '^genable_nan_datapath=' $V/ini || sed -i '/^END$/i genable_nan_datapath=1' $V/ini
chmod 644 $V/ini; chcon u:object_r:vendor_configs_file:s0 $V/ini
mount | grep -q " $INI " || mount -o bind,ro $V/ini $INI || { echo "bind ini failed"; exit 1; }
echo "ini: $(grep -E 'gEnableNanSupport|genable_nan_datapath' $V/ini | tr '\n' ' ')"

cmd wifi set-wifi-enabled disabled
n=20; while [ $n -gt 0 ] && ! cmd wifi status | grep -q "Wifi is disabled"; do n=$((n-1)); sleep 1; done
stop wpa_supplicant; stop vendor.wifi_hal_legacy; stop vendor.wifi_hal_ext
n=20; while [ $n -gt 0 ] && [ "$(getprop init.svc.vendor.wifi_hal_legacy)" != stopped ]; do n=$((n-1)); sleep 1; done
sleep 2
rmmod qca6490 && echo "rmmod ok" || echo "rmmod FAILED"
n=5; while [ $n -gt 0 ] && grep -q '^qca6490 ' /proc/modules; do n=$((n-1)); sleep 1; done
insmod $KO && echo "insmod ok" || echo "insmod FAILED"
start vendor.wifi_hal_ext; start vendor.wifi_hal_legacy; start wpa_supplicant
cmd wifi set-wifi-enabled enabled
n=45; while [ $n -gt 0 ] && [ ! -e /sys/class/net/wlan0 ]; do n=$((n-1)); sleep 1; done
echo "wlan0=$([ -e /sys/class/net/wlan0 ] && echo up || echo missing)"
cmd wifi status | head -3

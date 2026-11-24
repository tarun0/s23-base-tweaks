#!/system/bin/sh
# Back to stock: Wi-Fi off, unload wonder + patched driver, load stock, Wi-Fi on.
cmd wifi set-wifi-enabled disabled; sleep 3
stop wpa_supplicant; stop vendor.wifi_hal_legacy; stop vendor.wifi_hal_ext; sleep 3
rmmod wonder; rmmod qca6490; insmod /vendor_dlkm/lib/modules/qca_cld3_qca6490.ko
start vendor.wifi_hal_ext; start vendor.wifi_hal_legacy; start wpa_supplicant; sleep 3
cmd wifi set-wifi-enabled enabled; sleep 15
grep -E "^(qca6490|wonder) " /proc/modules | cut -d" " -f1-2; cmd wifi status | head -1

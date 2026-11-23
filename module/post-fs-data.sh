# s23-us-tweaks: KernelSU post-fs-data. Runs after /data is mounted and before zygote starts, so
# PackageManager scans whatever we put into /system_ext as a real system app. On an S23 base
# (qca6490 stock Wi-Fi) AirDrop is Mosey-only: this mounts Google's Mosey app into /system_ext with a
# read-only RAM overlay, and PackageManager then sees it at boot with no framework restart.
# It runs only when "Auto apply on reboot" is on and airdrop is one of the saved picks, and only if
# the payload is already downloaded (a manual apply in tweaks.sh downloads it). Changes nothing else.
MODDIR=${0%/*}
V=/data/adb/s23us
[ -f "$V/autostart" ] || exit 0
grep -q airdrop "$V/choices" 2>/dev/null || exit 0
[ -f "$MODDIR/mosey.sh" ] || exit 0
unset ASH_STANDALONE
/system/bin/sh "$MODDIR/mosey.sh" mount

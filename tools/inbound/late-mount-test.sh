#!/system/bin/sh
# Simulate DFRoot's late load: unmount Mosey, start service.sh before post-fs-data, then let
# post-fs-data mount late. service.sh v1.0.2 should restart the framework once and start the daemon.
unset ASH_STANDALONE
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
pkill -f 'while true; do .*moseyrun' 2>/dev/null
pkill mosey_server 2>/dev/null
if [ -f /data/adb/s23us/mosey.sh ]; then
  sh /data/adb/s23us/mosey.sh unmount
else
  for p in /system_ext/bin/mosey_server /system_ext/lib64/libmosey_daemon_ffi.so /system_ext/priv-app/MoseyApp/MoseyApp.apk; do
    mount | grep -q " $p " && umount "$p"
  done
  for d in /system_ext/bin /system_ext/lib64 /system_ext/priv-app /system_ext/etc/permissions /system_ext/etc/sysconfig /system_ext/etc/vintf/manifest; do
    mount | grep -q " $d type overlay" && umount "$d"
  done
  mount | grep -q ' /dev/mosey_airdrop type tmpfs' && umount /dev/mosey_airdrop
fi
echo "mounts_after_unmount=$(mount | grep -c mosey_)"
echo "pm_path_after_unmount=$(pm path com.google.android.mosey 2>/dev/null | head -1)"
nsenter -t 1 -m -- setsid sh /data/adb/modules/mosey_airdrop/service.sh </dev/null >/dev/null 2>&1 &
sleep 3
nsenter -t 1 -m -- sh /data/adb/modules/mosey_airdrop/post-fs-data.sh
echo "mounts_after_post=$(mount | grep -c mosey_)"

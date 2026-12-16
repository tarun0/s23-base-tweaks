# S23 AirDrop (outbound part): KernelSU post-fs-data (after /data is mounted, before zygote/PackageManager).
# Mounts Google's Mosey app into /system_ext with a read-only RAM overlay, so PackageManager scans it
# as a real system app at boot. Nothing is written to a partition; /system_ext is stock again after a
# reboot without this module.
unset ASH_STANDALONE
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
MODDIR=${0%/*}
M=$MODDIR/mosey
D=/data/adb/s23_airdrop; L=$D/outbound.log
mkdir -p $D
OUTBOUND=1; [ -f $D/config ] && . $D/config
log()  { m="$(cut -d' ' -f1 /proc/uptime) $*"; echo "$m" >> $L; echo "mosey: $*" > /dev/kmsg; }
die()  { log "FAILED: $*"; exit 1; }
mounted() { mount | grep -q " $1 type $2"; }
bound()   { mount | grep -q " $1 "; }

[ "$OUTBOUND" = 1 ] || exit 0
bound /system_ext/bin && exit 0
# A firmware that already ships Mosey needs nothing mounted.
[ -f /system_ext/priv-app/MoseyApp/MoseyApp.apk ] && exit 0
[ -f $M/MoseyApp.apk ] && [ -f $M/mosey_server ] && [ -f $M/libmosey_daemon_ffi.so ] || die "module files missing"

T=/dev/s23_airdrop_mosey
mkdir -p $T; mounted $T tmpfs || mount -t tmpfs -o mode=755 s23_airdrop $T || die "tmpfs"
mkdir -p $T/bin $T/lib64 $T/priv-app/MoseyApp $T/perm $T/sysconfig $T/vintf
# Real copies in RAM, not binds from /data: a root-hiding denylist unmounts /data binds in Play services
# and Quick Share, which then read a 0-byte MoseyApp.apk. tmpfs is not nosuid, so mosey_server enters its domain.
cp $M/mosey_server $T/bin/; cp $M/libmosey_daemon_ffi.so $T/lib64/; cp $M/MoseyApp.apk $T/priv-app/MoseyApp/
cp $M/privapp-permissions-com.google.android.mosey.xml $T/perm/
cp $M/preinstalled-packages-com.google.android.mosey.xml $M/hiddenapi-allowlist-mosey.xml $T/sysconfig/
cp $M/manifest_mosey.xml $T/vintf/
chmod -R 755 $T; find $T -type f -exec chmod 644 {} +; chmod 755 $T/bin/mosey_server
chcon -R u:object_r:system_file:s0 $T
chcon u:object_r:system_lib_file:s0 $T/lib64 $T/lib64/libmosey_daemon_ffi.so
chcon u:object_r:mosey_server_exec:s0 $T/bin/mosey_server
for p in "bin /system_ext/bin" "lib64 /system_ext/lib64" "priv-app /system_ext/priv-app" \
         "perm /system_ext/etc/permissions" "sysconfig /system_ext/etc/sysconfig" "vintf /system_ext/etc/vintf/manifest"; do
  set -- $p
  mount -t overlay mosey_$1 -o ro,lowerdir=$T/$1:$2 $2 || die "overlay on $2"
done
# libvintf caches manifests on this file's mtime. Never restart servicemanager (checkpoint_commit_failed).
touch /apex/apex-info-list.xml
log "Mosey mounted into /system_ext"

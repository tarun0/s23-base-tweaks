#!/system/bin/sh
# Mosey-only AirDrop for the S23 base (qca6490 stock Wi-Fi).
#
# One UI 9's Quick Share (ShareLive) already contains the AirDrop UI and its CapabilitySource gate, and
# the firmware already defines the mosey_app / mosey_server_exec / mosey_service SELinux types. The only
# missing piece is Google's Mosey app, installed as a Google-signed system app. Mosey then uses BLE
# discovery and the phone's normal Wi-Fi link; the Wi-Fi driver, firmware and Wondertap/AWDL path are
# not touched.
#
#   mount    put Mosey into /system_ext with a read-only RAM overlay (idempotent).
#            Safe from post-fs-data, i.e. before PackageManager scans, so no framework restart is needed.
#   start    grant Mosey's permissions and keep mosey_server running (after boot / after apply).
#   status   what is mounted and running.
#   stop     stop the daemon (the mounts stay until a reboot or unmount).
#   unmount  take the overlay and binds off without a reboot.
#
# Nothing is written to a partition. A reboot returns /system_ext to stock.
unset ASH_STANDALONE
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
V=${S23US_STATE:-/data/adb/s23us}
A=$V/payload/airdrop
M=$A/mosey
L=$V/mosey.log
mkdir -p $V
log()  { m="$(cut -d' ' -f1 /proc/uptime) $*"; echo "$m" >> $L; echo "s23us: $*" > /dev/kmsg; }
fail() { log "FAILED: $*"; exit 1; }
mounted() { mount | grep -q " $1 type $2"; }
bound()   { mount | grep -q " $1 "; }
pbind() {
  if [ -n "$4" ]; then chmod 755 "$1"; else chmod 644 "$1"; fi
  chcon u:object_r:$3:s0 "$1"
  mount -o bind,ro "$1" "$2" || fail "bind $2"
  [ -n "$4" ] || return 0
  for bb in /data/adb/ksu/bin/busybox /data/adb/magisk/busybox; do
    [ -x $bb ] && { $bb mount -o remount,bind,ro,suid "$2"; break; }
  done
  grep " $2 " /proc/mounts | grep -q nosuid && { umount "$2"; fail "couldn't clear nosuid on $2"; }
  return 0
}

# 0 = mounted by us, 1 = already in place (ours or the firmware's), 2 = payload missing
mount_mosey() {
  bound /system_ext/bin && return 1
  [ -f /system_ext/priv-app/MoseyApp/MoseyApp.apk ] && return 1
  [ -f $M/MoseyApp.apk ] && [ -f $M/mosey_server ] && [ -f $M/libmosey_daemon_ffi.so ] || return 2
  T=/dev/s23us_mosey
  mkdir -p $T; mounted $T tmpfs || mount -t tmpfs -o mode=755 s23us_mosey $T || fail "tmpfs $T"
  mkdir -p $T/bin $T/lib64 $T/priv-app/MoseyApp $T/perm $T/sysconfig $T/vintf
  : > $T/bin/mosey_server; : > $T/lib64/libmosey_daemon_ffi.so; : > $T/priv-app/MoseyApp/MoseyApp.apk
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
    mount -t overlay s23us_$1 -o ro,lowerdir=$T/$1:$2 $2 || fail "overlay on $2"
  done
  pbind $M/mosey_server /system_ext/bin/mosey_server mosey_server_exec exec
  pbind $M/libmosey_daemon_ffi.so /system_ext/lib64/libmosey_daemon_ffi.so system_lib_file
  pbind $M/MoseyApp.apk /system_ext/priv-app/MoseyApp/MoseyApp.apk system_file
  log "Mosey in /system_ext (RAM overlay)"
  return 0
}

grant_perms() {
  for p in BLUETOOTH_SCAN BLUETOOTH_ADVERTISE NEARBY_WIFI_DEVICES ACCESS_FINE_LOCATION ACCESS_COARSE_LOCATION \
           ACCESS_BACKGROUND_LOCATION ACCESS_MEDIA_LOCATION ACCESS_LOCAL_NETWORK READ_MEDIA_VISUAL_USER_SELECTED; do
    pm grant --user 0 com.google.android.mosey android.permission.$p 2>/dev/null
  done
}

start_mosey() {
  n=300
  while [ $n -gt 0 ]; do
    [ "$(getprop sys.boot_completed)" = 1 ] && [ "$(getprop sys.user.0.ce_available)" = true ] && \
      pm path android >/dev/null 2>&1 && break
    n=$((n-1)); sleep 1
  done
  [ $n -gt 0 ] || fail "boot did not finish"
  grant_perms
  service check com.google.android.moseyservice.IMoseyService/default 2>/dev/null | grep -q ': found' && return 0
  command -v setsid >/dev/null || fail "setsid missing"
  # Run from init's mount namespace so the daemon sees the overlay's /system_ext, and detached so a
  # framework restart does not take it down. It is a lazy service: restart it if it exits.
  nsenter -t 1 -m -- setsid sh -c "while true; do $A/moseyrun; sleep 1; done" </dev/null >/dev/null 2>&1 &
  n=30; until service check com.google.android.moseyservice.IMoseyService/default 2>/dev/null | grep -q ': found'; do
    n=$((n-1)); [ $n = 0 ] && fail "IMoseyService did not register"; sleep 1
  done
  log "IMoseyService registered; Mosey AirDrop is up"
}

case "$1" in
  mount)   mount_mosey; rc=$?; [ $rc = 2 ] && log "mosey: payload missing in $M"; exit $rc ;;
  start)   start_mosey ;;
  status)
    echo "overlay:  $(bound /system_ext/bin && echo mounted || echo not mounted)"
    echo "package:  $(pm path com.google.android.mosey 2>/dev/null | head -1 || echo not scanned)"
    echo "service:  $(service check com.google.android.moseyservice.IMoseyService/default 2>&1 | head -1)"
    echo "daemon:   $(ps -A -o ARGS | grep -q '[m]osey_server' && echo running || echo stopped)"
    ;;
  stop)
    ps -A -o PID,ARGS | grep '[w]hile true; do .*moseyrun' | while read pid rest; do kill $pid; done
    pkill mosey_server; log "mosey: stopped" ;;
  unmount)
    for p in /system_ext/bin/mosey_server /system_ext/lib64/libmosey_daemon_ffi.so /system_ext/priv-app/MoseyApp/MoseyApp.apk; do
      bound $p && umount $p
    done
    for d in /system_ext/bin /system_ext/lib64 /system_ext/priv-app /system_ext/etc/permissions /system_ext/etc/sysconfig /system_ext/etc/vintf/manifest; do
      mounted $d overlay && umount $d
    done
    mounted /dev/s23us_mosey tmpfs && umount /dev/s23us_mosey
    log "mosey: unmounted" ;;
  *) echo "usage: mosey.sh mount|start|status|stop|unmount" >&2; exit 2 ;;
esac

# Mosey AirDrop: KernelSU late_start service. Grants Mosey's dangerous permissions and keeps
# mosey_server running (it is a lazy binder service that exits when idle). The app itself was already
# mounted by post-fs-data.sh before PackageManager started.
unset ASH_STANDALONE
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
MODDIR=${0%/*}
L=/data/adb/mosey.log
log() { m="$(cut -d' ' -f1 /proc/uptime) $*"; echo "$m" >> $L; echo "mosey: $*" > /dev/kmsg; }

START_MOUNTED=0
[ -f /system_ext/priv-app/MoseyApp/MoseyApp.apk ] && START_MOUNTED=1

n=600
until [ "$(getprop sys.boot_completed)" = 1 ] && [ "$(getprop sys.user.0.ce_available)" = true ] &&
      pm path android >/dev/null 2>&1; do
  n=$((n-1)); [ $n = 0 ] && exit 0; sleep 1
done

# DFRoot's soft reboot loads KernelSU late, so post-fs-data may mount Mosey after PackageManager
# already scanned /system_ext. Wait for the mount, and if it arrived late, restart the framework once
# so PMS rescans it (and drop the stale package_cache entry, like the repo's restart_framework).
n=90; while [ $n -gt 0 ] && [ ! -f /system_ext/priv-app/MoseyApp/MoseyApp.apk ]; do n=$((n-1)); sleep 1; done
[ -f /system_ext/priv-app/MoseyApp/MoseyApp.apk ] || { log "Mosey not mounted after wait; not starting"; exit 0; }
if [ "$START_MOUNTED" = 0 ] && [ ! -f /dev/mosey_fw_restarted ]; then
  touch /dev/mosey_fw_restarted
  log "Mosey mounted after service start; restarting the framework once"
  old=$(pidof system_server)
  setprop ctl.restart zygote
  n=150; until p=$(pidof system_server) && [ -n "$p" ] && [ "$p" != "$old" ] && pm path android >/dev/null 2>&1; do
    n=$((n-1)); [ $n = 0 ] && break; sleep 1
  done
  sleep 5
  for a in $(awk '$2 ~ /MoseyApp\.apk$/ {print $2}' /proc/mounts | sort -u); do
    d=${a%/*}; d=${d##*/}; rm -f /data/system/package_cache/*/$d-[0-9]*
  done
  log "framework back"
fi
# KernelSU/DFRoot can run service.sh more than once per boot, sometimes concurrently (late load).
# Serialize the start with an atomic /dev lock, then check for an existing loop.
if ! mkdir /dev/mosey_loop.lock 2>/dev/null; then
  log "another service.sh is starting the loop; not starting another"
  exit 0
fi
# /system/bin/ps: KernelSU runs this under busybox ash, whose ps lacks -A -o ARGS
if /system/bin/ps -A -o ARGS 2>/dev/null | grep -q '[w]hile true; do .*moseyrun'; then
  log "mosey_server loop already running; not starting another"
  exit 0
fi
for p in BLUETOOTH_SCAN BLUETOOTH_ADVERTISE NEARBY_WIFI_DEVICES ACCESS_FINE_LOCATION ACCESS_COARSE_LOCATION \
         ACCESS_BACKGROUND_LOCATION ACCESS_MEDIA_LOCATION ACCESS_LOCAL_NETWORK READ_MEDIA_VISUAL_USER_SELECTED; do
  pm grant --user 0 com.google.android.mosey android.permission.$p 2>/dev/null
done
nsenter -t 1 -m -- setsid sh -c "while true; do $MODDIR/moseyrun; sleep 1; done" </dev/null >/dev/null 2>&1 &
sleep 1
# keep the lock: /dev is per boot and the loop survives soft reboots, so one start per boot is right
log "mosey_server loop started"

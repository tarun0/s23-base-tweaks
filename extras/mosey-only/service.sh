# Mosey AirDrop: KernelSU late_start service. Grants Mosey's dangerous permissions and keeps
# mosey_server running (it is a lazy binder service that exits when idle). The app itself was already
# mounted by post-fs-data.sh before PackageManager started.
unset ASH_STANDALONE
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
MODDIR=${0%/*}
L=/data/adb/mosey.log
log() { m="$(cut -d' ' -f1 /proc/uptime) $*"; echo "$m" >> $L; echo "mosey: $*" > /dev/kmsg; }

n=600
until [ "$(getprop sys.boot_completed)" = 1 ] && [ "$(getprop sys.user.0.ce_available)" = true ] &&
      pm path android >/dev/null 2>&1; do
  n=$((n-1)); [ $n = 0 ] && exit 0; sleep 1
done
[ -f /system_ext/priv-app/MoseyApp/MoseyApp.apk ] || { log "Mosey not mounted; not starting"; exit 0; }
# KernelSU/DFRoot can run service.sh more than once per boot (late load). Keep exactly one loop.
if ps -A -o ARGS 2>/dev/null | grep -q '[w]hile true; do .*moseyrun'; then
  log "mosey_server loop already running; not starting another"
  exit 0
fi
for p in BLUETOOTH_SCAN BLUETOOTH_ADVERTISE NEARBY_WIFI_DEVICES ACCESS_FINE_LOCATION ACCESS_COARSE_LOCATION \
         ACCESS_BACKGROUND_LOCATION ACCESS_MEDIA_LOCATION ACCESS_LOCAL_NETWORK READ_MEDIA_VISUAL_USER_SELECTED; do
  pm grant --user 0 com.google.android.mosey android.permission.$p 2>/dev/null
done
nsenter -t 1 -m -- setsid sh -c "while true; do $MODDIR/moseyrun; sleep 1; done" </dev/null >/dev/null 2>&1 &
log "mosey_server loop started"

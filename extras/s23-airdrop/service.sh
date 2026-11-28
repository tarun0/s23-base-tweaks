# S23 AirDrop: KernelSU late_start service. Outbound part (Mosey), then the inbound guards. Grants Mosey's dangerous permissions and keeps
# mosey_server running (it is a lazy binder service that exits when idle). The app itself was already
# mounted by post-fs-data.sh before PackageManager started.
unset ASH_STANDALONE
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
MODDIR=${0%/*}
D=/data/adb/s23_airdrop; L=$D/outbound.log
mkdir -p $D
CFG=$D/config
OUTBOUND=1; INBOUND=0; [ -f $CFG ] && . $CFG
log() { m="$(cut -d' ' -f1 /proc/uptime) $*"; echo "$m" >> $L; echo "mosey: $*" > /dev/kmsg; }

outbound() {
  START_MOUNTED=0
  [ -f /system_ext/priv-app/MoseyApp/MoseyApp.apk ] && START_MOUNTED=1

  n=600
  until [ "$(getprop sys.boot_completed)" = 1 ] && [ "$(getprop sys.user.0.ce_available)" = true ] &&
        pm path android >/dev/null 2>&1; do
    n=$((n-1)); [ $n = 0 ] && return 0; sleep 1
  done

  # DFRoot's soft reboot loads KernelSU late, so post-fs-data may mount Mosey after PackageManager
  # already scanned /system_ext. Wait for the mount, and if it arrived late, restart the framework once
  # so PMS rescans it (and drop the stale package_cache entry, like the repo's restart_framework).
  n=90; while [ $n -gt 0 ] && [ ! -f /system_ext/priv-app/MoseyApp/MoseyApp.apk ]; do n=$((n-1)); sleep 1; done
  [ -f /system_ext/priv-app/MoseyApp/MoseyApp.apk ] || { log "Mosey not mounted after wait; not starting"; return 0; }
  if [ "$START_MOUNTED" = 0 ] && [ ! -f /dev/s23_airdrop_fw_restarted ]; then
    touch /dev/s23_airdrop_fw_restarted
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
  if ! mkdir /dev/s23_airdrop_loop.lock 2>/dev/null; then
    log "another service.sh is starting the loop; not starting another"
    return 0
  fi
  # /system/bin/ps: KernelSU runs this under busybox ash, whose ps lacks -A -o ARGS
  if /system/bin/ps -A -o ARGS 2>/dev/null | grep -q '[w]hile true; do .*moseyrun'; then
    log "mosey_server loop already running; not starting another"
    return 0
  fi
  # Play Store auto-updates Mosey into /data/app; the newer build (seen: 1.0.980159239) stalls every
  # AWDL upload with our mosey_server. Drop the update so the module's version runs.
  if ls -d /data/app/*/com.google.android.mosey-* >/dev/null 2>&1; then
    log "Mosey was updated by Play Store; removing the update: $(cmd package uninstall-system-updates com.google.android.mosey 2>&1 | tail -n 1)"
  fi
  for p in BLUETOOTH_SCAN BLUETOOTH_ADVERTISE NEARBY_WIFI_DEVICES ACCESS_FINE_LOCATION ACCESS_COARSE_LOCATION \
           ACCESS_BACKGROUND_LOCATION ACCESS_MEDIA_LOCATION ACCESS_LOCAL_NETWORK READ_MEDIA_VISUAL_USER_SELECTED; do
    pm grant --user 0 com.google.android.mosey android.permission.$p 2>/dev/null
  done
  nsenter -t 1 -m -- setsid sh -c "while true; do $MODDIR/moseyrun; sleep 1; done" </dev/null >/dev/null 2>&1 &
  sleep 1
  # keep the lock: /dev is per boot and the loop survives soft reboots, so one start per boot is right
  log "mosey_server loop started"
}

[ "$OUTBOUND" = 1 ] && outbound

# ---- inbound: guards, then inbound-apply.sh detached
[ "$INBOUND" = 1 ] || exit 0
if [ "$OUTBOUND" != 1 ]; then log "inbound: needs OUTBOUND=1; skipping inbound"; exit 0; fi
# kernel-log recorder for Wi-Fi firmware crashes (wifi-rescue.sh); once per boot
mkdir /dev/s23_airdrop_kmsg.lock 2>/dev/null &&
  nsenter -t 1 -m -- setsid sh $MODDIR/wifi-rescue.sh record </dev/null >/dev/null 2>&1 &
L=$D/inbound.log
# KernelSU/DFRoot can run service.sh twice per boot; one start per boot, lock kept for the boot.
mkdir /dev/s23_airdrop_inbound.lock 2>/dev/null || exit 0
if [ -f $D/inbound.attempt ]; then
  sed -i 's/^INBOUND=.*/INBOUND=0/' $CFG
  rm -f $D/inbound.attempt $D/inbound.ok
  echo "$(cut -d' ' -f1 /proc/uptime) previous apply never reached ok; INBOUND set to 0 to avoid a boot loop (re-enable in the WebUI)" >> $L
  echo "s23_airdrop: inbound disabled by boot-loop guard" > /dev/kmsg
  exit 0
fi
rm -f $D/inbound.ok
touch $D/inbound.attempt
echo "$(cut -d' ' -f1 /proc/uptime) enabled; launching apply" >> $L
nsenter -t 1 -m -- setsid sh $MODDIR/inbound-apply.sh </dev/null >/dev/null 2>&1 &

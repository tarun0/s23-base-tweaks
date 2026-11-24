# S23 AirDrop (inbound): watcher loop (1 s). Brings mon0 up while a Mosey session (wondertap0) exists.
# Never unloads any module.
unset ASH_STANDALONE
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
MODDIR=${0%/*}; S=/data/adb/s23_airdrop; L=$S/inbound.log; T=$MODDIR/nl80211tool
log() { echo "$(cut -d' ' -f1 /proc/uptime) $*" >> $L; }
[ "$(cat $L 2>/dev/null | wc -c)" -gt 262144 ] && mv -f $L $L.1
MON_FREQ=5745; [ -f $S/config ] && . $S/config
SVC=com.google.android.mosey/.ExternalSharingService
PERMS="BLUETOOTH_SCAN BLUETOOTH_ADVERTISE NEARBY_WIFI_DEVICES ACCESS_FINE_LOCATION ACCESS_COARSE_LOCATION ACCESS_BACKGROUND_LOCATION ACCESS_MEDIA_LOCATION ACCESS_LOCAL_NETWORK READ_MEDIA_VISUAL_USER_SELECTED"
i=0; last=
state() { [ "$last" = "$1" ] || { last=$1; log "$1"; }; }
while true; do
  # Play Store silently updates Mosey into /data/app; that build (seen: 1.0.980159239) stalls every AWDL
  # upload. The module's copy in /system_ext is the known-good one, so drop the update as soon as it lands.
  if ls -d /data/app/*/com.google.android.mosey-* >/dev/null 2>&1; then
    cmd package uninstall-system-updates com.google.android.mosey >/dev/null 2>&1
    for p in $PERMS; do pm grant --user 0 com.google.android.mosey android.permission.$p 2>/dev/null; done
    log "Mosey Play Store update removed, permissions re-granted"
  fi
  has_wt=0; ip link show wondertap0 >/dev/null 2>&1 && has_wt=1
  has_mon=0; ip link show mon0 >/dev/null 2>&1 && has_mon=1
  # mon0 for every Mosey session (send to iPhones needs it too); the driver keeps the STA up
  # (qca6490 param mon_keep_sta=1), so the router link survives.
  if [ $has_wt = 1 ] && [ $has_mon = 0 ]; then
    phy=$(cat /sys/class/net/wlan0/phy80211/index 2>/dev/null)
    if [ -z "$phy" ]; then state "wondertap0 up but wlan0 phy missing"
    elif ! $T addmon "$phy" mon0 otherbss; then state "addmon failed"
    else
      ip link set mon0 up
      echo "$MON_FREQ 0" > /sys/class/net/mon0/monitor_mode_channel || log "set channel $MON_FREQ failed"
      echo mon0 > /sys/module/wonder/parameters/rxbridge || log "bridge attach failed"
      state "session: mon0 up on $MON_FREQ, bridged"
    fi
  elif [ $has_wt = 0 ] && [ $has_mon = 1 ]; then
    ip link set mon0 down; $T del mon0
    state "session ended: mon0 removed"
  fi
  i=$((i+1))
  if [ $((i % 20)) = 0 ]; then
    if [ ! -d /system_ext/priv-app/MoseyApp ]; then
      state "Mosey app not mounted (outbound disabled?)"
    elif ! dumpsys activity services com.google.android.mosey 2>/dev/null | grep -q 'startRequested=true'; then
      # only uid 1000 may start it (needs ACCESS_NEARBY_SHARE_API, no background limits)
      r=$(su 1000 -c "am start-service --user 0 -n $SVC" 2>&1 | grep -E 'Error' | head -n 1)
      state "mosey keep-alive: ${r:-started}"
    fi
  fi
  sleep 1
done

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
i=0; last=; heal=0; lastc=0; lastd=-600; dint=600; frag=0
# free blocks of 64 KB or larger (buddy order >= 4) that the driver can use: CMA is reserved for camera/display
# buffers and holds most large free blocks on this phone, so /proc/buddyinfo (which includes it) overstates
bigfree() { awk '/zone +Normal, type +(Unmovable|Movable|Reclaimable) / {n++; for (k=11; k<=NF; k++) s+=$k} END {if (n) print s+0}' /proc/pagetypeinfo 2>/dev/null; }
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
  [ $has_wt = 0 ] && heal=0   # retries are per session
  if [ $has_wt = 1 ] && [ $has_mon = 0 ]; then
    phy=$(cat /sys/class/net/wlan0/phy80211/index 2>/dev/null)
    if [ -z "$phy" ]; then state "wondertap0 up but wlan0 phy missing"
    elif ! $T addmon "$phy" mon0 otherbss; then state "addmon failed"
    else
      ip link set mon0 up
      if [ ! -e /sys/class/net/mon0/monitor_mode_channel ]; then
        # the driver failed to allocate mon0's vdev (fragmented memory: "DP VDEV memory allocation failed");
        # the netdev exists but receives nothing. Compact memory and let the next tick rebuild it.
        if [ $heal -lt 3 ]; then
          heal=$((heal+1))
          ip link set mon0 down; $T del mon0
          echo 1 > /proc/sys/vm/compact_memory 2>/dev/null
          log "mon0 came up dead (driver allocation failed); compacted memory, retry $heal/3"
        else state "mon0 dead after 3 retries: memory too fragmented, reboot"; fi   # left in place: no retry loop
      else
        heal=0
        echo "$MON_FREQ 0" > /sys/class/net/mon0/monitor_mode_channel || log "set channel $MON_FREQ failed"
        echo mon0 > /sys/module/wonder/parameters/rxbridge || log "bridge attach failed"
        state "session: mon0 up on $MON_FREQ, bridged"
      fi
    fi
  elif [ $has_wt = 0 ] && [ $has_mon = 1 ]; then
    ip link set mon0 down; $T del mon0; heal=0
    state "session ended: mon0 removed"
  fi
  i=$((i+1))
  if [ $((i % 20)) = 0 ]; then
    # The patched driver needs a 64 KB contiguous block (buddy order 4) for every new interface (hotspot,
    # Wi-Fi on, mon0). After hours of uptime none is left and those fail ("page allocation failure:
    # order:4" in dp_vdev_attach_wifi3). Compact while fewer than 8 are free: at most every 5 min,
    # or every minute while none is left (a full pass costs ~0.1-1 s CPU). The kernel's own proactive compaction (set in
    # inbound-apply.sh) does most of the work.
    big=$(bigfree)
    now=$(cut -d. -f1 /proc/uptime)
    [ "${big:-0}" -ge 8 ] && { frag=0; dint=600; }   # recovered on its own
    if [ "${big:-8}" -lt 8 ] && [ $((now - lastc)) -ge $([ "$big" = 0 ] && echo 60 || echo 300) ]; then
      lastc=$now
      echo 1 > /proc/sys/vm/compact_memory 2>/dev/null
      big2=$(bigfree)
      # Compaction can't make free blocks when almost nothing is free (seen 2026-11-28: 230 MB free, swap full,
      # 0 -> 0 all day). Dropping the clean caches (3: also dentries/inodes, which sit in unmovable blocks)
      # gave 0 -> 1764 and the hotspot started. Re-reading files costs: every 10 min at most, doubling up to
      # 1 h while a drop doesn't help; never during a session (sync could stall the receive and mon0).
      if [ "${big2:-0}" -lt 8 ] && [ $has_mon = 0 ] && [ $((now - lastd)) -ge $dint ]; then
        lastd=$now; sync; echo 3 > /proc/sys/vm/drop_caches 2>/dev/null
        echo 1 > /proc/sys/vm/compact_memory 2>/dev/null; big2=$(bigfree)
        log "dropped file cache: free 64 KB blocks $big -> $big2"
        [ "${big2:-0}" -lt 8 ] && { dint=$((dint * 2)); [ $dint -gt 3600 ] && dint=3600; }
      fi
      # log only on the change to "still fragmented", not on every pass
      if [ "${big2:-0}" -lt 8 ]; then
        [ $frag = 0 ] && log "memory still fragmented after compaction ($big -> $big2 free 64 KB blocks); hotspot/Wi-Fi start may fail"
        frag=1
      else frag=0; fi
    fi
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

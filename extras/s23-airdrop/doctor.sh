# S23 AirDrop doctor: check the failure modes seen on this port and repair the safe ones.
#   doctor.sh          check only
#   doctor.sh fix      check, then repair what can be repaired at runtime (no reboot, nothing persistent)
#   doctor.sh gms      also restart Play services (unsticks Nearby Share when Quick Share finds nobody)
# Output: one line per check, "OK", "WARN", "FIXED" or "FAIL", then what to do.
unset ASH_STANDALONE
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
MODDIR=${0%/*}; S=/data/adb/s23_airdrop; T=$MODDIR/nl80211tool
P=/sys/module/qca6490/parameters
FIX=0; GMS=0; for a in "$@"; do case $a in fix) FIX=1;; gms) FIX=1; GMS=1;; esac; done
INBOUND=0; MON_FREQ=5745; [ -f $S/config ] && . $S/config
PERMS="BLUETOOTH_SCAN BLUETOOTH_ADVERTISE NEARBY_WIFI_DEVICES ACCESS_FINE_LOCATION ACCESS_COARSE_LOCATION ACCESS_BACKGROUND_LOCATION ACCESS_MEDIA_LOCATION ACCESS_LOCAL_NETWORK READ_MEDIA_VISUAL_USER_SELECTED"
bad=0
ok()   { echo "OK    $*"; }
warn() { echo "WARN  $*"; }
fail() { echo "FAIL  $*"; bad=$((bad+1)); }
fixed(){ echo "FIXED $*"; echo "$(cut -d' ' -f1 /proc/uptime) doctor: $*" >> $S/inbound.log; }
rx() { cat /sys/class/net/$1/statistics/rx_packets 2>/dev/null || echo 0; }
# free blocks of 64 KB or larger (buddy order >= 4) that the driver can use: CMA is reserved for camera/display
# buffers and holds most large free blocks on this phone, so /proc/buddyinfo (which includes it) overstates
bigfree() { awk '/zone +Normal, type +(Unmovable|Movable|Reclaimable) / {n++; for (k=11; k<=NF; k++) s+=$k} END {if (n) print s+0}' /proc/pagetypeinfo 2>/dev/null; }
compact() { echo 1 > /proc/sys/vm/compact_memory 2>/dev/null; sleep 2; }

echo "S23 AirDrop doctor ($(sed -n 's/^version=//p' $MODDIR/module.prop), up $(cut -d. -f1 /proc/uptime) s)"

# --- outbound ---
if [ -f /system_ext/priv-app/MoseyApp/MoseyApp.apk ]; then ok "Mosey app mounted"
else fail "Mosey app not mounted: turn outbound on in the WebUI and reboot"; fi

if ls -d /data/app/*/com.google.android.mosey-* >/dev/null 2>&1; then
  if [ $FIX = 1 ]; then
    cmd package uninstall-system-updates com.google.android.mosey >/dev/null 2>&1
    for p in $PERMS; do pm grant --user 0 com.google.android.mosey android.permission.$p 2>/dev/null; done
    fixed "removed a Play Store update of Mosey (it stalls every AWDL upload) and re-granted permissions"
  else fail "Play Store has updated Mosey: every AWDL upload will stall. Run Check & fix"; fi
else ok "Mosey is the module's own version (no Play Store update)"; fi

pidof mosey_server >/dev/null && ok "mosey_server running" || warn "mosey_server not running (normal when idle; it starts on demand)"

loc=$(settings get secure location_mode 2>/dev/null)
case $loc in 0) fail "Location is off: Mosey never starts the radio. Turn Location on";; ''|null) warn "could not read the Location setting";; *) ok "Location on";; esac

# --- inbound / AWDL radio ---
# this boot only: stamps restart at each boot, and a last stamp later than the current uptime means the
# whole tail is from an earlier boot (with inbound off nothing writes the log, so no reset is seen)
ab=$(awk -v now="$(cut -d' ' -f1 /proc/uptime)" '{ if ($1+0 < p) a=""; p=$1+0; if (/ABORT|never reached ok/) a=$0 }
  END { if (p > now+0) a=""; print a }' $S/inbound.log 2>/dev/null)
# service.sh makes this RAM-only lock on every boot that tries inbound, before an abort can be logged;
# without it the last ABORT in the log belongs to an earlier boot
[ -d /dev/s23_airdrop_inbound.lock ] || ab=
if [ -n "$ab" ] && [ "$INBOUND" != 1 ]; then
  fail "inbound apply failed this boot and switched itself off ($ab). Turn Receive back on in the WebUI and do one clean full reboot"
elif [ -n "$ab" ]; then
  warn "an inbound apply failed earlier this boot ($ab); if things misbehave, do one clean full reboot"
fi
if [ "$INBOUND" != 1 ]; then
  warn "Receive (inbound) is off: iPhones can't be reached; Macs only over the same Wi-Fi"
else
  if [ -f $P/passthru_rx_filter ] && [ -d /sys/module/wonder ]; then ok "patched Wi-Fi driver and wonder loaded"
  elif [ -f $S/inbound.attempt ]; then warn "inbound apply still running or not started yet (after DFRoot); check again in a minute"
  else fail "patched driver not loaded this boot: reboot (wait ~60 s before DFRoot). Last log: $(tail -n 1 $S/inbound.log)"; fi

  if [ -f $P/passthru_amsdu_max ] && [ "$(cat $P/passthru_amsdu_max)" != 1 ]; then
    if [ $FIX = 1 ]; then echo 1 > $P/passthru_amsdu_max; fixed "turned off TX batching (Macs reject our A-MSDU frames)"
    else fail "TX batching is on (passthru_amsdu_max=$(cat $P/passthru_amsdu_max)); Macs reject it. Run Check & fix"; fi
  fi

  f=$(bigfree)
  if [ -z "$f" ]; then warn "memory: can't read /proc/pagetypeinfo"
  elif [ "$f" -lt 8 ]; then
    # compaction alone can't help when almost nothing is free; then drop the clean caches and compact again
    if [ $FIX = 1 ]; then compact
      [ "$(bigfree)" -ge 8 ] || ip link show mon0 >/dev/null 2>&1 || { sync; echo 3 > /proc/sys/vm/drop_caches; compact; } 2>/dev/null
      f2=$(bigfree); fixed "freed memory: large free blocks $f -> $f2"
      [ "${f2:-0}" -lt 8 ] && warn "memory still fragmented; if mon0 fails, reboot"
    else warn "memory is fragmented ($f free blocks >= 64 KB); the driver may fail to start the hotspot, Wi-Fi or mon0. Run Check & fix"; fi
  else ok "memory: $f free blocks >= 64 KB"; fi

  freq=$(cmd wifi status 2>/dev/null | grep -o 'Frequency: [0-9]*' | grep -o '[0-9]*' | head -n 1)
  case $freq in 24*) warn "phone Wi-Fi is on 2.4 GHz ($freq MHz): the monitor then hears nothing. Use 5 GHz Wi-Fi or none";; esac

  if ip link show wondertap0 >/dev/null 2>&1; then
    # a Mosey session is open (Quick Share is sending or receiving)
    if ! ip link show mon0 >/dev/null 2>&1; then
      warn "session open but mon0 not up yet (the watcher adds it within ~1 s)"
    elif [ ! -e /sys/class/net/mon0/monitor_mode_channel ] && sleep 2 && [ ! -e /sys/class/net/mon0/monitor_mode_channel ]; then
      # rechecked after 2 s: the watcher may be between addmon and bringing mon0 up
      if [ $FIX = 1 ]; then
        compact; ip link set mon0 down; $T del mon0 >/dev/null; sleep 4
        if [ -e /sys/class/net/mon0/monitor_mode_channel ]; then fixed "mon0 was dead (driver memory allocation failed); rebuilt it"
        elif ! ip link show wondertap0 >/dev/null 2>&1; then warn "the Quick Share session ended during the rebuild; open Quick Share and check again"
        else fail "mon0 still dead after a rebuild: reboot (memory too fragmented)"; fi
      else fail "mon0 is dead (the driver failed to allocate it): nothing is received. Run Check & fix"; fi
    else
      a=$(rx mon0); sleep 3; b=$(rx mon0)
      [ "$b" -gt "$a" ] && ok "mon0 receiving ($((b - a)) frames in 3 s)" \
        || fail "mon0 received 0 frames in 3 s: wrong channel or no Apple device nearby with AirDrop on"
    fi
    [ -f $P/passthru_rawtx_failed ] && echo "      tx: sent=$(cat $P/passthru_rawtx_sent) failed=$(cat $P/passthru_rawtx_failed) retried=$(cat $P/passthru_rawtx_retried 2>/dev/null)"
  else
    ok "no Mosey session open (open Quick Share to start one, then check again for radio checks)"
  fi
fi

# --- Wi-Fi / hotspot (patched driver after a firmware crash) ---
w=$(sh $MODDIR/wifi-rescue.sh 2>/dev/null); wr=$?
case $wr in
  0) ok "Wi-Fi driver: $(echo "$w" | tail -n 1 | sed 's/^[A-Z]* *//')";;
  2) fail "Wi-Fi and hotspot are stuck after a Wi-Fi firmware crash: use Fix Wi-Fi & hotspot (WebUI) or the Action button";;
  3) ok "Wi-Fi is off; the driver is not stuck";;
  *) warn "Wi-Fi driver check: $(echo "$w" | tail -n 1)";;
esac

# --- Play services Nearby Share ---
if [ $GMS = 1 ]; then
  am force-stop com.google.android.gms; sleep 3
  fixed "restarted Play services (close and reopen Quick Share now)"
else
  echo "INFO  if Quick Share finds no Apple device although everything above is OK, Nearby Share in Play services"
  echo "      may be stuck: use Restart Play services (it restarts by itself in seconds)"
fi

echo
[ $bad = 0 ] && echo "No blocking problems found." || echo "$bad problem(s) need attention."
echo "Other things to check: Apple device on AirDrop 'Everyone', unlocked and near; Quick Share visibility 'Everyone';"
echo "share files from My Files or a file manager (Gallery videos fail with the module's Mosey)."

# S23 AirDrop Wi-Fi rescue: bring Wi-Fi/hotspot back without a reboot after the Wi-Fi firmware crashed and the
# recovery got stuck (Wi-Fi won't turn on; kernel log "is_driver_recovering 1").
#   wifi-rescue.sh         check only. Exit 0 healthy, 2 stuck, 3 Wi-Fi off but not stuck, 1 error
#   wifi-rescue.sh start   repair: runs "fix" detached (closing the WebUI/Action screen must not stop it
#                          half-way), waits up to 5 min and prints its log (WebUI button, Action button)
#   wifi-rescue.sh fix     the repair itself
# Changes nothing persistent. Logs to /data/adb/s23_airdrop/wifi-rescue.log (lines tagged [run id]).
#
# What goes wrong (seen 2026-11-25/26/27 with the patched inbound driver, after ~1 day of uptime):
#  1. firmware crash -> cnss2 recovery -> the host driver's reinit needs large contiguous memory
#     (order 4-5) -> fails on fragmented memory -> cnss2 powers the chip off but leaves its recovery flag
#     set and the host driver locked in its SSR transition. Every later attempt is refused.
#  2. a driver unload after an AirDrop session hangs in cfg80211 wiphy_unregister(): opencount leaked
#     below zero (seen -2), so it never reaches 0.
# Steps, each only when its state is seen:
#  A  free large blocks (drop caches + compact)
#  B  wifikick mode=0: clear the stuck flag, restart the recovery, wait for the firmware, re-init the host
#     driver (cnss2 skips that on this path)
#  C  only if something was stuck and Wi-Fi still won't start: unload + reload the driver (wifikick mode=2
#     if the unload hangs on the leaked opencount; one more memory-free + reload if the probe hits ENOMEM)
unset ASH_STANDALONE
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
MODDIR=${0%/*}; S=/data/adb/s23_airdrop; mkdir -p $S; L=$S/wifi-rescue.log
KO=$MODDIR/ko/wifikick.ko
AD=$MODDIR
STOCK=/vendor_dlkm/lib/modules/qca_cld3_qca6490.ko
LOCK=/dev/s23_airdrop_wifi.lock
if [ "$1" = record ]; then
  # Keep the Wi-Fi driver's kernel lines in wifi-kmsg.log (+ .1, 1 MB each). The kernel log only holds
  # ~60 s on this phone (display driver spam), so a firmware crash's lines are otherwise gone in a minute.
  # Toybox dmesg/grep: KernelSU's busybox has neither dmesg -w nor grep --line-buffered.
  F=$S/wifi-kmsg.log; [ -f $F ] && mv -f $F $F.1
  P='cnss|qca6490|hdd|wlan|mhi|wonder|wifikick|page allocation|order:[4-9]|recover'
  while true; do   # one long-lived pipeline; restarts (and replays the ring) only if dmesg dies
    dmesg -w 2>/dev/null | grep --line-buffered -v msm_drm | grep --line-buffered -iE "$P" |
      awk -v f=$F 'BEGIN { n = 0 } { print >> f; fflush(f); n += length($0) + 1
        if (n > 1048576) { close(f); system("mv -f " f " " f ".1"); n = 0 } }'
    sleep 5
  done
fi
if [ "$1" = start ]; then
  [ "$(cat $L 2>/dev/null | wc -c)" -gt 262144 ] && mv -f $L $L.1   # rotate here: b must stay valid
  touch $L; b=$(($(wc -l < $L) + 1))
  nsenter -t 1 -m -- setsid sh $MODDIR/wifi-rescue.sh fix $$ </dev/null >/dev/null 2>&1 &
  # each run's lines carry its id ($$ of this start), so two runs never end each other's view
  n=0; while [ $n -lt 300 ]; do sleep 1; n=$((n+1)); tail -n +$b $L | grep -q "^== end $$\$" && break; done
  tail -n +$b $L | grep " \[$$\] " | cut -d' ' -f3-
  [ $n -ge 300 ] && echo "(still running; its log: $L)"
  exit 0
fi
FIX=0; [ "$1" = fix ] && FIX=1; RID=${2:-0}
say() { echo "$*" 2>/dev/null; [ $FIX = 1 ] && echo "$(cut -d' ' -f1 /proc/uptime) [$RID] $*" >> $L; return 0; }
endrun() { echo "== end $RID" >> $L; }
# lock: a file holding the owner's pid, created with O_EXCL (noclobber); stale if that pid is gone
lock_held() { op=$(cat $LOCK 2>/dev/null); [ -n "$op" ] && kill -0 "$op" 2>/dev/null; }
take_lock() { ( set -C; echo $$ > $LOCK ) 2>/dev/null && return 0
  lock_held && return 1; rm -f $LOCK; ( set -C; echo $$ > $LOCK ) 2>/dev/null; }
OWN=0   # only the repair takes the lock and ends its run with "== end <id>" (start waits for it)
if [ $FIX = 1 ]; then
  take_lock || { say "FAIL  a Wi-Fi rescue is already running"; endrun; exit 1; }
  OWN=1
  # never during the boot-time driver swap (inbound-apply.sh turns Wi-Fi off and swaps the driver)
  if [ -f $S/inbound.attempt ] && [ ! -f $S/inbound.ok ]; then
    say "INFO  the boot-time Wi-Fi driver swap is still running; try again in a minute"; exit 0
  fi
elif lock_held; then echo "INFO  a Wi-Fi rescue is running"; exit 0; fi
DBG=0; [ -r /sys/kernel/debug/cnss/stats ] || { mount -t debugfs none /sys/kernel/debug 2>/dev/null && DBG=1; }
kp=; wp=
cleanup() {
  [ -n "$kp" ] && kill $kp 2>/dev/null
  [ -n "$K" ] && [ -f "$K.raw" ] && { grep -v msm_drm "$K.raw" > "$K"; rm -f "$K.raw"; }
  [ -n "$wp" ] && kill -CONT $wp 2>/dev/null
  [ $DBG = 1 ] && umount /sys/kernel/debug 2>/dev/null
  [ $OWN = 1 ] && { rm -f $LOCK; endrun; }
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

state() { sed -n 's/^State: \(0x[0-9a-f]*\).*/\1/p' /sys/kernel/debug/cnss/stats 2>/dev/null; }
bit() { [ -n "$1" ] && [ $(( ($1 >> $2) & 1 )) = 1 ]; }   # bit <state> <n> (cnss2 enum cnss_driver_state)
stuck() { bit "$1" 9 && bit "$1" 8 && ! bit "$1" 0 && ! bit "$1" 2; }   # RECOVERY+PROBED, no QMI/FW_READY
modst() { grep "^qca6490 " /proc/modules | cut -d' ' -f3,5; }
unloading() { grep -q '^qca6490 .*Unloading' /proc/modules; }
kick() { s=$(state); [ -n "$s" ] || return 1; insmod $KO expect=$s mode=$1 dry=0; r=$?; rmmod wifikick 2>/dev/null; return $r; }
freemem() { sync; echo 3 > /proc/sys/vm/drop_caches; echo 1 > /proc/sys/vm/compact_memory; sleep 1
  say "memory (free blocks by size, 4 KB .. 4 MB): $(grep Normal /proc/buddyinfo | tr -s ' ' | cut -d' ' -f5-)"; }
wifi_on() {
  start vendor.wifi_hal_ext; start vendor.wifi_hal_legacy; start wpa_supplicant; sleep 2
  n=10; while [ $n -gt 0 ] && ! cmd wifi status 2>/dev/null | grep -q "Wifi is enabled"; do
    cmd wifi set-wifi-enabled enabled; n=$((n-1)); sleep 2; done
  cmd wifi status 2>/dev/null | grep -q "Wifi is enabled"
}
wlan_up() { n=30; while [ $n -gt 0 ] && [ ! -e /sys/class/net/wlan0 ]; do n=$((n-1)); sleep 1; done; [ -e /sys/class/net/wlan0 ]; }
load_driver() {   # the driver that was running (patched + wonder, or stock); one ENOMEM retry
  P=$STOCK; A=; [ $PATCHED = 1 ] && [ -f $AD/ko/qca6490-inbound.ko ] && { P=$AD/ko/qca6490-inbound.ko; A="passthru_rx_filter=0 passthru_amsdu_max=1"; }
  for try in 1 2; do
    insmod $P $A || { [ $P = $STOCK ] || { say "WARN  patched driver did not load; loading stock"; P=$STOCK; A=; continue; }; say "FAIL  could not load any Wi-Fi driver"; return 1; }
    wlan_up && break
    say "WARN  driver loaded but did not start (probe failed, likely memory: $(state)); retrying"
    rmmod qca6490 || { say "FAIL  could not unload the driver for a retry ($(modst))"; return 1; }; freemem
  done
  wlan_up || { say "FAIL  Wi-Fi driver did not start"; return 1; }
  [ $P = $STOCK ] || insmod $AD/ko/wonder.ko 2>/dev/null || say "WARN  wonder did not load (AirDrop receive off until reboot)"
}

PATCHED=0; [ -f /sys/module/qca6490/parameters/passthru_rx_filter ] && PATCHED=1
st=$(state)
[ -n "$st" ] || { say "FAIL  cannot read the Wi-Fi platform driver state (debugfs)"; exit 1; }
say "state $st; driver qca6490: $(modst); $(cmd wifi status 2>/dev/null | head -n 1)"
WAS=0
if stuck "$st"; then WAS=1; say "STUCK the firmware crashed and its recovery never finished (Wi-Fi and hotspot refuse to start)"
elif unloading; then WAS=1; say "STUCK a Wi-Fi driver unload is hanging"
elif cmd wifi status 2>/dev/null | grep -q "Wifi is enabled"; then say "OK    Wi-Fi is on; nothing to rescue"; exit 0
else say "INFO  Wi-Fi is off but the driver is not stuck; the fix only turns Wi-Fi on"; fi
if [ $FIX = 0 ]; then
  [ $WAS = 1 ] && { say "      use Fix Wi-Fi & hotspot in the WebUI, or the Action button"; exit 2; }
  exit 3
fi

K=$S/wifi-rescue-kmsg-$(date +%m%d-%H%M%S).log
dmesg -w > $K.raw 2>/dev/null & kp=$!
ls -t $S/wifi-rescue-kmsg-*.log 2>/dev/null | tail -n +6 | xargs rm -f 2>/dev/null   # keep the last 5

if [ $WAS = 0 ]; then
  wifi_on && say "OK    Wi-Fi turned on" || say "FAIL  Wi-Fi did not turn on (state $(state)); not stuck, so nothing was reloaded"
  exit 0
fi

freemem
if stuck "$(state)"; then
  if kick 0; then say "firmware back and Wi-Fi driver re-initialised"
  else say "WARN  restart/re-init did not complete (state $(state); see $K)"; fi
fi
if ! unloading && wifi_on; then
  n=30; while [ $n -gt 0 ] && ! cmd wifi status 2>/dev/null | grep -q "Wifi is connected"; do n=$((n-1)); sleep 1; done
  say "OK    $(cmd wifi status 2>/dev/null | grep -m1 -E 'connected|enabled')"; exit 0
fi

# reload. Never during an AirDrop session; the AirDrop watcher is paused meanwhile (it re-adds mon0).
if ip link show wondertap0 >/dev/null 2>&1; then say "FAIL  an AirDrop (Quick Share) session is open; close it and try again"; exit 1; fi
say "Wi-Fi still won't start; reloading the driver"
wp=$(pgrep -f 's23_airdrop/inbound-watch.sh' | head -n 1); [ -n "$wp" ] && kill -STOP $wp
cmd wifi set-wifi-enabled disabled
stop wpa_supplicant; stop vendor.wifi_hal_legacy; stop vendor.wifi_hal_ext; sleep 2
ip link show mon0 >/dev/null 2>&1 && { ip link set mon0 down; $AD/nl80211tool del mon0; }
[ -d /sys/module/wonder ] && { rmmod wonder || say "WARN  rmmod wonder failed"; }
if grep -q '^qca6490 .*Live' /proc/modules; then
  rmmod qca6490 & rp=$!
  sleep 3
  if ! kill -0 $rp 2>/dev/null; then wait $rp || say "WARN  rmmod qca6490 failed at once ($(modst))"; fi
fi
n=20; while [ $n -gt 0 ] && unloading; do n=$((n-1)); sleep 1; done
if unloading; then
  say "unload is hanging; fixing the leaked interface count"
  kick 2 || say "WARN  wifikick mode 2 refused (see $K)"
  n=20; while [ $n -gt 0 ] && unloading; do n=$((n-1)); sleep 1; done
fi
grep -q '^qca6490 ' /proc/modules && { say "FAIL  the Wi-Fi driver could not be unloaded ($(modst)); a reboot is needed"; exit 1; }
freemem
load_driver || exit 1
if wifi_on; then
  n=30; while [ $n -gt 0 ] && ! cmd wifi status 2>/dev/null | grep -q "Wifi is connected"; do n=$((n-1)); sleep 1; done
  say "OK    $(cmd wifi status 2>/dev/null | grep -m1 -E 'connected|enabled')"; exit 0
fi
say "FAIL  Wi-Fi still won't start (state $(state); see $K); a reboot is needed"; exit 1

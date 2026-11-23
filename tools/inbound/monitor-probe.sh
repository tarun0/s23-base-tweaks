#!/system/bin/sh
# Run on the phone as root: probe the stock monitor interface.
#  - can a monitor interface be created?
#  - can it be tuned to ch 6 / ch 149 while DOWN, and does the tune stick after UP?
#  - can it inject a probe request and receive frames?
# Leaves the phone without mon0 at the end; Wi-Fi may need a toggle afterwards.
unset ASH_STANDALONE
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
D=/data/local/tmp/inbound
T=$D/nl80211tool; I=$D/inject
[ -x $T ] && [ -x $I ] || { echo "missing tools in $D"; exit 1; }

PHY=$(ls /sys/class/ieee80211 2>/dev/null | sed -n 's/^phy//p' | head -1); PHY=${PHY:-0}
$T del mon0 2>/dev/null
if ! $T addmon $PHY mon0; then echo "addmon $PHY: FAILED"; exit 1; fi
echo "addmon: ok"
ip link set mon0 down
for f in 2437 5745 2412; do
  if $T setchan mon0 $f 2>$D/e; then
    echo "setchan $f: ok  getchan=$($T getchan mon0 2>&1)"
  else
    echo "setchan $f: FAILED ($(cat $D/e))"
  fi
done
ip link set mon0 up; sleep 1
echo "after up: getchan=$($T getchan mon0 2>&1)"
$I capture mon0 4 > $D/cap.txt 2>&1 &
CP=$!
sleep 1
$I inject mon0
wait $CP
cat $D/cap.txt
echo "--- dmesg ---"
dmesg | grep -iE "monitor|vdev.*(create|start|up)|testmon|mon0" | tail -15
$T del mon0 2>/dev/null && echo "del mon0: ok"

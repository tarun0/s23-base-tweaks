#!/system/bin/sh
# Load a candidate wonder.ko on the phone and report whether it attached to the Wondertap/PAS provider.
# The qca6490 driver must already be the matching Wondertap/PAS build (swap-qca-driver.sh KEEP=1).
# Usage: wonder-load-test.sh <wonder.ko> [keep]
unset ASH_STANDALONE
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
KO=$1; KEEP=${2:-0}
[ -f "$KO" ] || { echo "missing $KO"; exit 1; }

echo "== provider =="
grep -c ' qca_s23_wonder_priv$' /proc/kallsyms 2>/dev/null || true
grep -m1 ' qca_s23_wonder_priv' /proc/kallsyms 2>/dev/null || echo "qca_s23_wonder_priv absent"

rmmod wonder 2>/dev/null
dmesg -c >/dev/null
if ! insmod "$KO"; then
  echo "insmod FAILED:"; dmesg | grep -i wonder | tail -5
  exit 1
fi
sleep 2
echo "== module =="; lsmod | grep -m1 wonder || echo "not loaded"
echo "== dmesg =="; dmesg | grep -i wonder | tail -12
echo "== interfaces =="; ip -o link | grep -i wonder || echo "no wonder interface"
echo "== phy =="; ls /sys/class/ieee80211/ 2>/dev/null
if [ "$KEEP" != 1 ]; then rmmod wonder 2>/dev/null && echo "rmmod wonder: ok"; fi

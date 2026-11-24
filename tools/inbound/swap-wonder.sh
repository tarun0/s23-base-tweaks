#!/system/bin/sh
# Swap wonder.ko in place. Refuses while a Mosey session exists (wondertap0/mosey0): unloading wonder
# mid-session leaves wondertap0 stuck in qca6490 until reboot.   Usage: swap-wonder.sh <wonder.ko>
if ip link show wondertap0 >/dev/null 2>&1 || ip link show mosey0 >/dev/null 2>&1; then
  echo "REFUSED: Mosey session active (leave Quick Share first)"; exit 1
fi
rmmod wonder; echo "rmmod rc=$?"
insmod "$1" rxbridge=mon0; echo "insmod rc=$?"; ls /sys/module/wonder/parameters/

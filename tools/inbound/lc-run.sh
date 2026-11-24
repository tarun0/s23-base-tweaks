#!/system/bin/sh
# Swap in a candidate driver (keep if STA works), then load wonder.ko and drive Mosey start.
D=/data/local/tmp/inbound
sh $D/test-qca-driver.sh "$1" 1 || exit 1
grep -q "^qca6490 " /proc/modules && [ -e /sys/module/qca6490/parameters/passthru_ndi_no_up ] || { echo "candidate not live"; exit 1; }
echo "==== START"
sh $D/wt-start-test.sh $D/wonder.ko ${2:-6,44,149} ${3:-4802} ${4:-15}

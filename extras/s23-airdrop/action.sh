# S23 AirDrop Action button: check and repair (toggles are in the module WebUI; see README).
MODDIR=${0%/*}
sh $MODDIR/doctor.sh fix
# Wi-Fi/hotspot stuck after a firmware crash: repair it too (runs detached; see wifi-rescue.sh)
sh $MODDIR/wifi-rescue.sh >/dev/null 2>&1
if [ $? = 2 ]; then echo; echo "--- Wi-Fi & hotspot rescue ---"; sh $MODDIR/wifi-rescue.sh start; fi
echo
echo "--- recent inbound log ---"; tail -n 6 /data/adb/s23_airdrop/inbound.log 2>/dev/null

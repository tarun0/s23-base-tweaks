# S23 AirDrop Action button: check and repair (toggles are in the module WebUI; see README).
MODDIR=${0%/*}
sh $MODDIR/doctor.sh fix
echo
echo "--- recent inbound log ---"; tail -n 6 /data/adb/s23_airdrop/inbound.log 2>/dev/null

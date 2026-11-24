# S23 AirDrop: print status (toggling is done in the module WebUI; see README for manual edits).
D=/data/adb/s23_airdrop
echo "--- config ($D/config) ---"; cat $D/config 2>/dev/null || echo "(missing)"
echo "--- outbound ---"
[ -f /system_ext/priv-app/MoseyApp/MoseyApp.apk ] && echo "Mosey mounted: yes" || echo "Mosey mounted: no"
pidof mosey_server >/dev/null && echo "mosey_server: running" || echo "mosey_server: not running"
tail -n 4 $D/outbound.log 2>/dev/null
echo "--- inbound ---"
[ -f $D/inbound.ok ] && echo "applied this boot: yes" || echo "applied this boot: no"
[ -f /sys/module/qca6490/parameters/passthru_rx_filter ] && echo "patched driver: loaded" || echo "patched driver: not loaded"
tail -n 8 $D/inbound.log 2>/dev/null

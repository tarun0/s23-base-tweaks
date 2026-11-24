# S23 AirDrop: stop the Mosey loop, remove its app data and our config/logs.
# The /system_ext overlay is RAM-only; a patched Wi-Fi driver (inbound) stays loaded until reboot.
ps -A -o PID,ARGS | grep '[w]hile true; do .*moseyrun' | while read pid rest; do kill $pid; done
pkill mosey_server
rm -rf /data/data/com.google.android.mosey
rm -rf /data/adb/s23_airdrop

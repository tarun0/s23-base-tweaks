# Mosey AirDrop: stop the daemon and remove its app data. The /system_ext overlay was RAM-only, so the
# next boot is stock Mosey-less firmware. Quick Share's "Share with Apple devices" switch stays where
# you left it; it simply stops finding Mosey.
MODDIR=${0%/*}
ps -A -o PID,ARGS | grep '[w]hile true; do .*moseyrun' | while read pid rest; do kill $pid; done
pkill mosey_server
rm -rf /data/data/com.google.android.mosey
rm -f /data/adb/mosey.log

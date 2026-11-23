#!/system/bin/sh
# Leave exactly one mosey_server loop running (the module's service can run twice on a late
# KernelSU/DFRoot load). Run on the phone as root.
unset ASH_STANDALONE
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
pkill -f 'while true; do .*moseyrun' 2>/dev/null
pkill mosey_server 2>/dev/null
sleep 1
nsenter -t 1 -m -- setsid sh -c 'while true; do /data/adb/modules/mosey_airdrop/moseyrun; sleep 1; done' </dev/null >/dev/null 2>&1 &
sleep 3
echo "--- processes ---"
ps -A -o PID,ARGS | grep -E '[m]osey_server|[w]hile true; do .*moseyrun'
echo "--- service ---"
service check com.google.android.moseyservice.IMoseyService/default

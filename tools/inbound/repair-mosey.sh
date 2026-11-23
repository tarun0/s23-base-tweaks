#!/system/bin/sh
# Repair the Mosey overlay after a partial unmount: recreate the /system_ext/bin overlay if needed and
# re-bind the three files over their 0-byte placeholders. Then start one daemon loop.
unset ASH_STANDALONE
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
M=/data/adb/modules/mosey_airdrop/mosey
T=/dev/mosey_airdrop
bound()   { mount | grep -q " $1 "; }
mounted() { mount | grep -q " $1 type $2"; }

if ! mounted $T tmpfs; then mkdir -p $T; mount -t tmpfs -o mode=755 mosey_airdrop $T; fi
mkdir -p $T/bin $T/lib64 $T/priv-app/MoseyApp
[ -f $T/bin/mosey_server ] || : > $T/bin/mosey_server
chmod 755 $T $T/bin; chmod 644 $T/bin/mosey_server
chcon u:object_r:system_file:s0 $T $T/bin $T/bin/mosey_server
chcon u:object_r:mosey_server_exec:s0 $T/bin/mosey_server
if ! mounted /system_ext/bin overlay; then
  mount -t overlay mosey_bin -o ro,lowerdir=$T/bin:/system_ext/bin /system_ext/bin || exit 1
  echo "bin overlay: recreated"
fi

bind_one() { # src target label exec?
  [ -f "$1" ] || { echo "missing $1"; return 1; }
  bound "$2" && { echo "already bound $2"; return 0; }
  if [ -n "${4:-}" ]; then chmod 755 "$1"; else chmod 644 "$1"; fi
  chcon u:object_r:$3:s0 "$1"
  mount -o bind,ro "$1" "$2" || { echo "bind failed $2"; return 1; }
  [ -n "${4:-}" ] || return 0
  for bb in /data/adb/ksu/bin/busybox /data/adb/magisk/busybox; do
    [ -x $bb ] && { $bb mount -o remount,bind,ro,suid "$2"; break; }
  done
}
bind_one $M/mosey_server /system_ext/bin/mosey_server mosey_server_exec exec
bind_one $M/libmosey_daemon_ffi.so /system_ext/lib64/libmosey_daemon_ffi.so system_lib_file
bind_one $M/MoseyApp.apk /system_ext/priv-app/MoseyApp/MoseyApp.apk system_file
touch /apex/apex-info-list.xml
echo "--- state ---"
ls -l /system_ext/bin/mosey_server /system_ext/lib64/libmosey_daemon_ffi.so /system_ext/priv-app/MoseyApp/MoseyApp.apk
pkill -f 'while true; do .*moseyrun' 2>/dev/null; pkill mosey_server 2>/dev/null; sleep 1
nsenter -t 1 -m -- setsid sh -c 'while true; do /data/adb/modules/mosey_airdrop/moseyrun; sleep 1; done' </dev/null >/dev/null 2>&1 &
sleep 4
ps -A -o ARGS | grep -E '[m]osey_server|[w]hile true; do .*moseyrun'
service check com.google.android.moseyservice.IMoseyService/default

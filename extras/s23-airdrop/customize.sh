# S23 AirDrop: install-time checks. Nothing is changed except the module folder and /data/adb/s23_airdrop/config.
ui_print "- S23 AirDrop for the Galaxy S23 base and S23+ (SM-S911*, SM-S916*)"
# inbound .ko files load on these kernels (same GKI build, 0 CRC mismatches)
want_k="5.15.197-android13-8-34343818-abS911U1UEU8GZIF 5.15.197-android13-8-34343818-abS916BXXUAGZIF"
model=$(getprop ro.product.model); build=$(getprop ro.build.PDA); k=$(uname -r)
gms=$(dumpsys package com.google.android.gms 2>/dev/null | grep -m1 -oE 'versionCode=[0-9]+' | cut -d= -f2)
ui_print "- Phone: $model, firmware $build, Play services ${gms:-unknown}"
case "$model" in
  SM-S911*|SM-S916*) ;;
  *) abort "! This module is for the Galaxy S23 base or S23+ (SM-S911*, SM-S916*), not $model." ;;
esac
for old in mosey_airdrop s23_airdrop_inbound; do
  if [ -d /data/adb/modules/$old ]; then
    ui_print "!!!!"
    ui_print "!!! The old module '$old' is installed. REMOVE it in KernelSU and reboot,"
    ui_print "!!! or Mosey gets mounted twice and the inbound loops collide."
    ui_print "!!!!"
  fi
done
if [ -f /system_ext/etc/selinux/system_ext_service_contexts ] &&
   grep -q IMoseyService /system_ext/etc/selinux/system_ext_service_contexts 2>/dev/null; then
  ui_print "- Firmware has the Mosey SELinux policy: ok"
else
  ui_print "! This firmware has no Mosey SELinux policy; AirDrop will not work."
fi
[ "${gms:-0}" -ge 261825000 ] && ui_print "- Play services is new enough" ||
  ui_print "! Needs Play services 26.18.25 or newer (this phone: ${gms:-unknown})"
[ -f /system_ext/priv-app/MoseyApp/MoseyApp.apk ] && ui_print "- Firmware already ships Mosey"
(cd "$MODPATH" && sha256sum -c payload.sha256 >/dev/null 2>&1) || abort "! Payload hash mismatch; corrupt zip."
ui_print "- Payload hashes: ok"

D=/data/adb/s23_airdrop; mkdir -p $D
[ -f $D/config ] || printf 'OUTBOUND=1\nINBOUND=0\nMON_FREQ=5745\n' > $D/config
case " $want_k " in *" $k "*) ;; *)
  sed -i 's/^INBOUND=.*/INBOUND=0/' $D/config
  ui_print "! Inbound is unavailable for this kernel ($k); it is built for: $want_k."
  ui_print "  Installed with INBOUND=0; outbound works as usual."
  ;; esac
rm -f $D/inbound.attempt

set_perm_recursive "$MODPATH" 0 0 0755 0644
set_perm_recursive "$MODPATH/mosey" 0 0 0755 0644
for f in post-fs-data.sh service.sh uninstall.sh action.sh inbound-apply.sh inbound-watch.sh nl80211tool moseyrun; do
  set_perm "$MODPATH/$f" 0 0 0755
done
ui_print "- Reboot to activate. Outbound: Quick Share > Share with Apple devices."
ui_print "  Inbound is OFF by default: open this module's WebUI to turn it on (then reboot)."
ui_print "  Remove the module and reboot to undo everything."

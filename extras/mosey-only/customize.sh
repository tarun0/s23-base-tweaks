# Mosey AirDrop: install-time checks. Nothing is changed except the module folder.
ui_print "- Mosey AirDrop for the Galaxy S23 base (SM-S911*)"
model=$(getprop ro.product.model)
build=$(getprop ro.build.PDA)
gms=$(dumpsys package com.google.android.gms 2>/dev/null | grep -m1 -oE 'versionCode=[0-9]+' | cut -d= -f2)
ui_print "- Phone: $model, firmware $build, Play services ${gms:-unknown}"
case "$model" in
  SM-S911*) ;;
  *) abort "! This module is for the Galaxy S23 base (SM-S911*), not $model." ;;
esac
if [ -f /system_ext/etc/selinux/system_ext_service_contexts ] &&
   grep -q IMoseyService /system_ext/etc/selinux/system_ext_service_contexts 2>/dev/null; then
  ui_print "- Firmware has the Mosey SELinux policy: ok"
else
  ui_print "! This firmware has no Mosey SELinux policy; AirDrop will not work."
fi
[ "${gms:-0}" -ge 261825000 ] && ui_print "- Play services is new enough" ||
  ui_print "! Needs Play services 26.18.25 or newer (this phone: ${gms:-unknown})"
[ -f /system_ext/priv-app/MoseyApp/MoseyApp.apk ] && ui_print "- Firmware already ships Mosey"
set_perm_recursive "$MODPATH" 0 0 0755 0644
set_perm_recursive "$MODPATH/mosey" 0 0 0755 0644
for f in post-fs-data.sh service.sh uninstall.sh; do set_perm "$MODPATH/$f" 0 0 0755; done
set_perm "$MODPATH/moseyrun" 0 0 0755
ui_print "- Reboot to activate. Then share something: Quick Share > Share with Apple devices."
ui_print "  Remove the module and reboot to undo everything."

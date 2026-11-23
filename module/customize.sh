# s23-us-tweaks: KernelSU install-time script. KernelSU's installer sources this (BusyBox ash)
# after it has unpacked the zip to $MODPATH. It changes nothing on the phone except the module
# folder and /data/adb/s23us (created). Automatic apply is OFF until you switch it on.

V=/data/adb/s23us            # state: picks, logs, Play services backup (kept across updates)

model=$(getprop ro.product.model)
build=$(getprop ro.build.PDA)
csc=$(getprop ro.csc.sales_code)
android=$(getprop ro.build.version.release)
kern=$(uname -r)

ui_print "- Phone: $model, firmware $build ($csc), Android $android"
case "$model" in
  SM-S911*) ;;
  *) abort "! This port is for the Galaxy S23 (SM-S911*, e.g. SM-S911U1), not $model.
!   The S23+ (SM-S916*) and S23 Ultra (SM-S918*) need their own port." ;;
esac

# AirDrop has two paths: the S24 driver swap (phones whose stock Wi-Fi driver is kiwi_v2, e.g. an
# S23 Ultra) and Mosey-only (S23 base, qca6490 stock Wi-Fi). Only the driver-swap path needs matching
# kernel modules; tweaks.sh checks them against this phone's kernel before loading anything.
if [ -f /vendor_dlkm/lib/modules/qca_cld3_kiwi_v2.ko ]; then
  gki=$(sed -n 's/^AIRDROP_GKI=\([^ #]*\).*/\1/p' "$MODPATH/tweaks.sh" | head -n 1)
  case "$kern" in
    "$gki"*) ui_print "- Kernel: $kern (same GKI family as the AirDrop modules; they are checked before use)" ;;
    *) ui_print "! Kernel: $kern is not the $gki family."
       ui_print "!   AirDrop / Wi-Fi 7 stay unavailable; the other tweaks still work." ;;
  esac
else
  ui_print "- AirDrop: Mosey-only on this phone (it uses the stock Wi-Fi stack; no driver swap)"
  if [ -f /system_ext/etc/selinux/system_ext_service_contexts ] &&
     grep -q IMoseyService /system_ext/etc/selinux/system_ext_service_contexts 2>/dev/null; then
    ui_print "- Firmware has the Mosey SELinux policy: ok"
  else
    ui_print "! Firmware has no Mosey SELinux policy; AirDrop will be unavailable."
  fi
fi

# Permissions: directories 755, files 644, the scripts 755. The zip holds only scripts and a small
# CRC reader; each tweak's files are downloaded when it's first applied.
set_perm_recursive "$MODPATH" 0 0 0755 0644
for f in tweaks.sh kocrc.sh mosey.sh service.sh post-fs-data.sh action.sh uninstall.sh; do set_perm "$MODPATH/$f" 0 0 0755; done

mkdir -p "$V"

if [ -s "$V/choices" ]; then
  ui_print "- Saved picks kept: $(cat "$V/choices")"
  if [ -f "$V/autostart" ]; then
    ui_print "- Auto apply on reboot is ON: they re-apply after the reboot."
  else
    ui_print "- Auto apply on reboot is off (the default). Apply by hand, or turn it on on the page."
  fi
fi

ui_print "- Next: reboot, then open KernelSU > Modules > S23 US Tweaks"
ui_print "  and tap the page icon. AirDrop is checked against this exact kernel"
ui_print "  before anything is loaded; the page says what it found."

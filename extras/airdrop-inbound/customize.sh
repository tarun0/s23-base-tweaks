# AirDrop Inbound: install-time checks. Nothing is changed except the module folder.
ui_print "- AirDrop Inbound for SM-S911U1 (build GZIF)"
want_k=5.15.197-android13-8-34343818-abS911U1UEU8GZIF
model=$(getprop ro.product.model); k=$(uname -r)
case "$model" in SM-S911*) ;; *) abort "! Needs SM-S911* (Galaxy S23 base), not $model." ;; esac
[ "$k" = "$want_k" ] || abort "! Kernel mismatch: $k (needs $want_k). The driver is built for that kernel only."
[ -d /data/adb/modules/mosey_airdrop ] || abort "! Install and reboot the mosey_airdrop module first."
(cd "$MODPATH" && sha256sum -c payload.sha256 >/dev/null 2>&1) || abort "! Payload hash mismatch; corrupt zip."
ui_print "- Kernel and payload hashes: ok"
set_perm_recursive "$MODPATH" 0 0 0755 0644
for f in action.sh service.sh uninstall.sh inbound-apply.sh inbound-watch.sh nl80211tool; do set_perm "$MODPATH/$f" 0 0 0755; done
mkdir -p /data/adb/s23us; rm -f /data/adb/s23us/inbound.enable /data/adb/s23us/inbound.attempt
ui_print "- Installed DISABLED. To enable: open KernelSU, tap this module's Action button, then reboot."
ui_print "  Location must be ON, and Quick Share set to Receive / Everyone."
ui_print "  Disable = Action button again + reboot (the patched driver cannot be unloaded)."

# AirDrop Inbound: toggle the enable marker. Effect needs a reboot.
S=/data/adb/s23us; mkdir -p $S
if [ -f $S/inbound.enable ]; then
  rm -f $S/inbound.enable; echo "Inbound AirDrop: now DISABLED"
else
  rm -f $S/inbound.attempt; touch $S/inbound.enable; echo "Inbound AirDrop: now ENABLED"
fi
echo "Takes effect after reboot (the patched Wi-Fi driver cannot be unloaded live)."
echo "Applied this boot: $([ -f $S/inbound.ok ] && echo yes || echo no)"
echo "--- last log lines ---"; tail -n 12 $S/inbound.log 2>/dev/null

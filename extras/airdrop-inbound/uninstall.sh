# AirDrop Inbound: remove our markers/config/log. The patched driver stays loaded until reboot.
S=/data/adb/s23us
rm -f $S/inbound.enable $S/inbound.attempt $S/inbound.ok $S/inbound.conf $S/inbound.log $S/inbound.log.1

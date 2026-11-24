# AirDrop Inbound: KernelSU late_start service. Guards, then launches inbound-apply.sh detached.
unset ASH_STANDALONE
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
MODDIR=${0%/*}; S=/data/adb/s23us; L=$S/inbound.log
log() { echo "$(cut -d' ' -f1 /proc/uptime) $*" >> $L; echo "inbound: $*" > /dev/kmsg; }
mkdir -p $S
[ -f $S/inbound.enable ] || exit 0
# KernelSU/DFRoot can run service.sh twice per boot; one start per boot, lock kept for the boot.
mkdir /dev/inbound.lock 2>/dev/null || exit 0
if [ -f $S/inbound.attempt ]; then
  rm -f $S/inbound.enable $S/inbound.attempt $S/inbound.ok
  log "previous apply never reached ok; DISABLED to avoid a boot loop (press Action to re-enable)"
  exit 0
fi
rm -f $S/inbound.ok
touch $S/inbound.attempt
log "enabled; launching apply"
nsenter -t 1 -m -- setsid sh $MODDIR/inbound-apply.sh </dev/null >/dev/null 2>&1 &

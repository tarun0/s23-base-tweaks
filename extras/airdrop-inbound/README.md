# AirDrop Inbound (S23 base, SM-S911U1)

Receive AirDrop from a Mac/iPhone. At boot it swaps the Wi-Fi driver for a patched qca6490 build,
loads `wonder`, and a watcher creates a monitor interface (`mon0`) while Quick Share is receiving.

**Requirements:** build `S911U1UEU8GZIF` (kernel `5.15.197-android13-8-34343818-abS911U1UEU8GZIF`),
the `mosey_airdrop` module, **Location on**, Quick Share set to Receive / Everyone.

**Limits:** about 25-35 KB/s; the phone's router Wi-Fi drops while receiving; disabling needs a reboot
(the patched driver cannot be unloaded); outbound AirDrop is unaffected.

**Enable/disable:** installed disabled. KernelSU > module > Action toggles `/data/adb/s23us/inbound.enable`;
reboot to apply. If an apply never completes, the next boot disables itself (boot-loop guard).
Config: `/data/adb/s23us/inbound.conf` (`MON_FREQ=5745`). Log: `/data/adb/s23us/inbound.log`.
Build: `extras/airdrop-inbound/build.sh` -> `out/s23-airdrop-inbound-v<version>.zip`.

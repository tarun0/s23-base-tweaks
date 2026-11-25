# S23 AirDrop (Galaxy S23 base, SM-S911*)

One KernelSU module, two toggles. Replaces `mosey_airdrop` (outbound) and `s23_airdrop_inbound`.

- **Share to Apple devices (outbound), default ON.** Google's Mosey app is mounted into `/system_ext` from
  RAM at boot; Quick Share then shows "Share with Apple devices". No partition is written.
- **Receive from Apple devices (inbound, experimental), default OFF.** Only for firmware
  `S911U1UEU8GZIF` (kernel `5.15.197-android13-8-34343818-abS911U1UEU8GZIF`); on any other kernel it is forced off.

## Install
1. In KernelSU, remove `mosey_airdrop` and `s23_airdrop_inbound` if installed, and reboot.
2. Flash the zip, reboot (with DFRoot, do its late-load step as before).
3. Open the module's WebUI to change toggles, then reboot.

No WebUI? Edit `/data/adb/s23_airdrop/config` as root (`OUTBOUND=1`, `INBOUND=0|1`, `MON_FREQ=5745`),
and `rm -f /data/adb/s23_airdrop/inbound.attempt` when turning inbound on. The module's Action button
runs the troubleshooter (`doctor.sh fix`).

## Troubleshooting
The WebUI's **Check & fix** (or the Action button) runs `doctor.sh`. It checks, and repairs at runtime where
it can: a Play Store update of Mosey (removed), Location off, the patched driver not loaded or an apply that
failed this boot, TX batching left on (turned off), fragmented memory (compacted), a dead `mon0` monitor
(rebuilt), 2.4 GHz Wi-Fi, and whether `mon0` is receiving during a Quick Share session. **Restart Play
services** unsticks Nearby Share when Quick Share finds no Apple device although the checks pass.
Manually: `su -c sh /data/adb/modules/s23_airdrop/doctor.sh [fix|gms]`. The watcher itself rebuilds a dead
`mon0` up to 3 times per session, turns on the kernel's proactive compaction, and compacts memory (at most every 5 min) when fewer
than 8 free blocks of 64 KB are left: the patched driver needs one for every new interface, so without it the **hotspot** (and
turning Wi-Fi on) can fail after hours of uptime.

## Inbound requirements and limits
Location on; Quick Share set to Receive; about 15-35 KB/s; the router Wi-Fi drops while receiving;
turning it off needs a reboot (the patched driver cannot be unloaded). If an apply never completes, the
next boot sets `INBOUND=0` (boot-loop guard). Inbound needs outbound on.

## How inbound works
At boot the stock qca6490 Wi-Fi driver is swapped for a patched build and `wonder` is loaded. A watcher
creates a monitor interface (`mon0`) while Mosey has a session and bridges received frames into the
Wondertap path; it also keeps Mosey's service alive. Details: `docs/inbound/RESEARCH-LOG.md`.

Logs and markers: `/data/adb/s23_airdrop/` (`outbound.log`, `inbound.log`, `inbound.attempt`, `inbound.ok`).

## Build
```
MOSEY_SRC=<dir with MoseyApp.apk, mosey_server, libmosey_daemon_ffi.so, the Mosey XMLs, moseyrun> \
INBOUND_KO_DIR=<dir with qca6490-inbound.ko and wonder.ko> \
extras/s23-airdrop/build.sh      # -> out/s23-airdrop-<version>.zip
```

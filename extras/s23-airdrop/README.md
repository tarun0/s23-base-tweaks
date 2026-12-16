# S23 AirDrop (Galaxy S23 base SM-S911*, S23+ SM-S916*)

One KernelSU module, two toggles. Replaces `mosey_airdrop` (outbound) and `s23_airdrop_inbound`.

- **Share to Apple devices (outbound), default ON.** Google's Mosey app is mounted into `/system_ext` from
  RAM at boot; Quick Share then shows "Share with Apple devices". No partition is written.
- **Receive from Apple devices (inbound, experimental), default OFF.** Only for firmware
  `S911U1UEU8GZIF` and `S916BXXUAGZIF` (kernels `5.15.197-android13-8-34343818-ab<firmware>`); on any other kernel
  it is forced off.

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
failed this boot, TX batching left on (turned off), fragmented memory (compacted; file cache dropped if that isn't enough), a dead `mon0` monitor
(rebuilt), 2.4 GHz Wi-Fi, and whether `mon0` is receiving during a Quick Share session. **Restart Play
services** unsticks Nearby Share when Quick Share finds no Apple device although the checks pass.
Manually: `su -c sh /data/adb/modules/s23_airdrop/doctor.sh [fix|gms]`. The watcher itself rebuilds a dead
`mon0` up to 3 times per session, turns on the kernel's proactive compaction, and compacts memory (every 5 min, or every minute while none is left) when fewer
than 8 free blocks of 64 KB are left: the patched driver needs one for every new interface, so without it the **hotspot** (and
turning Wi-Fi on) can fail after hours of uptime. When memory is nearly full (low free RAM, swap full),
compaction finds nothing to move and leaves 0 blocks; the watcher then drops the clean file cache and
compacts again: at most every 10 min, backing off to 1 h while it doesn't help, and never during a
receive session (Check & fix does the same once). Seen 2026-11-28: 0 -> 1764 free blocks,
and the hotspot that had failed all day (`dp_vdev_attach_wifi3: DP VDEV memory allocation failed`,
`hdd_start_ap_link: failed to create vdev, ret:-22`) started.
That was only a mitigation: blocks fragment again within minutes, and a hotspot tap between two checks still
failed (2026-11-29). Since v1.1.10 the driver is built with Qualcomm's `ENABLE_VALLOC_REPLACE_MALLOC` (vdev, MLME,
HAL and other context objects come from vmalloc) and the 35 KB station-stats buffer too, so starting the hotspot
no longer needs a contiguous block at all; `/proc/vmallocinfo` shows `dp_vdev_attach_wifi3 ... vmalloc`. The
watcher's compaction stays for the few large GFP_ATOMIC stats buffers that can't use vmalloc (a failure there only
skips one stats sample).

### Wi-Fi and hotspot won't turn on (after a Wi-Fi firmware crash)
**Symptom:** Wi-Fi won't switch on and the hotspot fails, until a reboot. Seen about once a day with Receive
on, after a day or so of uptime. Kernel log: `is_driver_recovering 1`, `hdd_open: VDEV SYNC TRANS start fails`.

**Fix:** WebUI → **Fix Wi-Fi & hotspot** (or the Action button, which runs it when the check finds the
stuck state). No reboot. It keeps running if you leave the page; the result is in
`/data/adb/s23_airdrop/wifi-rescue.log`. If nothing is stuck it only turns Wi-Fi on.

**Cause:** the Wi-Fi firmware crashes (closed Qualcomm firmware; the dumps are in
`/data/vendor/ramdump/ramdump_wlan_*.elf`). The platform driver (cnss2) then restarts it and asks the Wi-Fi
driver to re-initialise. That re-init needs large contiguous memory blocks (64-128 KB). After a day of uptime
memory is fragmented, the re-init fails, and cnss2 powers the chip off but leaves its "recovery in progress"
flag set. From then on every restart is refused, and the Wi-Fi driver stays locked in its recovery state.

**What the fix does** (`wifi-rescue.sh`, kernel helper `ko/wifikick.ko`; each step only when its state is seen):
1. Frees large memory blocks (drop caches + compact).
2. `wifikick mode=0`: clears the stuck flag and restarts the recovery; the firmware is back in ~2 s. cnss2
   skips the Wi-Fi driver's re-init on this path, so the helper calls it (`pld_pcie_ops.reinit`), but
   only if exactly its own recovery ran.
3. Only if Wi-Fi still won't start: unloads and reloads the driver that was running. After an AirDrop
   session that unload used to hang forever in cfg80211 (`opencount` leaked to -2): `wifikick mode=2`
   resets it when no interface is left. If the fresh driver fails with `page allocation failure`, it
   frees memory and loads it once more. It refuses while a Quick Share session is open.

The helper refuses unless the platform driver's state equals the value read a moment before plus a fixed
bit pattern, and the re-init function it calls must resolve to qca6490's own `pld_pcie_reinit`. With
Receive on, the Wi-Fi driver's kernel lines are recorded from boot to `wifi-kmsg.log` (+`.1`, 1 MB each),
so the next crash keeps its cause.

**Tested:** each step by hand on a stuck phone (2026-11-27): Wi-Fi came back without a reboot. The
automated button run has been tested only on a healthy phone (it checks and changes nothing); its first
real run will be the next crash.

## Inbound requirements and limits
Location on; Quick Share set to Receive; about 15-35 KB/s; the router Wi-Fi drops while receiving;
turning it off needs a reboot. If an apply never completes, the
next boot sets `INBOUND=0` (boot-loop guard). Inbound needs outbound on.

## How inbound works
At boot the stock qca6490 Wi-Fi driver is swapped for a patched build and `wonder` is loaded. A watcher
creates a monitor interface (`mon0`) while Mosey has a session and bridges received frames into the
Wondertap path; it also keeps Mosey's service alive. Details: `docs/inbound/RESEARCH-LOG.md`.

Logs and markers: `/data/adb/s23_airdrop/` (`outbound.log`, `inbound.log`, `inbound.attempt`, `inbound.ok`,
`wifi-rescue.log`, `wifi-rescue-kmsg-*.log`, `wifi-kmsg.log`).

## Build
```
MOSEY_SRC=<dir with MoseyApp.apk, mosey_server, libmosey_daemon_ffi.so, the Mosey XMLs, moseyrun> \
INBOUND_KO_DIR=<dir with qca6490-inbound.ko, wonder.ko and wifikick.ko> \
extras/s23-airdrop/build.sh      # -> out/s23-airdrop-<version>.zip
```

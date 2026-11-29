# AirDrop on the Galaxy S23 base (qca6490): handoff

State as of 2026-11-24, module `s23_airdrop` **v1.1.6**. This is the page to read if you want to pick
the work up. The day-by-day record (including the wrong turns) is
[`RESEARCH-LOG.md`](RESEARCH-LOG.md); the older pre-success handoff is in git history.

## 1. Where it stands

| Direction | Path | Status | Measured |
|---|---|---|---|
| S23 → Mac, same Wi-Fi | Mosey over the LAN (no AWDL radio needed) | **Works** | not timed; fastest path |
| S23 → Mac over AWDL | Mosey + patched driver raw TX | **Works**, 49.9 MB twice, SHA-256 identical | 165–450 KB/s (see §3) |
| S23 → iPhone over AWDL | same | **Worked** on v1.1.1 (~3 MB); **not retested** since the Mosey fix | ~450 KB/s peak |
| Mac → S23 | patched driver + monitor RX bridge into `wonder` | **Works, slow**; 19.6 KB, 1 MB, 10 MB SHA-256 identical | 15–35 KB/s |
| iPhone → S23 | same | not verified | — |
| Share from Gallery | Mosey app reading `content://media/…` | **Partly**: videos fail (old Mosey lacks the permission); a photo failed today, but in a batching test (§4.2) | — |

Phone: SM-S911U1, firmware `S911U1UEU8GZIF` (One UI 9 / Android 17), kernel
`5.15.197-android13-8-34343818-abS911U1UEU8GZIF`, root via DFRoot + KernelSU. Wi-Fi chip qca6490
(WCN6855 family). Nothing is written to any partition; a reboot restores stock.

## 2. How it works (one paragraph per piece)

* **Outbound (Mosey-only).** One UI 9 already ships the Quick Share UI and the SELinux policy for
  Google's Mosey AirDrop stack. The module mounts the S24's `MoseyApp`, `mosey_server` and
  `libmosey_daemon_ffi.so` into `/system_ext` from RAM at `post-fs-data`, starts the daemon, and
  sets two Play services Nearby flags so Quick Share hands Apple targets to Mosey. Without an AWDL
  radio, Mosey falls back to the LAN: Macs on the same network work, iPhones are not listed.
* **AWDL radio.** The stock `qca6490` driver is swapped at boot for a rebuild of Samsung's S24
  qcacld-3.0 with Wondertap, patched to run on this firmware:
  * no 802.11be/MLO (`wt_no11be.py`; the 11BE build crashed the WCN6855 firmware);
  * the PAS vdev is created as firmware type 7 (NDI), because this firmware has no PASSTHRU vdev,
    with a host self-peer and host-only UP (`pas_ndi_lifecycle.py`);
  * TX goes out through the WMI management path (`wlan_mgmt_txrx_mgmt_frame_tx`) as raw frames
    (`pas_ndi_rawtx*.py`), because the firmware's NDI identity won't put PAS data frames on air;
  * an OTHER_BSS monitor (`mon0`) no longer disconnects the STA (`mon_keep_sta.py`).
* **RX.** The firmware does not pass AWDL frames up on the NDI vdev, so a monitor interface (`mon0`, on
  5745 MHz / ch 149) captures everything and `wonder.ko`'s rx bridge feeds it into Wondertap. The
  bridge splits A-MSDUs, strips a duplicated LLC/SNAP and de-duplicates MAC retries
  (`src/wonder-patch/`). We can't MAC-ACK, so the Mac retries every frame; that is why inbound is slow.
* **Watcher.** `inbound-watch.sh` brings `mon0` up while Mosey has a session and down afterwards,
  keeps Mosey's service alive, and removes any Play Store update to Mosey (§3.1).

Build: `build/build-qca6490-s24-nobe.sh` (Docker, S23 kernel tree + S24 WLAN source; each patch is a
flag, all on by default). Module: `extras/s23-airdrop/build.sh`. Every patch is an idempotent Python
script under `src/qcacld-patch/` with its reasoning in the docstring.

## 3. Numbers

### 3.1 The one thing that broke everything

From ~14:00 to 19:00 every AWDL send failed after ~100–140 KB, on every module version. Five
hours of driver theories (A-MSDU, channel schedule, TSF sync) were wrong. The cause: **Play Store
silently updated Mosey** (1.0.927074190, vc 27391 → 1.0.980159239, vc 60715, into `/data/app`). The
newer app stalls every AWDL upload with the S24's `mosey_server`. Since v1.1.5 the module runs
`cmd package uninstall-system-updates com.google.android.mosey` at boot and on every watcher tick, and
re-grants the runtime permissions the uninstall resets. **If AWDL sends start stalling, check
`dumpsys package com.google.android.mosey | grep versionName` first.**

### 3.2 S23 → Mac over AWDL, by version

| Version | Driver | Batching | Queue stop/wake | Result |
|---|---|---|---|---|
| v1.1.1 | tx3 | none (not built in) | 768 / 256 | 185–280 KB/s; raising the unicast rate to VHT MCS7 2SS changed nothing |
| v1.1.5 | tx3 | none | 768 / 256 | ~400 KB/s, then the link died at ~11 MB of 30 MB |
| v1.1.6 run 1 | tx5 (rawtx3) | off (`amsdu_max=1`) | 96 / 32 | 49.9 MB OK; retried 170, failed 0; not timed |
| v1.1.6 run 2 | tx5 (rawtx3) | off | 96 / 32 | 49.9 MB OK in ~5 min ≈ **165 KB/s**; ~36,300 frames (~1.37 KB each); retried 5,279, failed 1 |
| v1.1.6 + `amsdu_max=5` live | tx5 | on | 96 / 32 | 198 KB photo: ASK accepted, 54 aggregates (115 subframes) sent, then 30 s upload timeout |

What killed v1.1.5 at ~11 MB: the WMI management descriptor pool ran dry
(`QDF_STATUS_E_RESOURCES`), frames were dropped (`passthru_rawtx_failed`), the 768-deep queue then held
~2.5 s of data in front of AWDL sync/action frames, the netdev queue stopped, `mosey_daemon` got EAGAIN
on every send ("Transceiver task channel is full") and the peer dropped the link.

v1.1.6 (`pas_ndi_rawtx3.py`) fixes that: on `E_RESOURCES` it waits 250–500 µs and retries (up to 40×)
instead of dropping; action/probe frames go on a priority list that is drained first and never stops
the netdev; the data queue is shallow (stop 96, wake 32).

**Open question: why is v1.1.6 slower than v1.1.5?** Per-frame WMI TX caps the path at roughly
120–300 frames/s, so 165–400 KB/s are all inside the noise of one cap. The candidates are the shallow
queue (more stop/wake churn), the retry sleeps (5,279 × ≤0.5 ms ≈ 2.6 s, too small to explain it alone)
and radio conditions. Nobody has A/B-tested them; try `S23_RAWTX_HIGH/LOW` at 256/96.

### 3.3 Mac → S23

| File | Time | Rate | Notes |
|---|---|---|---|
| 19.6 KB | — | — | first verified receive |
| 1 MB | 76 s | ~13 KB/s | through the module end to end |
| 10 MB | 6–7 min | 24–33 KB/s | bridge de-dup dropped ~2/3 of captured frames as MAC retries |

## 4. Future work (for whoever has the time and hardware)

Ordered by payoff per effort.

### 4.1 Share from Gallery

**Symptom.** With the pinned Mosey (vc 27391), videos shared from Gallery fail with a
`SecurityException` opening the `content://media/…` URI. The old app doesn't request
`READ_MEDIA_VIDEO`. Files shared from My Files or a file manager work; that path hands Mosey a URI
with a grant.

**Routes:**
1. Grant at runtime: `appops set com.google.android.mosey READ_MEDIA_VIDEO allow` /
   `READ_MEDIA_IMAGES`, or `pm grant` where the platform allows it for an undeclared permission (it
   usually doesn't; appops is the likelier lever). Cheap; try first.
2. Make the **newer** Mosey work instead of blocking it. The likely reason vc 60715 stalls is an
   app/daemon mismatch: it expects a newer `mosey_server` / `libmosey_daemon_ffi.so` than the S24
   build we ship. Pull the pair from a newer S24/S25 firmware on the same Android version and test
   them together. That would also stop the fight with Play Store.
3. Patch the old APK's manifest to declare the media permissions. This needs re-signing, which breaks
   its platform/priv-app identity. Last resort.

### 4.2 TX batching (A-MSDU): faster sends

**Why.** Every frame costs one WMI command and one completion, so the send rate is capped. Packing
up to 5 MSDUs per frame (OPAirDrop's approach, 1 ms collect window) should reach ~1 MB/s in theory.

**State.** The code is in (`pas_ndi_amsdu_tx.py`, `s23_amsdu.h`, host test `s23_amsdu_test.c`) and is
switchable live via `/sys/module/qca6490/parameters/passthru_amsdu_max`. v1.1.6 loads it as 1 (off).

**Result.** Two clean failures, on the old Mosey and on the pinned Mosey (2026-11-24 20:55, a 198 KB
photo). Both times the handshake works, a few dozen aggregates go out with 0 firmware TX failures,
and then the Mac stops responding to data. The upload times out at 30 s. `mosey_daemon` shows no
errors and the peer stays in the table. So the Mac's AWDL receive path is rejecting our aggregates.

**Debug plan:**
* Capture on air with a second machine (macOS Wireless Diagnostics → Sniffer on ch 149/80 MHz, or a
  Linux monitor card).
* Compare our aggregates byte for byte with the Mac's own A-MSDUs (it sends them to the S23; the
  bridge already parses them). Suspects:
  * the A-MSDU-present bit (QoS control byte 0 bit 7);
  * subframe DA/SA vs addr3;
  * 4-byte padding on the last subframe;
  * the total length;
  * whether Apple only accepts A-MSDU inside a BlockAck agreement (no ADDBA exists on our path).
* Alternative: batch at the WMI level (several mgmt frames per command) if the firmware supports it.

### 4.3 iPhone retest

iPhone sends worked once on v1.1.1 (~3 MB at ~450 KB/s). Every failure after that happened while
Play Store's Mosey was installed, so the "iPhone is intermittent / AWDL schedule" theory in the log
is **unproven**. Retest v1.1.6 with a large file. Known iPhone quirks:
* discovery takes ~30–35 s;
* the iPhone must be on Wi-Fi (with Wi-Fi off it isn't found over AWDL at all);
* AirDrop must be set to Everyone.

### 4.4 Bigger items

* **Hotspot / Wi-Fi start fails after hours of uptime (fixed in v1.1.10; v1.1.8/v1.1.9 only mitigated).** The patched driver allocates
  its per-interface DP vdev with `kmalloc` (64 KB, buddy order 4). Once memory fragments, `page allocation
  failure: order:4` in `dp_vdev_attach_wifi3` makes the HAL fail (`Could not set interface flags for wlan0`),
  so the hotspot reports state 14 (failed). v1.1.8 turns on `compaction_proactiveness=20` (Samsung ships 0)
  and the watcher compacts when fewer than 8 such blocks are free. Memory re-fragmented from 53 to 6 blocks
  within ~5 min, so a start can still fail between passes. **Fix (v1.1.10):** the driver is built with
  Qualcomm's `CONFIG_ENABLE_VALLOC_REPLACE_MALLOC=y` (their `sa510m_gki_qca6490_defconfig` sets it), so
  `qdf_mem_common_alloc()` objects (dp_vdev 36 KB, mlme_legacy_priv 25 KB, hal_soc 55 KB, dp_soc, scan,
  cfg, regulatory, pe_session) come from vmalloc, and `src/qcacld-patch/valloc_stats.py` does the same for
  the 35 KB station-stats buffer of `cds_dp_get_vdev_stats()`. Check on the phone:
  `grep dp_vdev_attach /proc/vmallocinfo` lists one `vmalloc` entry per interface. Left as is: a few
  GFP_ATOMIC stats buffers (vmalloc can't be used there; a failure only skips one stats sample).

* **Native RX (inbound speed).** Replace the monitor bridge with a real receive path, so the firmware
  ACKs frames and stops the Mac's ~10× retries: a NAN_DATA target peer, RAW decap and ADDBA on the
  NDI vdev (OPAirDrop M8/M9). Probes showed HW-ACKed frames never reach the host (no peer on the NDI
  vdev), so there's no cheap hook. Estimated 1000+ lines in qcacld-3.0. Payoff: 15–35 KB/s →
  hundreds.
* **Wi-Fi/hotspot dead after a firmware crash (v1.1.9 repairs it, no reboot).** About once a day
  (2026-11-25, -26, -27, each after ~1 day of uptime) the Wi-Fi firmware crashes. Two of the three dumps
  are identical (`ExIPC: Exception recieved tid=1a inst=870a48 cause=7003`). cnss2 then runs its
  recovery, but it never finishes: debugfs `cnss/stats` stays at `0x6f26300` (PROBED|RECOVERY, no
  QMI/FW_READY), the host logs `is_driver_recovering 1`, and Wi-Fi and the hotspot refuse to start.
  Most likely the host re-init fails on fragmented memory (the fresh probe needs order-5, 128 KB:
  `page allocation failure: order:5`), and cnss2 then powers off with RECOVERY still set. The firmware
  crash itself is in closed firmware.
  - `wifi-rescue.sh` (WebUI *Fix Wi-Fi & hotspot*) frees memory, then `wifikick.ko` (`src/wifikick`)
    clears the flag and calls `cnss_schedule_recovery()`.
  - Because the firmware was down, cnss2 treats this as `CNSS_FW_BOOT_RECOVERY` and clears RECOVERY
    before its probe call, skipping the host reinit. The helper calls `pld_pcie_ops.reinit` itself.
  - Verified by hand on the stuck phone: firmware back in 2 s, host re-probed, Wi-Fi reconnected.
    The integrated button run (restart, wait, re-init in one insmod) has not met a real crash yet.
  - Open: keep order-5 blocks free (or `kvzalloc` the big allocations) so the stock recovery succeeds
    on its own.
* **Driver unload hang: cause found.** After any PAS/NDI session, `rmmod qca6490` hangs (refcount −1).
  The hang is in cfg80211 `wiphy_unregister()`, which waits for `rdev->opencount == 0`. It was −2 with an
  empty wdev list: something decrements it twice more than it increments.
  - `wifikick mode=2` resets it to 0 when no interface is left, which lets the unload finish.
  - Still to find: which path over-decrements (NAN start/stop and the PAS/NDI interface up/down are the
    candidates). Until then, turning inbound off still needs a reboot.
* **Other firmware builds.** The inbound driver is built for one kernel (`…abS911U1UEU8GZIF`). Other
  builds need a rebuild against their own symvers (see `AGENTS.md`); outbound works on any One UI 9
  build with the matching SELinux contexts.

## 5. Operating notes (things that cost hours)

* **Built-in troubleshooter (v1.1.7):** WebUI *Check & fix* / the Action button run `doctor.sh`, which checks
  each failure below and repairs the runtime ones. A dead `mon0` (seen 2026-11-25 after ~3 h uptime and a
  double driver load: `dp_vdev_attach_wifi3: DP VDEV memory allocation failed`, no `monitor_mode_channel`,
  0 frames) is now detected and rebuilt by the watcher after compacting memory. A stuck Play services Nearby
  Share (Quick Share binds but never starts the provider) is fixed by *Restart Play services*.

* **Wi-Fi or hotspot won't turn on:** use *Fix Wi-Fi & hotspot* before rebooting (see §4.4). Its log
  is `/data/adb/s23_airdrop/wifi-rescue.log`. With Receive on, `wifi-kmsg.log` keeps the Wi-Fi driver's
  kernel lines from boot. The kernel ring buffer only holds about 60 s on this phone, because the display
  driver floods it.
* **Keep the S23 on 5 GHz Wi-Fi or none** during AirDrop. On 2.4 GHz, Mosey keeps the STA (DBS) and
  `mon0` on 5745 receives 0 frames, so no Apple device is found.
* **Location on, Quick Share visibility Everyone.** Without location, Mosey's country code is `00`
  and it never starts the radio. Samsung reverts Everyone after 10 minutes.
* **Quick Share may show "Waiting" at the end** of a large send while the Mac already has the file.
  Check the receiver.
* **DFRoot:** wait ~60 s after boot before LAUNCH ROOT; a failed launch needs a reboot before retrying.
* **Only one watcher.** The old standalone modules (`mosey_airdrop`, `s23_airdrop_inbound`) must be
  removed, or two watchers race on `mon0`.
* **Root shell.** Plain `adb shell su -c` can be denied sysfs and `/data/app`; run scripts detached via
  `setsid` in init's mount namespace and log to a file (see `AGENTS.md`).
* **Useful counters:** `/sys/module/qca6490/parameters/passthru_rawtx_{sent,failed,retried,queued}`,
  `passthru_amsdu_{aggregates,subframes}`, `/sys/class/net/mosey0/statistics/{tx,rx}_bytes`.
* **Mac side:** `/usr/bin/log show --predicate 'process == "sharingd"'`. zsh shadows `log`. The Mac
  needs a click on Accept for each transfer.

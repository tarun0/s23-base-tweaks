# Inbound AirDrop research log

Goal: Mac/iPhone → S23 AirDrop. Keep the verified outbound path and the `mosey_airdrop` module intact.
Plan: `~/.commandcode/plans/inbound-airdrop-s23.md`. Rules: `AGENTS.md`.

## 2026-11-24 00:20–00:35 — Phase 0: stock monitor capability

Environment: SM-S911U1, S911U1UEU8GZIF, kernel `5.15.197-android13-8-34343818-abS911U1UEU8GZIF`,
root via DFRoot/KernelSU. `mosey_airdrop` active; outbound works.

Tools: `tools/inbound/nl80211tool` (`addmon`, `setchan`, `setphy`, `getchan`), `tools/inbound/inject`
(`inject`, `capture`), `tools/inbound/monitor-probe.sh`. All phone commands went through
`tools/inbound/phone-run.sh`.

### Results

| Probe | Result |
|---|---|
| `addmon 0 mon0` | ok; `mon0` is `link/ieee802.11/radiotap` |
| `setchan mon0 2437 / 5745 / 2412` | **EBUSY** for all, with the interface DOWN, with STA up and with WiFi disabled |
| `setphy 0 2437 / 5745` | **EBUSY** |
| `getchan mon0` | ENOENT (no `NL80211_ATTR_WIPHY_FREQ`) |
| `/sys/class/net/mon0/monitor_mode_channel` | exists, mode `0220 root:root`; writes fail `Permission denied` even as root and with SELinux permissive |
| `mon0` RX counters | 0, with STA on ch 52, with WiFi disabled, and 12 s after `ip link up` |
| `inject capture mon0 4` | 0 frames every time |
| dmesg | `__hdd_mon_open: hdd_wlan_start_modules/start_adapters successful`, `Acquire wakelock for STA + monitor mode`; **no** `monitor mode vdev up completed`; `operstate=down` |

### Interpretation

* Standard nl80211 monitor mode is **not usable on this stock qca6490 build**: the monitor vdev never
  reaches “up”, so it neither receives nor injects, and the channel stays locked to the STA channel.
* The sysfs store calls `__osif_vdev_sync_op_start` / `__hdd_validate_adapter` /
  `__wlan_hdd_validate_context`; the refusal is consistent with the vdev not being started, not with
  file permissions (permissive mode did not help).
* Driver strings show an async `monitor mode vdev up` handshake and a “forcefully set” fallback, but no
  timeout/completion appeared in 12 s.
* Approach 1 (monitor-bridge `wonder`) is blocked until (a) the monitor vdev can be forced up via the
  Qualcomm monitor path or driver source, or (b) qcacld is rebuilt with the proper monitor/NDI/PAS
  path (approach 2).
* `wifi-aware0` exists and NAN is supported; OPAirDrop’s **NDI + RAW TX** route remains the strongest
  technical path.

### Repro

```sh
tools/inbound/phone-run.sh "su -c 'sh /data/local/tmp/inbound/monitor-probe.sh'"
tools/inbound/phone-run.sh "su -c '/data/local/tmp/inbound/nl80211tool addmon 0 mon0; ip link set mon0 up; /data/local/tmp/inbound/inject capture mon0 4'"
```

## 2026-11-24 00:36–01:00 — Track D: BLE advertisement (negative, decisive)

Full write-up: [`ble.md`](ble.md). Built `net.s23tweaks.bledrop` (`src/bledrop/`, 17 KB APK), which
advertises byte-for-byte what Mosey's `btn.v()` advertises, optionally with `_airdrop._tcp` mDNS and an
HTTP listener. Installed via `tools/inbound/ble/run-test.sh`, removed afterwards.

| # | Phone advertises | Mac (`sharingd`, debug capture) | Finder AirDrop |
|---|---|---|---|
| A | Mosey body `05 12 00*8 01 <8 random> 00`, FCF1 UUID, 31-byte record | 0 `AirDropNW.BLE` messages; body never seen | No People Found |
| B | A + mDNS `_airdrop._tcp` `flags=489` + HTTP on 8653 | mDNSResponder sees it on en0 (`dns-sd`: `Add 2 14 … bledrop`), `sharingd` logs `AWDL not yet available for serviceName` 75 ms later | No People Found |
| C | Apple's exact layout `05 12 40 aabbcc 00000000 03 1122334455667788 00` | 0 `AirDropNW.BLE` messages | No People Found |

Apple's Type-5 body layout (recovered from the Mac's own advertisement): flags (0x40 = temp auth tag) /
3-byte auth tag / 4-byte contact hash / version 0x03 / four 16-bit AirDrop-ID hashes / 0x00. Mosey sends
the same 18-byte body with flags 0, no auth tag, version 0x01 and random hashes.
**The Mac's AirDrop peer list comes only from the Bonjour (`AirDropNW.Discovery`) browser and drops
non-AWDL endpoints; a BLE-only advertisement or mDNS over Wi-Fi cannot make it list the phone. AWDL
frames are mandatory.** Mosey's receive path is otherwise complete (mDNS + `/Discover` `/Ask` `/Upload`
HTTP server); the missing piece is the interface it publishes on.

## Tracks

| Track | Branch / worktree | Agent | Status |
|---|---|---|---|
| A monitor-bridge wonder | `inbound/monitor-wonder` | bg-1-06320ee6 | **done (blocked)** — RX + channel work via sysfs; TX on mon0 is discarded (host vdev-up missing) |
| B qcacld PAS/NDI | `inbound/pas-ndi` | bg-2-3a80979f | running |
| C newer Mosey app / flags | `inbound/mosey-app` | bg-3-d141a17f | running |
| D BLE discovery bridge | `inbound/ble` | bg-4-8ddb21ae | **done — negative: BLE and mDNS-over-Wi-Fi ignored; AWDL mandatory** |
| E protocol/porting analysis | `inbound/research` | bg-5-5e060936 | running |

## 2026-11-24 00:45 — tracks launched; outbound baseline re-verified

* Worktrees: `s23-work/wt/{monitor-wonder,pas-ndi,mosey-app,ble,research}`.
* Outbound still intact after Phase 0: root (`u:r:ksu:s0`), `pm path com.google.android.mosey`,
  `IMoseyService/default: found`, the `moseyrun` loop and `mosey_server` running, Wi-Fi connected.
* `tools/inbound/test-candidate.sh`: push + insmod + dmesg + rmmod harness for candidate `.ko`s
  (uses the phone lock; `KEEP=1` leaves a module loaded for an interface test).

## 2026-11-24 00:55 — NAN interface probe: firmware reboot (DO NOT REPEAT)

`nl80211tool addif 0 nan0 12` (`NL80211_IFTYPE_NAN`) froze adb and **rebooted the phone** (~60 s).
Root and the module returned on boot; `/sys/fs/pstore` is empty, so there is no crash dump.

Conclusion: direct `NL80211_IFTYPE_NAN` creation is unsafe on this firmware. OPAirDrop’s NDI path
must go through the driver’s own create/START flow, not raw nl80211. NDI is advertised by the firmware
(`wifi-aware0`, NAN capabilities) but not directly creatable by userspace — approach 2 needs the
driver, and no track should call `addif ... 12` again.

## 2026-11-24 00:58 — duplicate daemon fix (module v1.0.1)

A late KernelSU/DFRoot load ran `service.sh` twice and started two `moseyrun` loops / two
`mosey_server` processes. `extras/mosey-only/service.sh` now exits if a loop is already running; the
phone was restarted with exactly one loop. Rebuilt module: `out/mosey-airdrop-v1.0.1.zip`,
SHA-256 `61f37ed96eb94b8ca7f90f65dab858aea58d74db5c961a8964d310dc45b3f5ee`.

## 2026-11-24 01:05 — guard verified; kernel sources arriving

* Ran the installed `service.sh` twice: `mosey_server` count stayed **1**, and the log gained two
  “already running” lines. The v1.0.1 guard works.
* Shared source tree `<workdir>/src`: `SM-S911B_17_Opensource.zip`
  (641 MB) + unpacked tree (4.5 GB total). `SM-S928B` still pending.

## 2026-11-24 01:20 — reboot recovery test + late-mount fix (module v1.0.2)

Controlled reboot with no screen lock: USB returned after ~148 s, `input keyevent WAKEUP` +
`wm dismiss-keyguard` + swipe, and root came back from DFRoot Start at Boot without a manual tap.
The module log shows a **late** sequence: `service.sh` at 93 s (“Mosey not mounted”), `post-fs-data`
mounted at 95 s, loop started at 112 s. A check at boot_completed was too early.

The mount arriving after PackageManager’s scan is a real race on DFRoot’s soft reboot. `service.sh`
v1.0.2 now waits up to 90 s for the mount, and if it was not present when the service started it
restarts the framework once (`/dev/mosey_fw_restarted` marker) and drops the stale `package_cache`
entry, so PMS rescans Mosey. Verified end state after recovery: `pm path`, `IMoseyService`, 1 daemon,
9 mounts.

## 2026-11-24 01:20 — research track (bg-5) results

`docs/inbound/porting-map.md` (432 lines). Source acquired: `SM-S911BXXUAGZIF`, 672,580,936 B,
SHA-256 `fb9abae2…a167`.

* **Every RAW primitive OPAirDrop uses exists in the S911B tree**: `WMI_VDEV_TYPE_NDI`=7,
  `mlme_get_vdev_types()`, mgmt_txrx, aux monitor RX (`dp_rx_mon_dest_1.0.c`), RX MAC filter, RAW
  decap, NAN_DATA peers, ADDBA, and `wma_mon_mlme_vdev_up_send()`.
* **None of the PAS/Wondertap layer exists** (`passthru`/`wonder` = 0 files); that layer is the port,
  ~3,200 lines across 8 patches written for 6.6/peach-v2 and to be re-aimed at 5.15/qca6490.
* **MVP-1** (discovery + a 4 KB file, OPAirDrop Stage 23) needs 3 of 8 patches: NDI lifecycle,
  PAS→NDI firmware type, RAW TX, monitor RX.
* Monitor is blocked **in source**: `hdd_set_monitor_mode_freq()` waits for a firmware vdev-UP event
  that this firmware never sends.
* Type 9 passthru does not exist here; NDI 0x7 is the right firmware identity.
* owly’s own table marks WCN6855 / `17cb:1103` as “can’t create the monitor interface” — same wall.

**Caveat:** the track’s first suggested test (create an NDI interface directly) is exactly what
rebooted the phone in the 00:55 entry. The NDI test must go through the driver’s own create/START
path after the build, not raw nl80211.

## 2026-11-24 01:30 — v1.0.2 late-mount path verified; concurrent start race -> v1.0.3

After another DFRoot soft reboot, KernelSU’s userspace did not come up on its own; the automated
DFRoot tap (`am start -n df.root/.MainActivity` + `input tap 540 618`) restored root in 15 s. The
module then ran the v1.0.2 late path exactly as designed:

```
181.70 Mosey mounted into /system_ext
181.93 Mosey mounted after service start; restarting the framework once
197.76 framework back
198.15 mosey_server loop started
```

End state: `pm path`, `IMoseyService/default: found`, 9 mounts, one `mosey_server`. A second
`service.sh` instance raced the first and both passed the `ps` guard, leaving **two loop shells**.
v1.0.3 adds an atomic `/dev/mosey_loop.lock` (mkdir) around the check+start so only one instance can
start the loop. Zip: `out/mosey-airdrop-v1.0.3.zip`,
SHA-256 `3169237a33dc1a64208808e0d28d249d86bf9f30565dd1fdd1e5f6baebd42ad6`.

## 2026-11-24 01:40 — atomic start lock verified

Two `service.sh` instances started concurrently leave exactly **1** loop shell and **1**
`mosey_server`; the log shows one taking the lock and the other seeing the existing loop. Added
`tools/inbound/root-if-needed.sh`, which waits for USB, wakes/unlocks, and taps DFRoot’s LAUNCH ROOT
when KernelSU userspace did not come up by itself.

## 2026-11-24 01:50 — BREAKTHROUGH: NAN/NDI works once the ini enables it

The stock ini had no `gEnableNanSupport`; the driver default is off, so Wi-Fi Aware attach failed with
`os_if_process_nan_enable_req: Unable to send NAN Enable request`. `tools/inbound/nan-enable-test.sh`
bind-mounts a copy of `/vendor/etc/wifi/qca6490/WCNSS_qcom_cfg.ini` with:

```
gEnableNanSupport=1
genable_nan_datapath=1
```

and reloads `qca_cld3_qca6490.ko`. `tools/inbound/nan-test` (a 12 KB Wi-Fi Aware app) then attaches
and publishes successfully:

```
NANTest: available=true ... attached ... publish started
qca6490: target_if_nan_dmesg_handler: NAN_ENABLE status=0 (0 == success)
qca6490: hdd_ndi_drv_ndi_create_rsp_handler: NDI interface successfully created
qca6490: NAN_START_CLUSTER cluster_addr=xx:xx:xx:xx:xx:xx
qca6490: NDP_MY_COMMITTED_SCHEDULE mhz=2437 ... / mhz=5745 ...
qca6490: NAN_PUB_START handle=1
```

`ip link` shows `wifi-aware0` and **`aware_data0`** (NDI, `xx:xx:xx:xx:xx:xx`). Wi-Fi stayed
connected to the home 5 GHz Wi-Fi (STA+NAN concurrency works). This is the exact primitive OPAirDrop uses, and it
means the firmware does complete a non-STA vdev UP and schedules channel 149 slots.

**State:** the ini bind and the reloaded driver are live until the next reboot; a reboot restores
stock. Re-run `tools/inbound/nan-enable-test.sh` to restore it. The outbound AirDrop module is
unaffected.

## 2026-11-24 02:00 — monitor vs NAN; this Mac supports NAN

After the driver reload the wiphy is `phy1`. With a NAN cluster active, `addmon 1 mon0` fails:
`policy_mgr_check_num_of_sta_sessions: cannot add monitor mode, due to 4 sta interfaces`
(ENODEV/EINVAL). Monitor cannot coexist with the current STA/NAN session set, so the aux-monitor
part of the OPAirDrop port needs the driver patch too.

This Mac (M3 Max, macOS 27.2.1) exposes `DriverKit_IO80211NAN` (Wi-Fi-Aware Discovery),
`DriverKit_IO80211NANIR` (Wi-Fi-Aware Data) and `DriverKit_IO80211AWDL` (AirLink); PHY modes
a/b/g/n/ac/ax. Both ends now have NAN. Whether Apple’s AirDrop uses NAN on macOS 27 (and which
service name/protocol) is the open question; the qcacld NDI+RAW port remains the AWDL route.

## 2026-11-24 02:10 — macOS AirDrop still uses AWDL, not NAN

`sharingd` on this macOS 27.2.1 contains the AWDL stack (`_awdlInterface`, `_awdlInfo`,
`SDAirDropAWDLSingleBandManager`, `_airdrop._tcp`, `_airdrop-alt._tcp`, `_airdrop-%@._tcp`) and no
Wi-Fi-Aware/NAN strings. So the Mac’s NAN interfaces are not the AirDrop transport on this OS; NAN on
the phone is useful as OPAirDrop’s **firmware identity** for the AWDL backend, not as a direct Apple
interop channel.

Also: after the driver reload the wiphy index is `phy1`; `monitor-probe.sh` now auto-detects it.
## 2026-11-24 00:30–01:10 — Track C: newer Mosey app + Phenotype (branch `inbound/mosey-app`)

Pulled `thelok1s/mosey-extended` @ `7656696` (33 MB base.apk + 3 splits + `phenotype_patch.db`);
compared it against the installed 27391 build with jadx and `aapt2`; then three phone experiments
(package event, app downgrade attempt, app launch) and a correctly-linked Phenotype patch.

**Verdict: a newer app or a flag patch does not fix inbound.** Key facts (details and commands in
[`mosey-app.md`](mosey-app.md)):

* The repo's app is **older**: `versionCode 16753 / 1.0.884643880 / targetSdk 36` vs the installed
  `27391 / 1.0.927074190 / targetSdk 37`. `pm install-commit` refuses it for a preloaded system app:
  `INSTALL_FAILED_VERSION_DOWNGRADE`.
* Manifest and the Apple-BLE advertisement (`addManufacturerData(76, …)` + service `FCF1` in
  `btn.java`/`bna.java`) are byte-for-byte equivalent; the app has **no Wi-Fi Aware/NAN** at all
  (BLE advertise + `NsdManager` + IP).
* aconfig `45713369` (which gates every `Mosey invoking …` provider method) **defaults to true** in both
  builds (`a.c(…, "45713369", true)`) and has no Phenotype override → not a blocker. Its config package
  `mosey_app_android#com.google.android.mosey` (id 1638) is already registered, so "launch the app once"
  is not a missing step either (verified by starting the process; nothing changed).
* GMS resolves the provider (`cmd package query-services -a com.google.android.nearby.SHARING_PROVIDER`
  → exactly 1, enabled, `PROVIDER_VERSION=1` ∈ accepted `{1,2}`) and holds the bind permission, but
  **never binds it**. The binder is GMS's external-provider registry (`evsg.a` →
  `btnc.e(… "NearbyExternalProviderRegistry")`), and the registry is only started by
  `NearbySharingChimeraService.ae()`, i.e. when GMS's *own* Nearby Sharing has a foreground sharing
  state. That log line (`Starting external provider registry if not running`) **never appears** on this
  phone; on Samsung GMS's tile is disabled ("Disabled Nearby Share tile on Samsung SDK device") and
  `com.samsung.android.app.sharelive` only binds GMS as an `ExternalClientBridge` *client*.
* Phenotype patch (`sharing_package_whitelist_check_bypass=1` + `sharing_enable_debug_logs=1`, linked to
  the live `committed_experiment_state_id` 689580, DB backed up first) changed nothing — no bind, no
  advertiser. Also learned: the live DB is `/data/data/com.google.android.gms/databases/phenotype.db`
  (23.6 MB); `/data/user_de/0/…/phenotype.db` is an 81 KB stale leftover, and an override is only read
  when linked through `experiment_states_to_overrides`.

All phone changes were reverted (`pm uninstall com.google.android.mosey` → system 27391 restored;
override rows 3/4 and their links deleted; `/data/local/tmp` cleaned). `mosey_airdrop` was not modified
and its three mounts were verified intact at the end.


## 2026-11-24 01:15 — control qca6490 build validated on the phone

`out/qca6490-control.ko` (stripped 23 MB, vermagic exact, `name=qca6490`, built from S911B source) loads
and **works**: firmware `con_mode 0x0`, `wlan0` associates to the home 5 GHz Wi-Fi at 468 Mbps, Mosey service stays
up, and Wi-Fi Aware attach/publish works (`aware_data0` created). The earlier “broke Wi-Fi” was a
harness bug — it enabled Wi-Fi before the HAL was ready and then checked too early — plus one transient
USB/adb drop that killed the foreground shell. `test-qca-driver.sh` now retries the enable, and
`tools/inbound/swap-qca-driver.sh` runs it **detached** in init’s namespace under the phone lock, so an
adb blip cannot kill a swap/rollback.

The S911B build toolchain is therefore validated for the PAS/NDI step.
### Correction — 2026-11-24 (track A, `inbound/monitor-wonder`) — read this before trusting the table above

Three of the Phase-0 conclusions were wrong, and they were wrong because of one detail: the sysfs
bandwidth argument.

* **The monitor vdev does capture real frames on any channel we choose.** The sysfs file takes
  `"<freq_mhz> <ch_width_enum>"` (0 = 20 MHz), not MHz. Phase 0 wrote `20`, the driver answered
  `wlan_hdd_set_mon_chan: invalid BW received 20`, and the sysfs store returned the byte count anyway,
  so the write looked successful. With `echo "5745 0" > /sys/class/net/mon0/monitor_mode_channel`:
  161 frames in 6 s on 5745, 124 frames in 5 s on 2437 (77 beacons), radiotap channel field = the
  requested channel, `rx_packets` climbing. `send_vdev_start_cmd_tlv: vdev_id 1 freq 5745 …` in dmesg.
* **`setchan`/`setphy` `EBUSY` is cfg80211, not the driver.** `cfg80211_set_monitor_channel()` refuses
  while any non-monitor wdev exists (`wlan0`, `p2p0`, `wifi-aware0`) — with the interface down and
  Wi-Fi off too. nl80211 channel set is therefore impossible on this phone, but the driver's own
  sysfs path is not.
* **The monitor interface is RX-only anyway.** TX on `mon0` is discarded: 25 probe requests produced
  0 `tx_packets`, 0 `tx_dropped`, and no probe response to `mon0`'s MAC, while the driver never logs
  `monitor mode vdev up completed` and instead times out after 12 s
  (`wlan_hdd_set_mon_chan: monitor vdev up event time out vdev id: 1`), leaving `operstate=down`.
  The host-side vdev-up completion is the real blocker, not the radio.
* Also: each monitor create/delete cycle leaks a policy-manager "sta session"; after ~4 the driver
  refuses `addmon` with `policy_mgr_check_num_of_sta_sessions: cannot add monitor mode, due to 4 sta
  interfaces` (Wi-Fi toggle does not clear it, driver reload/reboot does). And the wiphy index is not
  always 0 — read `/sys/class/ieee80211/phy*/index`.

Detail, commands, dmesg and the source-level trace: [`monitor-wonder.md`](monitor-wonder.md).



## 2026-11-24 01:30 — AWDL RX confirmed from the Mac

With `mon0` tuned via `echo "5745 0" > /sys/class/net/mon0/monitor_mode_channel` and Finder's AirDrop
open, the sniffer captured 27–52 Apple action frames in 20–35 s:
`body 7f 00 17 f2 08 10 03 00` (vendor action, Apple OUI), 1,156 bytes, from `xx:xx:xx:xx:xx:xx`
(the Mac's AWDL MAC). Full output: [`awdl-capture-5745.txt`](awdl-capture-5745.txt).

This proves the radio can receive AWDL on channel 149. TX on `mon0` is the blocker (host vdev-up
completion missing), so the wonder/NDI backend with RAW TX remains the required piece.

## 2026-11-24 01:50 — post-swap health and recovery recipes

* Outbound gate re-verified on the stock driver after the swap/monitor work: ShareLive logs
  `isTrustedMoseyInstall=true`, `protocol = 31`, `IMoseyService` found, one `mosey_server`, Wi-Fi
  connected. The custom/control driver and NAN experiments did not disturb the Mosey module.
* After repeated driver swaps Wi-Fi can come up “enabled but not connected”. Reliable recovery:
  disable Wi-Fi, `stop wpa_supplicant` + both wifi HALs, `start` them, then enable; it reconnects in
  ~8 s.
* Each `mon0` create/delete leaks a policy-manager STA session; after ~4 cycles `addmon` fails with
  “cannot add monitor mode, due to N sta interfaces”. Reload the driver (or reboot) before a sniff.

## 2026-11-24 02:00 — PAS stage-2a runtime checkpoint (intermediate)

`wt/pas-ndi/out/qca6490-pas.ko` (23 MB, exact vermagic, `passthru_fwtype` default 7=NDI) loads and
works: Wi-Fi associates, `IMoseyService` stays up; rolled back to stock afterwards. It does **not** yet
export `qca_s23_wonder_priv` or the Wondertap provider (0 matching symbols), so `wonder.ko` cannot
attach to it. The PAS track is still building; this only validates that the PAS plumbing does not
disturb normal Wi-Fi at load.

## 2026-11-24 02:10 — both build tracks are compiling the S24 Wondertap provider

* B (`pas-ndi`): `b6490-s24.log` is compiling the S24 qcacld and reached
  `wlan_hdd_wondertap.o`; it added `src/pas-ndi-patch/s24_fwtype.py` and
  `build/build-qca6490-s24.sh` (S24 tree + qca6490 + fwtype).
* G (`s24-wondertap`): `build-qca6490-s24.sh` is compiling the patched S24 qcacld
  (`bq24-control-patched.log`); `src/qcacld-patch/apply.sh` now takes `Q=` and requires the compat
  header on the compile line.
* Both converge on Samsung’s Wondertap provider for qca6490. No `.ko` yet; watcher `mw2b0pu4` is
  armed for the next artifact.

## 2026-11-24 02:20 — S24-tree qca6490 control validated

`wt/s24-wondertap/out/qca6490-s24-control.ko` (27 MB, exact vermagic, `name=qca6490`, built from the
S24 qcacld with the S23 cnss compat patch against the 5.15 kernel tree) loads and works: Wi-Fi
associates, `IMoseyService` up; rolled back to stock. The S24-tree toolchain is validated for the
Wondertap variant, which is compiling now (`bq24-wondertap.log`).

## 2026-11-24 02:25 — Wondertap build: two -Werror implicit declarations

`bq24-wondertap.log` (S24 qcacld as qca6490) fails two objects with
`-Wimplicit-function-declaration`:

* `lim_assoc_utils.c`: `lim_update_passthru_config`
* `wlan_mlme_vdev_mgr_interface.c`: `lim_passthru_mlme_vdev_disconnect_peers`

Both prototypes in `lim_utils.h` are inside `#ifdef DRIVER_PASSTHRU_MODE` (the **bare** macro; there is
an `#else` inline stub), with definitions at `lim_utils.c:9214/9264`. The build passes
`CONFIG_DRIVER_PASSTHRU_MODE=y`; the LIM/MLME objects evidently do not see `DRIVER_PASSTHRU_MODE`
defined. Likely fix: add `-DDRIVER_PASSTHRU_MODE` to the KCFLAGS for those objects (or ensure the config
header defines it). The build continues with `-k`; G is iterating. Not a blocker yet.

## 2026-11-24 02:35 — Wondertap build failed (6 errors, fixable)

`bq24-wondertap.log`: make exit 2; the 27 MB `.ko` is stale/partial (no provider symbols, no
`wonder.ko`). Errors:

1. `lim_assoc_utils.c`: `lim_update_passthru_config` implicit — `#ifdef DRIVER_PASSTHRU_MODE` guard.
2. `wlan_mlme_vdev_mgr_interface.c`: `lim_passthru_mlme_vdev_disconnect_peers` implicit — same guard.
3–6. `wlan_hdd_wondertap.c`: `policy_mgr_get_ml_sta_info_psoc`,
   `policy_mgr_sta_ml_link_enable_allowed`, `policy_mgr_mlo_sta_set_link` implicit — the qca6490
   profile does not provide the 11be/MLO policy APIs the S24 code assumes.

Likely fixes: add `-DDRIVER_PASSTHRU_MODE` to KCFLAGS, and either enable the 11be/MLO config for the
build or stub the three MLO calls in `wlan_hdd_wondertap.c` (the S23 base is Wi-Fi 6E; MLO is not
needed for the wondertap path). G is iterating; B has its own S24 build in flight.

### Wondertap error root causes (checked in the source)

* **MLO (4 errors):** `wlan_hdd_wondertap.c` calls `policy_mgr_get_ml_sta_info_psoc`,
  `policy_mgr_sta_ml_link_enable_allowed`, `policy_mgr_mlo_sta_set_link` but does **not** include
  `wlan_policy_mgr_api.h`; those prototypes are unconditional in that header. Add
  `#include "wlan_policy_mgr_api.h"` (no MLO config needed).
* **LIM (2 errors):** `lim_assoc_utils.c` includes `lim_utils.h`, and the source header’s
  `#ifdef DRIVER_PASSTHRU_MODE` block has an `#else` inline stub — so a correct include always
  declares the calls. The build tree’s copy (`/work/b24q/.../lim_utils.h`) is therefore stale or the
  patch removed the block. Re-copy the S24 `lim_utils.h` and add `-DDRIVER_PASSTHRU_MODE` (also needed
  for the definitions in `lim_utils.c`).

## 2026-11-24 02:50 — track B final; the 5.15 kernel-API gap is the remaining build blocker

B’s final state (branch `inbound/pas-ndi`, commit `9c4a532`):

* `qca6490.ko` control: 0 errors, 493/493 imported CRCs match the phone, vermagic exact.
* `qca6490-pas.ko`: same import set (ABI-neutral); loaded and Wi-Fi worked (runtime test in this repo).
* `qca6490-s24pas.ko` (30,967,936 B): the S24 qcacld + qca6490 profile compiles with `errors=0`, but
  modpost leaves **8 undefined 6.1 kernel APIs**:
  `__page_frag_cache_drain`, `stack_trace_print`, `stack_trace_save_tsk`, `page_frag_alloc_align`,
  `page_frag_free`, `dev_open`, `regulatory_set_wiphy_regd_sync`, `cfg80211_tid_to_link_map_change`.
  These are kernel-side, not host-code: the S24 driver assumes 6.1.

Conclusion: the S24 tree contains Samsung’s full PAS/wondertap implementation **including a qca6490
profile**, so the host layer is solved; what remains is a 5.15 compat shim for those 8 symbols and then
`wonder.ko`. Delegated to bg-8 (worktree `wt/pas-ndi`, clean): compat header / targeted patches,
rebuild, `kocompat` gate (zero mismatches), then `wonder.ko` against the new `Module.symvers`.
Nothing new was loaded on the phone; it stays on stock with outbound intact.

## 2026-11-24 02:55 — convergence: both S24 builds export the Wondertap provider

* B `qca6490-s24pas.ko` (30,967,936 B) and G `qca6490-wondertap.ko` (30 MB, rebuilt with 11be/MLO)
  both export `qca_s23_wonder_priv` (`__ksymtab_gpl` + CRC), so `wonder.ko` can bind to either.
* Both have the **identical 8 undefined 6.1 kernel APIs** (`__page_frag_cache_drain`,
  `stack_trace_print`, `stack_trace_save_tsk`, `page_frag_alloc_align`, `page_frag_free`, `dev_open`,
  `regulatory_set_wiphy_regd_sync`, `cfg80211_tid_to_link_map_change`). The host/PAS/Wondertap layer is
  therefore solved; one 5.15 shim unblocks both builds.
* bg-8 owns that shim and the `wonder.ko` build. Phone remains on stock; nothing loaded.

## 2026-11-24 03:00 — wonder.ko built (G) but not load-valid; bg-8 shim in progress

* G’s `wonder.ko` (113 KB) has exact vermagic, `name=wonder`, `depends=qca6490`, and expects
  `qca_s23_wonder_priv` CRC `2f7c5740` (matching the driver’s Module.symvers). But it was linked with
  **no `Module.symvers`** (“Symbol version dump Module.symvers is missing”), so `ieee80211_*` and the
  other imports carry no CRCs. It must be rebuilt with `KBUILD_EXTRA_SYMBOLS` = the driver’s
  `Module.symvers` + the phone/kernel symbol list before it can be trusted.
* bg-8 has written `src/qcacld-patch/s23_kapi_compat.h` + `s23_kapi_callsites.py`: local 5.15
  implementations of the 8 APIs, resolving only through symbols the phone’s modules already publish
  (`__alloc_pages`, `__free_pages`, `regulatory_set_wiphy_regd`, `dump_stack`, rtnl), with call-site
  renaming to `s23_compat_*`. Build/validation next.

## 2026-11-24 03:10 — wonder.ko passes the phone CRC gate

`kocompat` on G’s rebuilt `wonder.ko` against the phone’s 366 modules:

```
wonder.ko: 74 imports, 0 CRC mismatches, 1 not seen in target; depends=qca6490;
vermagic=5.15.197-android13-8-34343818-abS911U1UEU8GZIF SMP preempt mod_unload modversions aarch64
   unseen qca_s23_wonder_priv
```

The only unseen symbol is the provider our driver exports. So the wonder module is **ready**; the sole
remaining gate is a driver module that loads (0 undefined symbols) and exports `qca_s23_wonder_priv`
with CRC `2f7c5740`. G’s NDI/FW-type build is compiling; bg-8’s 8-symbol compat build is the other path.

## 2026-11-24 03:15 — G’s NDI driver: provider yes, still 8 undefined

`qca6490-wondertap-ndi.ko` (30 MB, 02:05, exact vermagic, exports `qca_s23_wonder_priv`) still has the
same 8 undefined 6.1 kernel APIs, so it cannot load. G’s track did not include the kernel shim; the
`/work/b24k` compat build (bg-8, FWTYPE=1, 11be/MLO) is now the only path to a loadable driver.
`wonder.ko` remains CRC-clean and ready.

## 2026-11-24 03:25 — wonder is UP; the driver’s Wi-Fi bring-up crashes the phone

**Working sequence (verified on the phone):**

1. Load the patched qca6490 driver. Wait for its reinit to finish — the provider is temporarily NULL while
   `hdd_wlan_re_init` runs.
2. `insmod wonder.ko` **after** the reinit. Result:
   `[wonder][mac80211] Wonder Virtual Soft-MAC Driver loaded successfully.`,
   `[wonder][wondertap] Registered new vendor operations`,
   `wonder: connected to wlan ver 10 (wonder ver 10)`, and a new phy named `wonder`.

**Two fixes that made it work:**

* `wonder_set_custom_regulator()` (self-managed custom regdomain in the S24 `reg.h`) made
  `ieee80211_register_hw()` return `-12` on this 5.15 kernel. Skipping it (using the phone’s global
  regdomain) is enough; see `src/wonder-patch/wonder_mac80211.c`.
* Load order: an immediate `insmod wonder` after the driver sees
  `Wondertap provider not registered`; the provider is non-NULL after the reinit. A probe module
  (`src/wonderprobe`) read `qca_s23_wonder_priv=…`, `ver=10`, `ops=…` at that point.

**Candidate driver:** G’s `qca6490-wondertap-ndi.ko` registers the provider. bg-8’s 0-undefined
`qca6490-s24pas-kapi.ko` does **not** (it was built without the PAS provider config): it loads, but
wonder reports `Wondertap provider not registered`. Its kernel-API shim itself is valid
(504 imports, 0 CRC mismatches).

**Crash:** enabling Wi-Fi (starting both HALs + `cmd wifi set-wifi-enabled enabled`) with the patched
driver **and wonder already loaded** made the phone disappear from USB/Wi-Fi ADB — a firmware assert or
boot loop. The patched driver never brought the STA up in earlier tests either (`wlan0` stayed DOWN).
A reboot should restore the stock driver (nothing was written to a partition); the phone is currently
offline and needs to come back before further tests.

**Implication for inbound:** ShareLive’s Receive tab requires “Wi-Fi on”, but the patched driver’s
Wi-Fi bring-up is the crash trigger. Next attempt should either (a) fix the S24 driver’s STA bring-up
(11BE/MLO config is not a Samsung-shipped qca6490 config), or (b) drive the Mosey native service
directly so the `wonder` radio runs without enabling the STA.

## 2026-11-24 07:35 — Mosey binder reachable; synthetic start is not valid

* Built a native `libbinder_ndk` client (`src/moseyctl/moseyctl.c`) after `app_process` was killed by the
  platform. It associates an `AIBinder_Class` with the Mosey descriptor and reaches
  `com.google.android.moseyservice.IMoseyService/default`: **version = 3**.
* `start` (transaction 1) needs the app’s Samsung parcelable `bul`: `dfm.aQ`’s leading `1`, then
  `int[] a`, `IBinder b`, `int c = Integer.MAX_VALUE`, `byte[] d`. Empty/null values are rejected with
  `EX_ILLEGAL_ARGUMENT`, and a synthetic request **panics `mosey_server`** (SIGABRT in
  `mosey_server::main`, restarted by the module loop). The `d`/fds must come from the real share request.
* With the patched driver, enabling Wi-Fi (framework state or HALs) crashes/reboots the phone. Stock
  driver restored; Wi-Fi re-enabled. The open routes are (a) capture a valid `bul` start request from the
  app’s own share session, or (b) fix the S24 driver’s STA bring-up without the 11BE/MLO shim so
  ShareLive’s Receive tab can call Mosey directly.

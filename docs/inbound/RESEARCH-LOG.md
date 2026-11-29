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

## 2026-11-24 07:55 — `start` reproduced natively; the WCN6855 firmware dies in the PAS HW-mode change

The "capture a real `bul`" problem is solved without Frida: the whole `start` path is reproduced from a
native client, and it gets past every layer up to the qca6490 firmware.

### What `bul` and `bix` actually are (decompiled from MoseyApp 27391)

* `bmc.d(int[] a, IBinder b, byte[] d)` → `bul{c=Integer.MAX_VALUE}` → `IMoseyService.start`
  (transaction 1). `b` is a bare `new Binder()` (MoseyController), used only for death notification
  ("Mosey caller is dead. Disabling mosey") — **not** a typed callback, so any local binder replays.
* `a` = the AWDL channel list (e.g. `[6, 44, 149]`). The daemon rejects an empty list
  ("Channel list cannot be empty").
* `d` = a `bix` protobuf built by `boe.q()`: field 1 dual-band, 2 sta_freq, 3 channel_hopping, 4 ampdu,
  5 amsdu, 6 rate_adaptation, 7 amsdu-mode, 8 targeted-utilizations, **9 channel_bandwidth (0=20 1=40
  2=80 3=160 4=320)**, 10-14 timers/slots, 15 repeated `ChannelBandPair{band,channel}`. No fds, no
  opaque blob — only the config values the app reads from its own `cyw` flags.
* Country code is **not** in `bix`; it arrives through `update(String cc, byte[] cfg)` (transaction 3),
  which caches it and applies it on the next start.

### Native client (`src/moseyctl/moseyctl.c`)

* A remote binder needs a class associated with its **exact** descriptor before `transact`; newer
  libbinder_ndk returns "Class must be defined for a remote binder transaction" otherwise.
  `AIBinder_getClass()` returns NULL for the service, so define/associate
  `com.google.android.moseyservice.IMoseyService` directly. `version` now returns 3.
* `start <channels> [d_hex|-|@file] [hold]`, `update <cc> [cfg]`, `run <cc> <channels> <d> <hold>`.
  `src/moseyctl/mkbix.py` emits the `bix` bytes.

### Proven on the phone

1. **Stock driver, no wonder:** `start 6,44,149 4802` is parsed end to end:
   `startMoseyConfig is: Some([72, 2])` → `Starting mosey on channels [6, 44, 149]` →
   `Decoded StartMoseyConfig: ... channel_bandwidth=ChannelBandwidth::Mhz80 ...` →
   `Starting radio with channels [6,44,149]` → `init_driver: Could not find wiphy <wonder>`. Clean
   error, daemon survives. This validates the parcel and the config mapping without any driver work.
2. **Patched driver (kapi) + `wonder.ko`, Wi-Fi off:** `start` creates `wonder0` on phy `wonder`,
   switches to Ch6, then fails `if_up` with EINVAL:
   `[wondertap] Init failed: Missing cached settings. flags=0x7`. 0x7 = freq+tx_rate+bssid set,
   **country_code missing**.
3. **`run US 6,44,149 4802`** (update cc=US, then start) clears that check and reaches the real driver:
   * `hdd_trigger_psoc_idle_restart` succeeds (fw reload, FW ready).
   * FW identity: `HW: WCN6850, FW: 2.0.0.11.358.30`; `wma_update_target_ext_eht_cap: Target does not
     support 11BE`; `wma_is_dbs_mandatory: MAC0 does not support both bands 2 DBS is mandatory`.
   * `hdd_open_adapter(QDF_PASSTHRU_MODE)` → vdev opmode 17, logs `sme_get_nss_chain_shift: Device mode
     17 invalid` and `pmo_register_wow_wakeup_events: Skipping ... vdev_opmode 17`.
   * **The firmware RDDMs (crashes)** during the HW-mode change: `wma_hold_req_timer: set dual mac
     config timeout`, `set hw mode req timed out`.
   * `policy_mgr_wait_for_connection_update: wait for event failed` →
     `wlan_hdd_change_hw_mode_for_given_chnl` fails → `__wlan_hdd_set_wondertap_channel: Failed to
     change HW mode`.
   * Cleanup then panics the kernel: `__wlan_hdd_destroy_wondertap_intf` → `hdd_close_adapter` →
     `ucfg_dp_destroy_intf` → `qdf_list_destroy: list length not equal to zero` (`qdf_list.h:141`) →
     **PANIC_ON_BUG** → reboot. Five retries, then SSR + shutdown.

### Where this leaves the driver path

* The vdev **type** (7 NDI vs 9 PAS) is not yet the gate. The crash is earlier: the PAS concurrency
  HW-mode change (`set dual mac config`) resets the WCN6855 firmware, plausibly because there is no STA
  connection to update (`policy_mgr_wait_for_connection_update`), and because the S24 tree drives a
  dual-MAC/MLO model the qca6490 profile does not share.
* Concrete next levers, in order:
  1. Build without `PANIC_ON_BUG` and fix the `ucfg_dp_destroy_intf` cleanup (`qdf_list_destroy` on a
     populated list) so a failed start returns instead of rebooting — then iterate without a reboot per
     try.
  2. Patch `__wlan_hdd_start_wondertap_intf` to set the wondertap channel directly when there is no STA
     (skip `wlan_hdd_change_hw_mode_for_given_chnl`/`policy_mgr_wait_for_connection_update`), i.e. the
     single-band, no-concurrency case.
  3. Only then re-test the vdev type (7 vs 9) against the firmware.
* The Mosey/payload half is done and reusable regardless of how the driver question resolves.

Evidence: live `/dev/kmsg` capture at
`commandcode scratchpad/kmsg.log` (host), sequence 31230-32330; both reboots reproduced the same
`ucfg_dp_destroy_intf` panic.

## 2026-11-24 08:05 — the WCN6850 firmware has no PASSTHRU vdev support (driver path blocked)

Tried the targeted host fix: `src/qcacld-patch/wondertap_nosta.py` skips
`wlan_hdd_change_hw_mode_for_given_chnl()` in `__wlan_hdd_set_wondertap_channel()` when the STA count
is zero (there is nothing for policy_mgr to update, and its `set dual mac config` was crashing the
firmware), then goes straight to `sme_send_channel_change_req()`.

Built `out/qca6490-wt-nosta.ko` (30,973,912 B, exact vermagic, 0 errors / 0 undefined) and loaded it
with `wonder.ko`. The patch is confirmed live:

```
qca6490: [HDD] __wlan_hdd_set_wondertap_channel: S23_NOSTA_SKIP_HWMODE: no STA, setting channel directly
cnss: MHI status cb is called with reason RDDM(4)          <- firmware reset anyway
qca6490: [HDD] __wlan_hdd_set_wondertap_channel: wondertap vdev up failed:5
```

So the firmware resets on the **channel-change request for the PAS/NDI vdev**, independent of the
dual-mac HW-mode change. The vdev create (`hdd_start_adapter`) was fine.

Why: the S24 host layer checks two PASSTHRU firmware capabilities, and this firmware advertises
neither (from the same boot's log, and `fw-api/fw/wmi_services.h`):

| WMI service ext2 bit | Name | Advertised? |
|---|---|---|
| 496 | `WMI_SERVICE_PASSTHRU_VDEV_CHAN_HOP_SCHEDULE_SUPPORT` | **no** |
| 506 | `WMI_SERVICE_PASSTHRU_VDEV_AMPDU_RA_SUPPORT` | **no** |

```
qca6490: [WMI] is_service_enabled_tlv: WMI service ext2 bit = 496 is not advertised by fw
qca6490: [WMI] is_service_enabled_tlv: WMI service ext2 bit = 506 is not advertised by fw
```

Firmware identity: `HW: WCN6850, FW: 2.0.0.11.358.30`, `Target does not support 11BE`, `DBS is
mandatory`. This build predates Samsung's Wondertap/PAS feature; the S24's qca6490-class firmware is
where those service bits exist. **No host-side patch can add a missing firmware capability** — the
PAS/NDI channel change is an unsupported WMI and the firmware asserts.

### What this means

* Samsung's Wondertap/PAS route on this exact S23 firmware is closed. Remaining options, none cheap:
  1. **Firmware swap**: load a qca6490 `amss20.bin`/`phy_ucode20.elf` from a build whose firmware
     advertises 496/506 (S24-class). We do not have one; it is a firmware change, not runtime-only, and
     the project's rule is "no partition writes".
  2. **Native port into the stock driver's NAN/NDI datapath** (which the firmware *does* support):
     the weeks-scale route in `porting-map.md`; would provide raw TX/RX to `mosey_daemon` without PAS.
  3. Accept no inbound on this phone; outbound (S23 → Mac/iPhone) keeps working.
* The Mosey/payload half is done and independent: `src/moseyctl` reaches the daemon, builds `bul`/`bix`,
  and will drive any future radio backend.

Artifacts: `out/qca6490-wt-nosta.ko`; patch `src/qcacld-patch/wondertap_nosta.py`; capture
`commandcode scratchpad/kmsg2.log` (host).

## 2026-11-24 08:30 — all saved panics re-read: the firmware killer is the 11BE/MLO build, not PAS

Pulled every panic the phone kept (`/data/log/dumpstate_lastkmsg_*_KP.log.gz`, `power_off_reset_reason*.txt`)
to `out/crashes/` (gitignored). Six kernel panics today: 00:33 (`__list_add_valid`), 02:24 (`mac_open`),
07:22 / 07:49 / 07:52 / 08:03 (`wlan_objmgr_vdev_release_ref_debug` ← `QDF_BUG` ← `qdf_list_destroy`).

* **Every firmware reset has the same SFR**: `cmnos_thread.c:5054:0x8 Asserted in:0x15b4bf4:0x15c1728, line#233`,
  ~0.72 s after `send_vdev_start_cmd_tlv` + the HTT peer map (`dp_peer_map_ast`).
* **kp2 (02:24, t=5138–5169) is the S24 Wondertap build (`b24q`, 11BE+MLO) doing a plain STA connect**
  to the AP on 5260 MHz — no PAS vdev at all — and it asserts identically, 5 times. Stock `55D` reloads fine.
* kp5/kp6 (PAS start, fw type 9) show the self-peer map arriving with no host peer
  (`dp_peer_map_ast: Peer is NULL for mac <self>`) and then the same SFR.

Conclusion: "blocker 1" (patched driver STA never comes up) and "blocker 3" (PAS channel change kills the
firmware) are **one bug**: the `WLAN_FEATURE_11BE`+`_MLO` host build (enabled only as a compile shim) is
incompatible with this WCN6855 firmware's data path. The missing PASSTHRU service bits 496/506 were a
red herring as the cause of the crash. Next: build Wondertap **without** 11BE/MLO (6 compile errors per
`s24-wondertap.md` §4.2a), panic-on-bug off, then retest STA first, then `start`.

## 2026-11-24 09:10 — no-11BE Wondertap driver: Wi-Fi works, firmware accepts the vdev

`qca6490-wt-nobe-ndi.ko` (`build/build-qca6490-s24-nobe.sh`: WT on, **no 11BE/MLO**
via `src/qcacld-patch/wt_no11be.py`, `PANIC_ON_BUG=n` via `nopanic.py`, fw type 7):

1. **STA works**: `test-qca-driver.sh … 1` → `Wifi is connected to "the home 5 GHz Wi-Fi"`, ping 0 % loss,
   `/sys/module/qca6490/parameters/passthru_fwtype = 7`. First receive-mode build ever to keep Wi-Fi.
2. `wonder.ko` loads on top (phy `wonder`); `moseyctl run US 6,44,149 4802 15`
   (`tools/inbound/wt-start-test.sh`) with STA connected:
   * `vdev_start` for vdev 1 (fw NDI) at 2437 MHz is **accepted** — start response back in 18 ms;
     **no `cmnos_thread.c` assert**.
   * Host side fails: `dp_peer_map_ast: Peer is NULL for mac <self>` (no host self-peer),
     `wma_vdev_start_resp_handler: Failed to get bssid`, `wondertap vdev up failed:15`, vdev delete
     timeout → `cds_trigger_recovery_handler … reason code 33` → host-forced RDDM
     (SFR `mhi_mmio_patched.c:201`, not a fw assert). **No kernel panic, no reboot** (nopanic works).
   * Log: `out/crashes/wt1-nobe-ndi-start.log`.

So the remaining gap is the host NDI lifecycle (self-peer, START-response dispatch, host-only UP) —
OPAirDrop's documented fix set — not the firmware.

## 2026-11-24 09:45 — receive vdev UP end to end; TX works, RX needs the monitor bridge

Driver `qca6490-wt-nobe-ndi-lc.ko` (= no-11BE + `src/qcacld-patch/pas_ndi_lifecycle.py`: host self-peer
for PAS/NDI, START-rsp dispatch, host-only UP):

* STA works; `moseyctl run US 6 4800` → `S23 PAS rsp … status=0` → `host-only UP vdev 1` →
  `[wondertap] Vendor init successful. State set to UP`, `wondertap0: link becomes ready`. 0 fw crashes.
* **The phone's own stack then drove it**: GMS/Quick Share called `update(IN)` + `start([149])`;
  Mosey came up on **5745 MHz / 80 MHz**, the framework moved STA from 5 GHz (`the home 5 GHz Wi-Fi`) to 2.4 GHz
  (the home 2.4 GHz Wi-Fi) for DBS, `Registering synthetic SR TLV for mDNS _airdrop._tcp.local`.
* Ch 44/5220 with STA on 5300 is refused: `STA MCC, CH hopping disabled` (no MCC on this fw).
* **TX works** (wondertap0 tx ≈10/s, no errors), **RX = 0**: the fw (NDI identity) does not hand raw
  AWDL frames up. Mac AirDrop does not list the phone.
* RX plan = OPAirDrop's aux monitor: `wonder-rxbridge.ko` (`src/wonder-patch/wonder_rxbridge.h`,
  param `rxbridge=mon0`) feeds `mon0` frames into `wonder_rx_handler`. `mon0` creation with this
  driver needs `NL80211_MNTR_FLAG_OTHER_BSS` (`nl80211tool addmon <phy> mon0 otherbss`; without it
  `__wlan_hdd_add_virtual_intf: Adding monitor interface not supported`). mon0 + wondertap0 coexist
  (mon0 rx ≈8/s on 5745; STA drops). Bridge attached, not yet validated with a live Mosey session.
* Gotchas: `rmmod wonder` during a session leaves `wondertap0` stuck (`if_up` EPERM), and a later
  `rmmod qca6490` hangs (refcount −1) → reboot. Two `mosey_airdrop` keep-alive loops can run at once
  (`Got callback on service which we did not register` SIGABRT loop) — keep one.
* Scripts: `tools/inbound/{lc-run,wt-start-test,mosey-hold,mon-coexist,inbound-up,to-stock}.sh`.

## 2026-11-24 10:05 — RX bridge works (phone joins the Mac's AWDL); TX does not reach the Mac

Fresh boot → `inbound-up.sh <lc.ko> 0` (driver, `wonder-rxbridge.ko`, `mon0 otherbss` on 5745, bridge),
then Quick Share **Receive** on the phone drives Mosey (ch 149, cc IN):
* `mosey::protocol::peer: New peer at xx:xx:xx:xx:xx:xx -16dBm discovered`,
  `New master has been elected: 9e:0d:…` (Mac's chan seq Ch8/Ch6 @op81, Ch149 @op128),
  neighbour `fe80::9c0d:68ff:fe85:ba50` added, `Registering synthetic SR TLV for mDNS _airdrop._tcp.local`.
* Counters: bridged 380, `mosey0` rx 66 / tx 17, wondertap0 tx ≈10/s. **RX path proven.**
* Mac kernel (`AppleBCMWLAN awdl0`): `cachedPeerCount:0` in every sample 09:08–09:16 → the Mac never
  hears the phone. TX via Samsung's PAS TX path on an fw-NDI vdev does not produce valid frames on air.
  Next: OPAirDrop M4 — send wondertap TX through WMI mgmt TX (action → mgmt, QoS data →
  `frame_type=DATA`, legacy 6 Mbps / 20 MHz, chanfreq = vdev freq).
* Mac log tip: zsh shadows `log`; use `/usr/bin/log show …` (needs no sudo).
* Boot gotcha: DFRoot's soft-reboot starts `mosey_airdrop` service.sh twice → two keep-alive loops.

## 2026-11-24 10:35 — patched driver cannot be unloaded after a receive session

`rmmod qca6490` hangs (refcount −1) with the lc driver even with no Mosey session and `wonder`
unloaded cleanly, once a PAS/NDI session has run in that boot. Swap from **stock** is fine. Workflow:
reboot → (DFRoot) → `inbound-up.sh <new.ko> 0`. Unload leak to investigate later (self-peer/wakelock
in `pas_ndi_lifecycle.py` hunks B/C/K are the suspects).

## 2026-11-24 10:55 — **Mac lists the S23 in AirDrop; inbound transfer running**

Reboot → DFRoot (tapped `df.root:id/btnRun` via uiautomator) → `inbound-up.sh qca6490-wt-nobe-ndi-tx.ko 0`
(driver = no-11BE + NDI lifecycle + **raw TX bridge** `src/qcacld-patch/pas_ndi_rawtx.py`: wondertap
TX → `wlan_mgmt_txrx_mgmt_frame_tx` on the self-peer, OFDM 6 Mbps / 20 MHz, `frame_type` DATA for
AWDL QoS data) + `wonder-rxbridge.ko` on `mon0` (5745, otherbss) + Quick Share Receive on the phone.

* User: **"it's visible now on mac"** — first time the S23 appears in the Mac's AirDrop.
* File send in progress: `mosey0` rx 2.1 MB in 35 s (~60–100 KB/s), tx 163 KB (ACKs),
  `passthru_rawtx_sent` 2129, failed 0, dropped 0.

## 2026-11-24 11:05 — **Mac → S23 AirDrop works (small file, verified)**

* a 19.6 KB `.xlsx` spreadsheet, Mac → S23 via Finder AirDrop, accepted in Quick Share; landed in
  `/sdcard/Download/Quick Share/`. SHA-256 on phone == Mac.
* Larger file: accepted, Quick Share shows `progress = 0.0` throughout; `mosey0` rx climbed to 6.2 MB
  (~70 KB/s) then stalled at ~125 s. No rawtx failures (`passthru_rawtx_failed=0`), but mosey_daemon
  logged bursts of `Error sending radiotap data frame: PcapError("send: Try again")` (EAGAIN from the
  rawtx queue cap 256 / workqueue backpressure).
* Working stack: `qca6490-wt-nobe-ndi-tx.ko` (no 11BE + `pas_ndi_lifecycle.py` + `pas_ndi_rawtx.py`)
  + `wonder-rxbridge.ko` + `mon0` (`nl80211tool addmon <phy> mon0 otherbss`, 5745) + Quick Share
  Receive. Bring-up: reboot → DFRoot → `tools/inbound/inbound-up.sh <tx.ko> 0`.

Open items: large-file stall/throughput (OPAirDrop: RX MAC filter → native REO, A-MSDU, TX batching,
higher rate); STA drop while mon0 exists; driver unload hang after a session; packaging as a module.

## 2026-11-24 12:55 — operational gotchas found while testing

* **Location must be on**: with `location_mode 0` the Mosey app's `WifiManager.getCountryCode()` throws
  `SecurityException`, falls back to `00`, and never starts the radio.
* **Quick Share visibility must be Everyone** (Samsung reverts it after 10 min): with
  `ReceiveManagerUpdate(... isEveryoneMode=false)` GMS never calls Mosey `start`, so a Mac send hangs at
  "Waiting…" with no accept dialog.
* With the HW RX filter armed (tx2), monitor copies of frames to our MAC carry the AWDL LLC/SNAP twice
  (and the Mac starts using A-MSDU) → mosey "data header - Tag" parse errors; fixed in
  `wonder-rxbridge3.ko` (A-MSDU split + duplicate-LLC strip, `src/wonder-patch/wonder_amsdu.h`).
* DFRoot: a failed LAUNCH ROOT needs a reboot before retrying; KernelSU must be picked as su manager.

## 2026-11-24 13:40 — throughput diagnosis (bridge3, tx2)

* Mosey app gets killed as an empty cached process (`Killing … com.google.android.mosey (adj 985): empty #33`)
  → `Mosey caller is dead. Disabling mosey`. Play services binds `ExternalSharingService` only while
  Quick Share is in a send/receive flow (`Starting/Shutting down external provider registry`); toggling
  Send→Receive re-binds it. Starting the service as uid 1000 keeps the app alive between flows.
* RX filter ON + monitor bridge: HW ACKs, but frames to our MAC mostly vanish from mon0 → 4.5 KB/s.
* RX filter OFF + bridge3 (A-MSDU split, dup-LLC strip): Quick Share shows real progress; goodput
  ≈17 KB/s for ≈150 KB/s radio (Mac retries each frame ~10x; mon0 captures all copies).
* Next: native RX of filtered frames (OPAirDrop M8: raw decap + target peer / DP drop hook → wonder)
  and MAC-retry de-dup in the bridge.
* Mac tool: `scratchpad/tools/airdrop` (NSSharingService picker; needs one click — no Accessibility).

## 2026-11-24 14:20 — 10 MB inbound verified; MAC-retry dedup

`wonder-rxbridge4.ko` (A-MSDU split + dup-LLC strip + MAC-retry de-dup), filter OFF, tx2 driver:
`s23-test-10M.bin` Mac → S23 in ~6–7 min (~24–33 KB/s); SHA-256 on phone ==
`fc55de9a3393fe7d7ba56809a71e0fb67fda3a9d404a814bb0623fe6affaf959`. De-dup drops ~2/3 of captured
frames (dup 14,515 vs delivered 6,794 at 29%). Bottleneck is now on air: no MAC ACK → Mac retries.
Next: `qca6490-wt-nobe-ndi-rx.ko` probe (filter ON) to see where HW-ACKed frames land.

## 2026-11-24 14:50 — RX probe: HW-ACKed frames never reach the host

`qca6490-wt-nobe-ndi-rx.ko` (probe in `dp_rx_wbm_err_process` null-peer path): with the RX filter armed
(fw `last_reply=1`), a Mac send stalls at "Waiting…"; probe `nullpeer=0`, all WBM/REO/RXDMA error
counters 0, bridge sees only broadcast. The firmware drops frames to our MAC before the host (no peer
on the NDI vdev). No cheap host hook exists; faster RX needs the full native path (NAN_DATA target
peer + RAW decap + ADDBA, OPAirDrop M8/M9, LI-DP port, 1000+ lines). Monitor path (filter OFF)
stays the working configuration (~25–35 KB/s, verified up to 10 MB).

## 2026-11-24 16:15 — module end-to-end verified

`s23_airdrop_inbound` v0.1.1 on the phone: `inbound-apply.sh` swapped the driver and loaded wonder by
itself (`ok: patched driver and wonder loaded`); opening Quick Share Receive → watcher `session: mon0 up
on 5745, bridged`; Mac → S23 `s23-test-1M.bin` in 76 s, SHA-256 `00796ca2…6d3b` matches; leaving Quick
Share → `session ended: mon0 removed`, STA back on the home 5 GHz Wi-Fi (5300 MHz, 526 Mbps rx). Pitfalls hit:
an extra full reboot interrupted an apply and the boot-loop guard disabled the module (correct); the
`mosey_airdrop` module had been toggled off (Mosey app not mounted → keep-alive "Not found").

## 2026-11-24 18:05 — outbound: Mac via LAN, iPhone needs the AWDL radio

* With `wonder` hidden (phy renamed), Mosey cannot start its radio and Quick Share falls back to the
  Wi-Fi LAN: **S23 → Mac works** (the Mac advertises AirDrop on the LAN), but **iPhones are not even
  listed**. So "Mosey-only outbound" was always Mac-on-the-same-network only.
* With `wonder` present, iPhones are discovered over AWDL (`New peer b2:96:…`), and Mosey runs DBS
  (`is_dbs_supported=true, sta_channel_freq=2447`: STA on 2.4 GHz, AWDL on 5745). The send to the
  iPhone failed (`HIGH_QUALITY_MEDIUM_SETUP duration: 37275 … FILE_FAILED`) right after the watcher
  created mon0: `wlan_hdd_add_monitor_check()` disconnects the STA for an RX monitor
  (`wlan_hdd_cm_issue_disconnect`), Mosey logged `networkInfo is: DISCONNECTED`.
* Two watchers (old module + merged module) were racing on mon0 (`addmon failed`); removing the old
  module's still-running watcher fixed that. The merged module's customize.sh warns about this.
* Next: driver param `mon_keep_sta` (skip that disconnect) so mon0 + STA coexist; then mon0 for both
  send and receive sessions.

## 2026-11-24 19:20 — v1.1.1 on the phone: S23 → iPhone works; send speed bound by per-frame WMI TX

* `mon_keep_sta=Y`: creating mon0 no longer disconnects the STA. Mosey itself still disconnects it when
  the STA is on 5 GHz (`Disconnect Wi-Fi because STA and mosey are running on the same band`, no MCC);
  with the STA on 2.4 GHz Mosey keeps it (DBS). Restored when the session ends.
* **S23 → iPhone over AWDL works** (iPhones are only reachable over AWDL; ~450 KB/s peak, ~3 MB file).
* S23 → Mac over AWDL ~185–280 KB/s. Raising `passthru_rawtx_ucast_rate` 0x18 → 0x327 (VHT MCS7 2SS)
  changed nothing, 0 TX failures: the cap is one WMI mgmt-TX command + completion per frame
  (~120–250 frames/s). Next lever: TX batching / A-MSDU (OPAirDrop: ≤5 MSDU, 1 ms collect window →
  ~1 MB/s).

## 2026-11-24 17:30 — A-MSDU TX batching (v1.1.2) tested: worse; off by default in v1.1.3

* v1.1.2 (`passthru_amsdu_max=5`, 1 ms window), S23 → Mac over AWDL: the session started, only 8
  aggregates (16 subframes) went out, then `mosey0` TX stalled at ~118 KB with 0 TX failures and RX
  still bridging. Both sides reported "cancelled". Setting `passthru_amsdu_max=1` live mid-transfer did
  not revive it (TCP had already given up).
* Most likely cause: the Mac's AWDL receive path does not accept our A-MSDU framing (subframe
  layout or the A-MSDU-present bit in QoS control). Not debugged further.
* The retry went over the home LAN (the Mac asked for a PIN; no `mosey0`), so it says nothing about
  AWDL speed.
* v1.1.3 loads the driver with `passthru_amsdu_max=1` (same behaviour as v1.1.1). The batching code
  stays in for whoever wants to debug it: `echo 5 > /sys/module/qca6490/parameters/passthru_amsdu_max`.

## 2026-11-24 17:55 — v1.1.3 S23 → iPhone also stalls; v1.1.4 goes back to the v1.1.1 driver

* v1.1.3 (tx4 driver, `passthru_amsdu_max=1`): Mac → S23 fine (~19 KB/s). S23 → iPhone: ASK accepted,
  then `UPLOAD request failed: SocketTimeoutException` after ~100 KB on `mosey0`, 0 TX failures.
  That's the same stall as the batched Mac send, so the tx4 build is suspect even with batching off.
* v1.1.4 ships the tx3 driver (`a9f1b79e…`, verified with iPhone and Mac in v1.1.1). The A-MSDU TX patch
  (`src/qcacld-patch/pas_ndi_amsdu_tx.py`, build flag `AMSDUTX`) stays in source, unused.

## 2026-11-24 18:07 — correction: the send stall is not the A-MSDU build

* v1.1.4 (tx3 driver, same as v1.1.1) fails the same way to the iPhone: ASK accepted, ~114 KB on
  `mosey0`, then `UPLOAD request failed` (30 s socket timeout). RX bridging was healthy (mon0 up,
  ~1.8k frames bridged, 236 KB received on mosey0), 0 TX failures reported by firmware.
* So the earlier v1.1.2/v1.1.3 stalls were probably the same intermittent problem, not batching.
  Earlier successes (iPhone ~3 MB, Mac 60 MB) show AWDL sends work only sometimes.
* Leading suspect (untested): our frames ignore the peer's AWDL availability windows. Peers spend
  slots off-channel (`New master ch seq` shows 🚫 and Ch6 slots), so bursts sent while the peer is away
  are lost and TCP backs off until the 30 s upload timeout. Fixing that means syncing TX to the AWDL
  schedule (TSF) in the driver.

## 2026-11-24 18:13 — S23 → iPhone is intermittent; depends on the iPhone's AWDL schedule

* Two more v1.1.4 sends to the iPhone failed the same way. The third crawled at 2–4 KB/s from the first
  second, with mosey0 RX ≈ TX (~140 KB each), then hit the 30 s UPLOAD timeout. The one success
  (v1.1.1, 13:16) ran at ~450 KB/s immediately with the same driver, Wi-Fi state and mon0 timing.
* With the iPhone disconnected from its Wi-Fi network (Control Center), Mosey on the S23 no longer
  discovered it at all: no AWDL peer on Ch149.
* Conclusion: our radio is fixed on Ch149 (no firmware channel hopping or MCC; HW_CHANNEL_HOPPING=false)
  and sends without following the peer's availability windows. Whether a send works depends on how much
  time the iPhone spends on Ch149, which we can't control. Mac (Ch149-heavy schedule, or LAN) is reliable;
  iPhone is best-effort.

## 2026-11-24 18:23 — 2.4 GHz STA kills monitor RX; iPhone send still fails on 5 GHz

* S23 STA on 2.4 GHz (2447): Mosey keeps the STA (DBS), and mon0 on 5745 receives 0 frames, so no AWDL
  peers are found at all. Back on 5 GHz: Mosey drops the STA, mon0 receives, the Mac appears in 1 s
  and the iPhone in ~35 s.
* iPhone send on 5 GHz: ASK accepted, ~4 KB/s, ~134 KB, then UPLOAD timeout. 4/4 failures today vs
  1 success earlier.

## 2026-11-24 19:00 — ROOT CAUSE of the AWDL send failures: Play Store updated Mosey

* Play Store silently updated `com.google.android.mosey` at 13:59 (1.0.927074190, versionCode 27391,
  the module's copy → 1.0.980159239, versionCode 60715, in /data/app), ~40 min after the last good send.
  The user's Play auto-update setting doesn't cover Google system components.
* With the update, every AWDL upload (Mac and iPhone, every module version) stalled after ~100–140 KB.
  After `cmd package uninstall-system-updates com.google.android.mosey`, an S23 → Mac AWDL upload
  succeeded in ~1 s. **The channel-schedule / TSF theories above (17:55–18:50) were wrong.** So was
  "A-MSDU batching breaks sends": v1.1.2 was tested on the updated Mosey, so batching is untested.
* Removing the update reset Mosey's runtime permissions (re-granted). The old build doesn't request
  READ_MEDIA_VIDEO, so videos shared from Gallery fail with a SecurityException; share from My Files.
* v1.1.5: service.sh (boot) and the inbound watcher (every 1 s) remove a Mosey update as soon as
  `/data/app/*/com.google.android.mosey-*` appears, then re-grant the permissions.

## 2026-11-24 20:45 — v1.1.6 (rawtx3): 49.9 MB S23 → Mac verified

- v1.1.5 died at ~11 MB on a 30 MB send: the mgmt_txrx descriptor pool ran dry
  (`QDF_STATUS_E_RESOURCES`), frames were dropped, the 768-deep queue held AWDL action frames behind
  bulk data, mosey_daemon got EAGAIN and the link dropped.
- v1.1.6 driver (`src/qcacld-patch/pas_ndi_rawtx3.py`): retry on E_RESOURCES (250–500 µs, up to 40×),
  a priority list for non-data frames drained first, data queue stop/wake 96/32.
- Result: `morphe-manager-2.5.0.apk` (49,876,428 B) S23 → Mac via Quick Share (shared from My Files /
  SEND intent, Mac on 5 GHz), sha256 `681a1c17…` matches. Driver: sent=41851, retried=170, failed=0.
- Quick Share's UI showed "Waiting" near the end while the Mac had already finished; UI lag only.
- Still open: Gallery shares (old Mosey can't read Gallery media URIs), iPhone retest, `amsdu_max>1`.
* Run 2, same file: OK, SHA-256 identical, ~5 min (≈165 KB/s), ~36,300 frames, retried +5,279, failed +1.
  Slower than v1.1.5's ~400 KB/s; v1.1.5 used the tx3 driver (no batching code), so the difference is
  the shallow queue, the retries or the radio, not batching. Not yet A/B-tested.

## 2026-11-24 20:56 — A-MSDU batching fails on the pinned Mosey too; Gallery photo was not the cause

* `passthru_amsdu_max=5` set live on v1.1.6, then a 198 KB photo shared from Gallery to the Mac: the URI
  read fine (no SecurityException, vc 27391), ASK accepted at +5 s, 54 aggregates / 115 subframes sent
  with 0 TX failures, then `UPLOAD request failed: SocketTimeoutException` at +30 s. `mosey_daemon`
  clean, peer stayed in the table.
* Same pattern as v1.1.2 (17:30), now without the Play Store Mosey in play: the Mac rejects our
  A-MSDU frames. Batching stays off. Gallery photos are untested with batching off; Gallery videos
  still fail on the old Mosey (no READ_MEDIA_VIDEO).
* Handoff with numbers and future-work routes: `docs/inbound/HANDOFF.md`.

## 2026-11-25 00:45 — nobody discovered: stuck Nearby Share + dead mon0 (memory fragmentation)

* Boot with a failed first apply (`insmod wonder failed`) and a second apply after the DFRoot soft reboot.
  Quick Share bound GMS's ExternalClientBridge but GMS never started the external provider (no
  `startDiscovery`, no `Bound to provider … mosey`); `am force-stop com.google.android.gms` fixed that.
* Then mon0 came up dead: `dp_vdev_attach_wifi3: DP VDEV memory allocation failed` → `__hdd_mon_open:
  Failed to start adapter`; the netdev existed without `monitor_mode_channel` and received 0 frames.
  /proc/buddyinfo had no free blocks ≥ 64 KB. `compact_memory` + deleting mon0 (watcher recreates) fixed it.
* An S23 → Mac send on that boot still stalled at UPLOAD (ASK accepted, 0 TX failures, first TCP connect to
  the Mac timed out). Not explained; next step is a clean full reboot.
* v1.1.7 adds `doctor.sh` (WebUI Check & fix / Action button / Restart Play services) and watcher self-heal
  of a dead mon0. Reviewed by an independent devil's-advocate pass (3 rounds) before commit.

## 2026-11-25 10:10 — hotspot fails with the patched driver: order-4 allocation (fragmentation)

* Hotspot → WIFI_AP_STATE_FAILED (14). Not the AirDrop gate (`isAirdropInterfaceActive:false`); the Wi-Fi
  HAL failed `Could not set interface flags for wlan0 (Invalid argument)`; kernel: `page allocation
  failure: order:4` in `__qdf_mem_malloc ← dp_vdev_attach_wifi3 ← hdd_vdev_create ← __hdd_open`.
  buddyinfo had 0 free blocks ≥ 64 KB at ~8.6 h uptime. `compact_memory` → 53 blocks → hotspot worked
  (user confirmed). Same mechanism as the dead mon0 of 00:45.
* v1.1.8: `compaction_proactiveness` 0 → 20 at apply; watcher compacts below 8 blocks (≤ every 5 min,
  every 1 min at 0). Reviewed by the devil's-advocate pass (2 rounds).

## 2026-11-29 — hotspot vdev allocation moved to vmalloc (v1.1.10)

* The v1.1.9 cache drop did not hold: the hotspot failed again (`DP VDEV memory allocation failed` →
  `hdd_start_ap_link: failed to create vdev, ret:-22`) with 2-6 free 64 KB blocks, minutes after the
  watcher had freed 1200.
* Kernel log over one day: 124 order-4 GFP_KERNEL failures from `cds_dp_get_vdev_stats` (hostapd/wificond
  station stats), 14 GFP_ATOMIC from periodic DP stats.
* Fix: `CONFIG_ENABLE_VALLOC_REPLACE_MALLOC=y` + `valloc_stats.py`. Independent review: no DMA, physical
  address or page use of these objects; every free matches; vfree contexts are sleepable or bh (deferred);
  minidump and SSR driver dump are compiled out on this build (they would need physical addresses).
* Rebuilt driver vs v1.1.9's: same 505 imports/CRCs, 964 export CRCs, parameters, vermagic, depends.
* On the phone: `/proc/vmallocinfo` shows `dp_vdev_attach_wifi3` and `vdevmgr_mlme_ext_hdl_create` as
  vmalloc for the STA and the hotspot vdev; hotspot started.

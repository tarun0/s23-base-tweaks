# Inbound AirDrop — status dashboard

Updated 2026-11-24 02:50. Plan: `~/.commandcode/plans/inbound-airdrop-s23.md`.

## Working

* **S23 → Mac/iPhone**: Mosey-only module (`mosey_airdrop` v1.0.3) + local Play services flags.
  Survives reboots; recovers from DFRoot’s late load (waits for the mount, restarts the framework once)
  and starts exactly one daemon loop.
* **NAN/NDI on the stock firmware**: with `gEnableNanSupport=1` + `genable_nan_datapath=1`, the driver
  creates the NDI (`aware_data0`), starts a cluster, and schedules 2437/5745 MHz slots while Wi-Fi
  stays connected. Tools: `tools/inbound/nan-enable-test.sh`, `extras/nan-test`.
* **Unattended recovery**: no screen lock; `tools/inbound/root-if-needed.sh` wakes/unlocks and taps
  DFRoot LAUNCH ROOT if KernelSU did not come up.

## Blocked / negative results

* Stock **monitor** vdev never reaches UP (address `EBUSY`; `policy_mgr` refuses it alongside STA/NAN).
* **BLE-only** and **mDNS over Wi-Fi** are ignored by the Mac; its AirDrop list comes from the
  Bonjour/AWDL browser and drops non-AWDL endpoints. See `ble.md`.
* The Mac (macOS 27.2.1) still uses **AWDL** in `sharingd`, not NAN. **AWDL RX is proven** on the phone: mon0 on 5745 captures the Mac's 1,156-byte Apple action frames (`7f 00 17 f2 …`). TX on mon0 is discarded, so a wonder/NDI RAW-TX backend is the missing piece.
* Type 9 passthru does not exist in this qcacld; **NDI 0x7** is the firmware identity.

## Tracks

| Track | Result |
|---|---|
| D BLE | **done — negative, AWDL mandatory** (`ble.md`, `src/bledrop`, `tools/inbound/ble`) |
| E map | **done** — all RAW primitives present; PAS/Wondertap layer ~3,200 lines / 8 patches (`porting-map.md`) |
| A monitor-wonder | **done (blocked).** RX works on any channel via `echo "<freq> 0" > /sys/class/net/mon0/monitor_mode_channel`; TX is discarded and the host vdev-up completion never runs. Monitor is a usable AWDL sniffer; the bridge is dead. `monitor-wonder.md` |
| B pas-ndi | **done (build).** Control and PAS stage-2a are ABI-exact (493/493 CRCs) and load; the S24 PAS driver compiles but has **8 unresolved 6.1 kernel symbols**. `pas-ndi.md` |
| G s24-wondertap | iterating — Wondertap build failed 6 errors (missing `wlan_policy_mgr_api.h` include, stale `lim_utils.h`/`DRIVER_PASSTHRU_MODE`); S24 control runtime-validated |
| C mosey-app | **done — negative.** No newer app (16753 < 27391 and downgrade refused); `45713369` defaults true and is not the gate; Samsung GMS never starts its external-provider registry, so the Java provider is never bound. `mosey-app.md` |

## Sources

* `src/s23` — SM-S911B Android 17 (S911BXXUAGZIF), 672,580,936 B, kernel 5.15.197.
* `src/s24` — SM-S928B Android 17 (S928BXXU6EZIF), 670,678,439 B, SHA-256 `1a9f026e…c6c7`, kernel
  6.1.162. Has `vendor/qcom/opensource/wlan/wonder` + `wlan_hdd_wondertap.c` and
  `qcacld-3.0/configs/qca6490_defconfig` (native Wondertap route).

## Next

1. **5.15 compat build (bg-8, running):** resolve the 8 undefined 6.1 kernel APIs
   (`__page_frag_cache_drain`, `stack_trace_print`, `stack_trace_save_tsk`, `page_frag_alloc_align`,
   `page_frag_free`, `dev_open`, `regulatory_set_wiphy_regd_sync`, `cfg80211_tid_to_link_map_change`)
   with a compat header / targeted patches; require modpost zero undefined and `kocompat` zero CRC
   mismatches. Then build `wonder.ko` against the new `Module.symvers`.
2. When that is green: swap the driver with `KEEP=1`, load `wonder.ko`, start `mosey_server`, and test
   Mac → S23 (Finder AirDrop). Keep the stock module as rollback.
3. Keep the NAN ini gate in the final module (bind + one driver reload).
4. Re-verify outbound after each step; every experiment commits with its revert.

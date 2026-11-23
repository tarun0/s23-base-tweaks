# Inbound AirDrop — status dashboard

Updated 2026-11-24 02:15. Plan: `~/.commandcode/plans/inbound-airdrop-s23.md`.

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
| B pas-ndi | **control build validated** — `out/qca6490-control.ko` loads, Wi-Fi associates at 468 Mbps, NAN works; PAS/NDI patch build running |
| G s24-wondertap | running — building Samsung's native Wondertap qca6490 + `wonder.ko` from the S24 source (which has the provider and a qca6490 profile) |
| C mosey-app | **done — negative.** No newer app (16753 < 27391 and downgrade refused); `45713369` defaults true and is not the gate; Samsung GMS never starts its external-provider registry, so the Java provider is never bound. `mosey-app.md` |

## Sources

* `src/s23` — SM-S911B Android 17 (S911BXXUAGZIF), 672,580,936 B, kernel 5.15.197.
* `src/s24` — SM-S928B Android 17 (S928BXXU6EZIF), 670,678,439 B, SHA-256 `1a9f026e…c6c7`, kernel
  6.1.162. Has `vendor/qcom/opensource/wlan/wonder` + `wlan_hdd_wondertap.c` and
  `qcacld-3.0/configs/qca6490_defconfig` (native Wondertap route).

## Next

1. Finish the qca6490 **NDI + RAW TX** build (MVP-1: NDI lifecycle, `mlme_get_vdev_types` PAS→NDI,
   RAW TX of a QoS DATA frame, aux RX). Test with `tools/inbound/test-candidate.sh` under the phone
   lock; keep the stock module as the rollback.
2. Port `wonder.ko` (6.6→5.15) and attach it to the PAS/NDI provider; Mosey then has its radio.
3. Keep the NAN ini gate in the final module (bind + one driver reload).
4. Re-verify outbound after each step; every experiment commits with its revert.

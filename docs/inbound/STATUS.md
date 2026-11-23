# Inbound AirDrop — status dashboard

Updated 2026-11-24 03:30. Plan: `~/.commandcode/plans/inbound-airdrop-s23.md`.

## Working

* **S23 → Mac/iPhone**: Mosey-only module (`mosey_airdrop` v1.0.3) + local Play services flags.
  Survives reboots; recovers from DFRoot’s late load (waits for the mount, restarts the framework once)
  and starts exactly one daemon loop.
* **NAN/NDI on the stock firmware**: with `gEnableNanSupport=1` + `genable_nan_datapath=1`, the driver
  creates the NDI (`aware_data0`), starts a cluster, and schedules 2437/5745 MHz slots while Wi-Fi
  stays connected. Tools: `tools/inbound/nan-enable-test.sh`, `extras/nan-test`.
* **Unattended recovery**: no screen lock; `tools/inbound/root-if-needed.sh` wakes/unlocks and taps
  DFRoot LAUNCH ROOT if KernelSU did not come up.
* **Wondertap radio (inbound side)**: the patched qca6490 driver + `wonder.ko` **load**, register with
  the provider (`wlan ver 10 / wonder ver 10`) and create a phy named `wonder`. Two fixes: skip the S24
  self-managed custom regdomain (`wonder_set_custom_regulator` → `ieee80211_register_hw -12`), and load
  wonder **after** the driver's reinit (`Wondertap provider not registered` otherwise). Proven with
  `src/wonderprobe` reading `qca_s23_wonder_priv` non-NULL (`ver=10`, `ops` set).

## Blocked / negative results

* Stock **monitor** vdev never reaches UP (address `EBUSY`; `policy_mgr` refuses it alongside STA/NAN).
* **BLE-only** and **mDNS over Wi-Fi** are ignored by the Mac; its AirDrop list comes from the
  Bonjour/AWDL browser and drops non-AWDL endpoints. See `ble.md`.
* The Mac (macOS 27.2.1) still uses **AWDL** in `sharingd`, not NAN. **AWDL RX is proven** on the phone: mon0 on 5745 captures the Mac's 1,156-byte Apple action frames (`7f 00 17 f2 …`). TX on mon0 is discarded, so a wonder/NDI RAW-TX backend is the missing piece.
* Type 9 passthru does not exist in this qcacld; **NDI 0x7** is the firmware identity.
* **Patched driver STA never comes up** (`wlan0 DOWN`), and enabling Wi-Fi with wonder already loaded
  made the phone disappear from USB/Wi-Fi ADB (firmware assert or boot loop). The 11BE/MLO config is not
  a Samsung-shipped qca6490 config. Phone is offline pending its next boot (stock returns).
* **ShareLive Receive is gated on Wi-Fi on**; the UI will not start Mosey’s receive path while Wi-Fi is
  disabled. Driving the Mosey native service directly (or fixing the driver STA) is the open route.
* bg-8’s 0-undefined `qca6490-s24pas-kapi.ko` does **not** register the provider (built without the PAS
  provider config); G’s `qca6490-wondertap-ndi.ko` does.

## Tracks

| Track | Result |
|---|---|
| D BLE | **done — negative, AWDL mandatory** (`ble.md`, `src/bledrop`, `tools/inbound/ble`) |
| E map | **done** — all RAW primitives present; PAS/Wondertap layer ~3,200 lines / 8 patches (`porting-map.md`) |
| A monitor-wonder | **done (blocked).** RX works on any channel via `echo "<freq> 0" > /sys/class/net/mon0/monitor_mode_channel`; TX is discarded and the host vdev-up completion never runs. Monitor is a usable AWDL sniffer; the bridge is dead. `monitor-wonder.md` |
| B pas-ndi | **done (build).** Control and PAS stage-2a are ABI-exact (493/493 CRCs) and load. The 8 6.1 kernel APIs are shimmed in bg-8’s kapi build (504 imports, 0 mismatches, 0 undefined), but that build does not register the provider. `pas-ndi.md`, `kernel-compat.md` |
| G s24-wondertap | **done.** Four CRC-clean artifacts; `qca6490-wondertap-ndi.ko` registers the provider and `wonder.ko` loads after the reinit (with the regdomain fix). Driver STA/Wi-Fi bring-up is the blocker. `s24-wondertap.md` |
| C mosey-app | **done — negative.** No newer app (16753 < 27391 and downgrade refused); `45713369` defaults true and is not the gate; Samsung GMS never starts its external-provider registry, so the Java provider is never bound. `mosey-app.md` |

## Sources

* `src/s23` — SM-S911B Android 17 (S911BXXUAGZIF), 672,580,936 B, kernel 5.15.197.
* `src/s24` — SM-S928B Android 17 (S928BXXU6EZIF), 670,678,439 B, SHA-256 `1a9f026e…c6c7`, kernel
  6.1.162. Has `vendor/qcom/opensource/wlan/wonder` + `wlan_hdd_wondertap.c` and
  `qcacld-3.0/configs/qca6490_defconfig` (native Wondertap route).

## Next

1. **Recover the phone first.** It dropped off USB/Wi-Fi after the Wi-Fi-enable crash; a normal boot
   restores the stock driver and the outbound module. A watcher is armed for ADB/USB reappearance.
2. **Re-test the working pair without the Wi-Fi trigger:** G’s `qca6490-wondertap-ndi.ko`, wait for the
   reinit, then `wonder.ko` (no custom regdomain), then drive Mosey **without** enabling the STA —
   e.g. bind/call the native `IMoseyService` or start a ShareLive **Send** session (which brings the
   radio up) rather than the Receive tab that insists on Wi-Fi.
3. If the STA path is needed, fix the S24 driver’s Wi-Fi bring-up: stop using the 11BE/MLO config on a
   6E chip (build without it and shim the few 11be types), or find the register/INI difference.
4. Keep the NAN ini gate in the final module (bind + one driver reload).
5. Re-verify outbound after each step; every experiment commits with its revert.

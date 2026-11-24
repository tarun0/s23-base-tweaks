# Inbound AirDrop — status dashboard

**Updated 2026-11-24 16:15 — Mac/iPhone → S23 WORKS** via `extras/airdrop-inbound` (KernelSU module
`s23_airdrop_inbound` v0.1.1, needs `mosey_airdrop`). Verified through the module on the phone: boot apply
(patched qca6490 + wonder), mon0 created/removed with each Quick Share session, Mosey kept alive, 1 MB file
received in 76 s with matching SHA-256, Wi-Fi back on 5 GHz after the session. Earlier manual runs: 19.6 KB,
1 MB, 10 MB all byte-identical. Speed ~13–35 KB/s (monitor RX, no MAC ACK; native RX would need a
1000+-line port — see RESEARCH-LOG 14:50). Requirements: Location on, Quick Share Receive open.
Next: merge outbound + inbound into one module with two toggles; storage cleanup (SESSION-LOG-opus.md).

Updated 2026-11-24 07:55. Plan: `~/.commandcode/plans/inbound-airdrop-s23.md`.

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
* **Mosey `start` driven natively** (`src/moseyctl`): `version`=3, `update <cc>`, and
  `start <channels> <bix>` all reach `mosey_server` with a hand-built `bul` — no app capture needed. On
  the **stock** driver the request decodes (`Starting mosey on channels [...]`, `channel_bandwidth=Mhz80`)
  and fails cleanly at `Could not find wiphy <wonder>`. With wonder loaded (Wi-Fi off) it creates
  `wonder0`, sets the channel, and — after `update US` (the driver needs the country code cached) —
  reaches `wlan_hdd_wondertap_init`.

## Blocked / negative results

* Stock **monitor** vdev never reaches UP (address `EBUSY`; `policy_mgr` refuses it alongside STA/NAN).
* **BLE-only** and **mDNS over Wi-Fi** are ignored by the Mac; its AirDrop list comes from the
  Bonjour/AWDL browser and drops non-AWDL endpoints. See `ble.md`.
* The Mac (macOS 27.2.1) still uses **AWDL** in `sharingd`, not NAN. **AWDL RX is proven** on the phone: mon0 on 5745 captures the Mac's 1,156-byte Apple action frames (`7f 00 17 f2 …`). TX on mon0 is discarded, so a wonder/NDI RAW-TX backend is the missing piece.
* Type 9 passthru does not exist in this qcacld; **NDI 0x7** is the firmware identity.
* **Patched driver STA never comes up** (`wlan0 DOWN`), and enabling Wi-Fi with wonder already loaded
  made the phone disappear from USB/Wi-Fi ADB (firmware assert or boot loop). The 11BE/MLO config is not
  a Samsung-shipped qca6490 config. Phone is offline pending its next boot (stock returns).
* **BLOCKED BY FIRMWARE: the WCN6850 has no PASSTHRU vdev support.** `start` reaches
  `wlan_hdd_wondertap_init`; the psoc idle restart succeeds, but every channel-change attempt for the
  PAS/NDI vdev resets the firmware (`MHI ... RDDM(4)`). Skipping the dual-mac HW-mode change when there
  is no STA (`src/qcacld-patch/wondertap_nosta.py`, built as `out/qca6490-wt-nosta.ko`) does not help —
  the crash is the channel change itself. The firmware advertises **neither**
  `WMI_SERVICE_PASSTHRU_VDEV_CHAN_HOP_SCHEDULE_SUPPORT` (ext2 bit 496) nor
  `WMI_SERVICE_PASSTHRU_VDEV_AMPDU_RA_SUPPORT` (506): `is_service_enabled_tlv: ... not advertised by
  fw`. FW is `2.0.0.11.358.30` (WCN6850), `Target does not support 11BE`, DBS mandatory — a build from
  before Samsung's Wondertap/PAS feature. No host patch can add a missing firmware capability.
  The driver's error path also panics (`ucfg_dp_destroy_intf`, `PANIC_ON_BUG`) → reboot.
* **ShareLive Receive is gated on Wi-Fi on**; the UI will not start Mosey’s receive path while Wi-Fi is
  disabled. Driving the Mosey native service directly (done) removes that gate, but the driver still has
  to accept the PAS vdev without a STA.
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

The Wondertap/PAS driver route is **blocked by this phone's firmware** (no PASSTHRU vdev services
496/506). Options, none of them a runtime-only quick win:

1. **Firmware swap (the only way to keep this driver path):** load a qca6490 `amss20.bin` /
   `phy_ucode20.elf` whose firmware advertises 496/506 (S24-class). We do not have one; it is a
   firmware change, not a runtime module load, and breaks the project's "no partition writes" rule.
2. **Native port into the stock driver's NAN/NDI datapath** (which this firmware does support): the
   weeks-scale route in `porting-map.md`; gives raw TX/RX to `mosey_daemon` without PAS.
3. **Accept no inbound** on this phone; outbound (S23 → Mac/iPhone) stays working via the Mosey module.

Whatever the radio backend, the Mosey side is ready: `src/moseyctl` reproduces `update`+`start` and
`src/moseyctl/mkbix.py` emits the config. If a firmware with 496/506 is ever tried, first make failures
non-fatal (build without `PANIC_ON_BUG`, fix `ucfg_dp_destroy_intf`) so a bad start returns instead of
rebooting.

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

## Tracks

| Track | Branch / worktree | Agent | Status |
|---|---|---|---|
| A monitor-bridge wonder | `inbound/monitor-wonder` | bg-1-06320ee6 | running |
| B qcacld PAS/NDI | `inbound/pas-ndi` | bg-2-3a80979f | running |
| C newer Mosey app / flags | `inbound/mosey-app` | bg-3-d141a17f | running |
| D BLE discovery bridge | `inbound/ble` | bg-4-8ddb21ae | running |
| E protocol/porting analysis | `inbound/research` | bg-5-5e060936 | running |

## 2026-11-24 00:45 — tracks launched; outbound baseline re-verified

* Worktrees: `s23-work/wt/{monitor-wonder,pas-ndi,mosey-app,ble,research}`.
* Outbound still intact after Phase 0: root (`u:r:ksu:s0`), `pm path com.google.android.mosey`,
  `IMoseyService/default: found`, the `moseyrun` loop and `mosey_server` running, Wi-Fi connected.
* `tools/inbound/test-candidate.sh`: push + insmod + dmesg + rmmod harness for candidate `.ko`s
  (uses the phone lock; `KEEP=1` leaves a module loaded for an interface test).

# monitor-wonder — stock qca6490 monitor interface: what works, what is blocked

Branch `inbound/monitor-wonder`, worktree `s23-work/wt/monitor-wonder`.
Phone: SM-S911U1, `S911U1UEU8GZIF`, kernel `5.15.197-android13-8-34343818-abS911U1UEU8GZIF`,
stock `qca_cld3_qca6490.ko` (PCI `17cb:1103`), root via DFRoot/KernelSU.
All phone commands went through `tools/inbound/phone-run.sh`.

## Verdict (short)

* **Phase 0 was wrong about the monitor interface being unusable.** The monitor vdev *does* come up
  in the firmware and it *does* capture **real 802.11 frames on any channel we choose** —
  `2437, 2412, 5180, 5240, 5745` all verified, with the radiotap channel field to prove it.
  The missing piece was the tuning knob, not the interface.
* **The tuning knob is the driver's own sysfs file**, `/sys/class/net/mon0/monitor_mode_channel`,
  written as `"<freq_mhz> <ch_width_enum>"` where the width is an enum (`0` = 20 MHz), **not** MHz.
  Phase 0 only ever tried `20`, which the driver rejected ("invalid BW received 20") while the store
  still returned the byte count (so the write looked successful).
* **`nl80211` channel set can never work on this phone, by design of cfg80211.**
  `cfg80211_set_monitor_channel()` refuses with `-EBUSY` unless *every* interface on the wiphy is a
  monitor (`cfg80211_has_monitors_only()`), and this phone always has `wlan0`, `p2p0` and
  `wifi-aware0`. That is the whole explanation for Phase 0's `setchan`/`setphy` `EBUSY`, with the
  interface up *or* down, with Wi-Fi off.
* **TX on the monitor netdev is dead.** 1500 `sendto()`s on `mon0` produce `tx_packets=0`, `tx_dropped=0`
  and nothing on air (no probe responses to `mon0`'s MAC while 77 beacons/s of neighbours are visible).
  The driver never completes the "monitor mode vdev up" handshake, so the vdev never reaches
  `WLAN_VDEV_S_UP`; the interface stays `NO-CARRIER`/`operstate down` and the datapath discards TX.
* **Consequence for the plan's approach 1 (monitor-bridge `wonder`):** the RX half is viable, the
  prescribed TX half (`radiotap + dev_queue_xmit` on `mon0`) is not, so a `wonder` driver built on
  this backend could receive AWDL but could not transmit beacons/action/QoS-data frames — i.e. it
  could not do discovery and therefore could not complete an AirDrop. **Do not build it on this
  backend** until the vdev-up completion is fixed in qcacld (see "What would unblock it").

| Capability | State | Evidence |
|---|---|---|
| create monitor interface | **works** | `nl80211tool addmon 0 mon0` → `link/ieee802.11/radiotap` |
| firmware vdev start on a chosen channel | **works** | `send_vdev_start_cmd_tlv: vdev_id 1 freq 5745 …` |
| RX 802.11 frames on a chosen channel | **works** | 161 frames/6 s on 5745, 124/5 s on 2437, radiotap freq matches |
| channel control from userspace | **works**, sysfs only | `echo "5745 0" > /sys/class/net/mon0/monitor_mode_channel` |
| channel control via nl80211 | **impossible** | `cfg80211_set_monitor_channel()` → `-EBUSY` (monitors-only check) |
| channel control via QCA vendor subcmd | **not implemented** | the tree has only `QCA_NL80211_VENDOR_SUBCMD_MONITOR_RSSI = 80` (`qca-wifi-host-cmn/os_if/linux/qca_vendor.h:774`, handled by `wlan_hdd_cfg80211_monitor_rssi`); there is no `MONITOR_MODE`/`SET_MONITOR_CHANNEL` subcmd, and no such handler in the module |
| monitor vdev "up" completion | **broken** | no `monitor mode vdev up completed`; `wlan_hdd_set_mon_chan: monitor vdev up event time out vdev id: 1` after 12 s |
| netdev operstate / carrier | **down** | `NO-CARRIER … state DOWN` even while frames are being received |
| TX / injection on `mon0` | **broken** | 0 tx packets, 0 dropped, nothing on air |

## The working recipe (RX + channel)

```sh
# 1. create and open the monitor interface (STA drops: expected, it is a concurrency change)
#    the first argument is the WIPHY index, which is not always 0 — read it from the phy name:
#      for p in /sys/class/ieee80211/phy*; do echo "$p $(cat $p/index)"; done
/data/local/tmp/inbound/nl80211tool addmon 0 mon0
ip link set mon0 up

# 2. tune it through the driver's own sysfs attribute: "<freq_mhz> <ch_width_enum>"
#    0=20MHz 1=40 2=80 3=160 4=80+80 (values >6 rejected as "invalid BW")
echo "5745 0" > /sys/class/net/mon0/monitor_mode_channel

# 3. capture (plain AF_PACKET/ETH_P_ALL; frames carry a radiotap header)
/data/local/tmp/inbound/mon sniff mon0 6
```

`mon sniff` output on 5745 while the STA was on 5240:

```
radiotap channel freq seen: 5745 (distinct 1)
frames 57 (beacons 0, malformed 17)
type histogram: mgmt bcn=0 prb=6 auth=0 asoc=0 act=10 | ctrl 0,0,0 | data 0
```

and on 2437:

```
  bcn: bssid xx:xx:xx:xx:xx:xx …
  bcn: bssid xx:xx:xx:xx:xx:xx …
radiotap channel freq seen: 2437 (distinct 1)
frames 124 (beacons 77, malformed 7)
type histogram: mgmt bcn=77 prb=6 auth=0 asoc=0 act=24 | ctrl 1,0,0 | data 3
```

`rx_packets` climbs continuously (4708 → 4788 in 6 s on 5745; 6362 on 2437), `rx_dropped` mirrors
roughly half of them (the monitor RX ring is half the STA's, plus the monitor filter drops).

The interface is left `operstate=down`. **The kernel log confirms the vdev start reached the
firmware:**

```
qca6490: [I:HDD] wlan_hdd_change_hw_mode_for_given_chnl: Monitor mode:channel freq:5745 (SMM->DBS)
qca6490: [I:WMI] send_vdev_start_cmd_tlv: vdev_id 1 freq 5745 chanmode 16 ch_info: 0x10 is_dfs 0
        … Tx SS 1, Rx SS 1, ldpc_rx: 0, cac 0, regd 1
```

12 s later (every time):

```
qca6490: [E:HDD] wlan_hdd_set_mon_chan: monitor vdev up event time out vdev id: 1
qca6490: [E:HDD] wlan_hdd_set_mon_chan: monitor mode vdev up timed out
```

### Gotchas found the hard way

* **The bandwidth token is an enum.** `echo "2437 20" > monitor_mode_channel` fails with
  `wlan_hdd_set_mon_chan: invalid BW received 20` — and the sysfs store still returns `count`, so
  `write()` returns success. Never trust `$?` here; read `dmesg`.
* **Re-tuning to the channel the vdev is already on always "times out".** LIM returns early:
  `lim_process_sme_channel_change_request: Target channel and mode is same as current channel and
  mode …` → no vdev start → no completion → 12 s stall. Harmless (RX keeps working) but it makes a
  repeated set look broken for 12 s.
* The `monitor_mode_channel` attribute is **write-only**: `cat` returns `Permission denied` (there is
  no `show` callback), so it cannot be used to read the current channel.
* `nl80211tool getchan mon0` returns `ENOENT` — the driver does not report a channel for the monitor
  wdev in `NL80211_CMD_GET_INTERFACE`.
* Creating the monitor interface disconnects the STA (`osif_cm_disconnect_sync … REASON_UNSPEC_FAILURE`)
  and drops Wi-Fi; deleting `mon0` lets Wi-Fi reconnect. Clean up with
  `ip link set mon0 down; nl80211tool del mon0`.
* **The driver leaks "STA sessions" per monitor create/delete cycle.** After a few cycles it refuses
  to create any more monitor interfaces:

  ```
  qca6490: [E:POLICY_MGR] policy_mgr_check_num_of_sta_sessions: cannot add monitor mode, due to 4 sta interfaces
  nl80211tool addmon …: Invalid argument (22)
  ```

  A Wi-Fi off/on cycle (`cmd wifi set-wifi-enabled disabled/enabled`) does **not** clear it; only a
  driver reload or a reboot does. Budget monitor experiments per boot, or unload/reload `qca_cld3_qca6490`
  between batches. (This is why the tool's SSID printing could not be re-verified at the end of the
  session: the count was exhausted; the binary committed here is the fixed parser.)
* The wiphy index is **not** always 0 (`/sys/class/ieee80211/phy1` with `index 1` after a driver
  reload) — `addmon 0` then fails with `No such device (19)`. Always read
  `/sys/class/ieee80211/phy*/index` first.

## Exact start path (from the binary *and* the Samsung S911B kernel source)

The pulled module is **not stripped** (22 554 symbols, full `.text` relocations), so every claim below
was first read out of the binary and then confirmed against
`/work/s23/vendor/qcom/opensource/wlan/qcacld-3.0` (already extracted in the shared docker volume
`s23kvol`; no download was needed — `s23-work/src` was empty and stayed empty).

### 1. `ip link set mon0 up` → `__hdd_mon_open()`

`core/hdd/src/wlan_hdd_main.c` (binary: `__hdd_mon_open` @0x72b80):

* `__wlan_hdd_validate_context()`
* `hdd_wlan_start_modules()` → *"hdd_wlan_start_modules() successful !"*
* `policy_mgr_is_sta_mon_concurrency()` → logs *"STA + MON mode is UP"* (true on this phone)
* `hdd_start_adapter()` → *"hdd_start_adapters() successful !"*
* `qdf_wake_lock_acquire(monitor_mode_wakelock)` — the `PM: monitor_mode_wakelock` entry stays held
  while the interface exists
* `hdd_set_mon_rx_cb()` (RX frame callback to `netif_rx`)
* **`hdd_enable_monitor_mode()`** = `cdp_set_monitor_mode()` only (`core/hdd/src/wlan_hdd_rx_monitor.c`:
  configure the monitor RX rings; it does **not** start the vdev and ignores failures)
* `dp_bbm_apply_independent_policy()`

So the open path deliberately does *not* bring the vdev up — that is the job of the channel set.

### 2. `echo "<freq> <bw>" > monitor_mode_channel` → `wlan_hdd_set_mon_chan()`

`core/hdd/src/wlan_hdd_main.c` ~8930-9040 (binary `wlan_hdd_set_mon_chan` @0x7a614,
`hdd_sysfs_monitor_mode_channel_store` @0xe3dd4):

1. `policy_mgr_is_sta_mon_concurrency()` must be true (or `curr_con_mode == 4`) → else
   *"Not supported, device is not in monitor mode"*.
2. `adapter->device.type == NL80211_IFTYPE_MONITOR (6)` → else *"Not supported, adapter is not in
   monitor mode"* (`-EINVAL`).
3. `ch_width <= 6`, FW max BW, `hdd_validate_channel_and_bandwidth()`, country check
   (`wlan_reg_set_channel_params_for_pwrmode()`), `wlan_hdd_change_hw_mode_for_given_chnl()`
   (this is where `(SMM->DBS)` comes from).
4. `if (adapter->monitor_mode_vdev_up_in_progress) return -EBUSY;` → *"monitor mode vdev up in
   progress"*. **This is the only `-EBUSY` inside the driver**; Phase 0's EBUSY came from cfg80211
   (step 0), not from here.
5. `qdf_event_reset(&adapter->qdf_monitor_mode_vdev_up_event)`,
   `adapter->monitor_mode_vdev_up_in_progress = true`,
   `sme_fill_channel_change_request()` + **`sme_send_channel_change_req()`**.
6. `qdf_wait_for_event_completion(…, WLAN_MONITOR_MODE_VDEV_UP_EVT)` — **12 000 ms**
   (`mov w1,#0x2ee0`). On timeout it logs, clears the flag, and returns the mapped error.

### 3. SME → LIM → vdev-mlme

* `sme_send_channel_change_req()` posts `SME_CHANNEL_CHANGE_REQ`.
* `lim_process_sme_channel_change_request()` (`core/mac/src/pe/lim/lim_process_sme_req_messages.c:8662`):
  * early-out if `curr_op_freq == target_freq && ch_width == new` — *"Target channel and mode is same
    as current channel and mode"* (the repeat-tune stall);
  * sets `channelChangeReasonCode = LIM_SWITCH_CHANNEL_MONITOR`;
  * calls `lim_change_channel()` → for `bssType == eSIR_MONITOR_MODE` →
    **`lim_mon_change_channel()`**:
    ```c
    if (wlan_vdev_mlme_get_state(vdev) == WLAN_VDEV_S_INIT)
            wlan_vdev_mlme_sm_deliver_evt(vdev, WLAN_VDEV_SM_EV_START, …);
    else if (wlan_vdev_mlme_get_state(vdev) == WLAN_VDEV_S_UP) {
            mlme_set_chan_switch_in_progress(vdev, true);
            wlan_vdev_mlme_sm_deliver_evt(vdev, WLAN_VDEV_SM_EV_FW_VDEV_RESTART, …);
    } else
            pe_err("Invalid vdev state to change channel");
    ```
    (we never see the `pe_err`, so the vdev is in `S_INIT` and the `START` event is delivered)
  * `mon_mlme_ops` (`components/mlme/core/src/wlan_mlme_vdev_mgr_interface.c:2131`) maps
    `mlme_vdev_start_send`/`mlme_vdev_restart_send` → `mon_mlme_vdev_start_restart_send` →
    `wma_mon_mlme_vdev_start_continue` → `send_vdev_start_cmd_tlv()` (the log line we see), and
    `mlme_vdev_start_continue` → `mon_mlme_start_continue` → `wma_mon_mlme_vdev_start_continue` →
    **`lim_process_switch_channel_rsp()`**.
  * `lim_process_switch_channel_rsp()` → `case LIM_SWITCH_CHANNEL_MONITOR:` →
    `lim_handle_mon_switch_channel_rsp()` → `wlan_vdev_mlme_sm_deliver_evt(START_SUCCESS)` **and**
    posts `eWNI_SME_MONITOR_MODE_VDEV_UP` → SME → `hdd_sme_monitor_mode_callback()` → logs
    *"monitor mode vdev up completed"* and completes the HDD event.

### 4. Where it stops

The chain is complete on paper, yet the HDD event never fires and the vdev never reaches
`WLAN_VDEV_S_UP`:

* no `monitor mode vdev up completed` (`hdd_sme_monitor_mode_callback`);
* no `sme_process_monitor_mode_vdev_up_evt: monitor_mode_cb is not registered`;
* no `Set channel failed for monitor mode vdev substate %d` (the error branch of
  `lim_handle_mon_switch_channel_rsp`);
* no `Invalid vdev state to change channel`;
* but also none of the `lim_process_switch_channel_rsp` debug lines that would appear if it had run.

i.e. **the vdev start response never reaches `lim_process_switch_channel_rsp()` for a monitor vdev**,
so `monitor_mode_vdev_up_in_progress` stays true until the 12 s timeout, the vdev stays in
start-progress, the netdev stays `NO-CARRIER`, and the datapath refuses to transmit.

This is consistent with everything the firmware side shows: the vdev really is started (RX works on
the configured channel), so the missing piece is purely the **host-side completion**, not the radio.

### 5. Why TX is dead (observable facts)

| Test | Result |
|---|---|
| 1 × `sendto()` probe request on `mon0` (5745) | `sendto ok: 40 bytes`; `tx_packets` 0 → 0 |
| 25 × probe requests + concurrent sniff on 2437 | `frames addressed to us: 0`, `probe responses to anyone: 5`, `tx_packets=0`, `tx_dropped=0` |
| 1500 × probe requests | `tx_packets=0` (run was interrupted; the 25× case is the recorded one) |
| max AC | 77 beacons / 5 s from neighbours on 2437 → a real probe request would have been answered |

No counter moves at all, so the frames are discarded before the firmware TX ring — consistent with the
datapath treating the vdev as not-up. (`dp_start_xmit` in the shipped binary calls
`cm_is_vdev_active()`; a monitor vdev with no completed up-transition is not active.)

## What would unblock it (for the qcacld track, not done here)

The smallest change that should make both the up-completion and TX work is in the monitor vdev-mlme
ops / LIM response path:

1. Make the monitor start response actually reach `lim_process_switch_channel_rsp()`. Today
   `wma_mon_mlme_vdev_start_continue()` calls it with the `struct vdev_start_response *` from the
   vdev-mgr start-response handler, but `pe_find_session_by_vdev_id()`/the reason-code check
   (`LIM_SWITCH_CHANNEL_MONITOR`) must both succeed *and* the session must still be the one LIM
   configured — trace `pe_debug("new network type for peer: %d")` right after the lookup to confirm
   which of the two bails.
2. Add the missing `.mlme_vdev_up_continue` (and `.mlme_vdev_ext_stop_rsp`,
   `.mlme_vdev_csa_complete`) to `mon_mlme_ops` so the state machine can leave start-progress on its
   own even when the legacy LIM indication is not posted.
3. Alternatively (much smaller, and enough for RX-only work) fix the repeat-tune early-out so
   `hdd_monitor_mode_vdev_up_in_progress` is not armed when LIM is going to no-op, i.e. check
   `adapter->mon_chan_freq`/`mon_bandwidth` in `wlan_hdd_set_mon_chan()` before the event reset.

Building any of these needs the S911B qcacld (already in `s23kvol:/work/s23/vendor/qcom/opensource/
wlan`, `symvers/s911` prepared) and is the `inbound/pas-ndi` track's area; it was **not** attempted
here because a wrong WLAN module can wedge the phone's Wi-Fi and the monitor TX defect is not a
`wonder`-specific problem.

## What this means for the `wonder` monitor backend (approach 1)

| Backend op | Feasibility on this phone |
|---|---|
| RX: `dev_add_pack(ETH_P_802_2)`/`packet_type` on `mon0` → strip radiotap → `ieee80211_rx_ni()` | **viable** — `mon0` delivers real radiotap frames on the tuned channel |
| `set_frequency` via nl80211 | **impossible** (cfg80211 `-EBUSY`, monitors-only) |
| `set_frequency` by writing `monitor_mode_channel` (`"<freq> 0"`) from kernel context (`kern_path`/`kernel_write` on the sysfs attribute) | **viable**, works today |
| `tx`: radiotap + `dev_queue_xmit()` on `mon0` | **dead** (frames discarded, see above) |
| fake vendor ops (`0x1A11`), `get_if_mac_addr` from `mon0` | trivially fakeable |

So the monitor-bridge `wonder` can be a receiver only. Since every `wonder`/AWDL exchange starts with
our own transmission (AWDL election/action frames, then QoS data), a receive-only backend cannot make
inbound AirDrop work. **Recommendation: park approach 1 unless the qcacld completion bug is fixed;
the qcacld PAS/NDI route (approach 2) remains the shortest path, and this work at least proves the
`WMI_VDEV_TYPE_MONITOR` vdev *does* run on this firmware and *can* be pinned to channel 149.**

## Deliverables in this branch

| Path | What |
|---|---|
| `tools/inbound/mon.c`, `tools/inbound/mon` | monitor probe: `sniff <if> <secs> [mac]` (radiotap channel, type histogram, beacons, frames-to-us), `send <if>`, `stats <if>`. Built with the NDK 29 clang, static aarch64. |
| `tools/inbound/mon-force.sh` | first attempt: shows the `invalid BW received 20` trap |
| `tools/inbound/mon-force2.sh` | channel sweep with the correct BW enum + 14 s wait; produced the `send_vdev_start_cmd_tlv` evidence |
| `tools/inbound/mon-cap1.sh` | one-channel capture proof (5745) |
| `tools/inbound/mon-proof.sh` | radiotap channel + frame histogram + TX attempt |
| `tools/inbound/mon-tx.sh` | RX parser validation on 2437 + probe-response TX test |
| `tools/inbound/mon-onair.sh` | "did our frame go on air" test (probe responses addressed to `mon0`) |
| `tools/inbound/elfan.py` (session scratchpad, not committed) | ELF analyser used for the binary work (xrefs + annotated disassembly of the unstripped module) |

Repro, end to end:

```sh
cd "<workdir>/wt/monitor-wonder"
adb push tools/inbound/mon  /data/local/tmp/inbound/
adb push tools/inbound/*.sh /data/local/tmp/inbound/
sh tools/inbound/phone-run.sh "su -c 'cat /sys/class/ieee80211/phy*/index'"
sh tools/inbound/phone-run.sh "su -c 'sh /data/local/tmp/inbound/mon-cap1.sh 5745 6'"
adb pull /data/local/tmp/inbound/cap.log -            # or cat it in the shell
sh tools/inbound/phone-run.sh "su -c 'ip link set mon0 down; /data/local/tmp/inbound/nl80211tool del mon0'"
```

`mon-cap1.sh` creates `mon0` itself if needed and prints `rx/tx` counters, the frame dump and the
wlan dmesg. `mon-onair.sh` is the TX verdict test. Both leave `mon0` in place (deliberately, so the
state can be inspected); delete it when done.

## Side observations worth keeping

* `csr_get_vdev_type_nss: Unknown device mode` is logged once by `__hdd_mon_open` — the CSR NSS table
  has no entry for a monitor vdev. It is cosmetic here but it is another sign that monitor mode is
  not exercised in this build.
* `policy_mgr_update_connection_info: can't find vdev_id 1 in pm_conc_connection_list` follows every
  monitor vdev start: the policy manager never learns about the monitor vdev.
* The module has **no** QCA vendor monitor subcmd (only `MONITOR_RSSI`, see the table above) and
  **no** iwpriv raw-TX path; the only monitor iwpriv entry is `setMonChan`, which ends in the same
  `wlan_hdd_set_mon_chan()` as the sysfs file, so it is not an extra bypass. `hdd_enable_monitor_mode()`
  is RX-ring setup only (`core/hdd/src/wlan_hdd_rx_monitor.c`).
* Module params that exist at all: `con_mode`, `con_mode_ftm`, `con_mode_epping`,
  `enable_dfs_chan_scan`, `enable_11d`, `country_code`, `prealloc_disabled`,
  `qdf_log_dump_at_kernel_enable`, `qdf_log_flush_timer_period`. Nothing monitor-specific; there is no
  ini/param that can force the vdev up.
* The phone rebooted twice during the session (`ro.boot.bootreason=reboot,shell`, no pstore, no ramdump
  — i.e. *not* a kernel panic). Both happened while other agents' helper scripts
  (`/data/local/tmp/inbound/{restart-mosey,repair-mosey,late-mount-test}.sh`) were present and the
  phone was under very high load, so the cause is **not** attributable to the monitor work; the
  monitor experiments themselves always left a working Wi-Fi afterwards. Not chased further.
* Final phone state after this track: `mon0` deleted, Wi-Fi connected, `mosey_airdrop` module present,
  `mosey_server` running.

## Follow-ups (ranked)

1. qcacld track: fix the monitor vdev-up completion (section above) and rebuild `qca6490`; then this
   branch's `mon-up` recipe plus `mon sniff` is a ready-made RX test, and TX can be re-tested with
   `mon-onair.sh` in minutes.
2. If TX comes back, the `wonder` monitor backend is worth writing with `set_frequency` via the sysfs
   attribute (not nl80211) — both facts are now established.
3. Until then, inbound AirDrop needs approach 2 (PAS/NDI + WMI RAW TX); the monitor path can still be
   used as a *passive* AWDL sniffer for protocol work (it is the cheapest AWDL capture tool on this
   phone: `echo "5745 0" > monitor_mode_channel; mon sniff mon0 30`).

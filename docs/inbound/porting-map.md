# OPAirDrop (SM8750) → qca6490 / SM-S911B porting map

Track **E — protocol/porting analysis** (branch `inbound/research`). No phone changes; no code shipped.
Companion to [`RESEARCH-LOG.md`](RESEARCH-LOG.md) (Phase 0 monitor evidence) and the plan
`~/.commandcode/plans/inbound-airdrop-s23.md`.

**Scope.** Answer one question with evidence: *what exactly has to be built to get Mac/iPhone → S23
AirDrop, and what is the smallest version of it that can work?*

**Bottom line up front.**

1. The S911B qcacld tree contains **every RAW-frame primitive OPAirDrop used** — NDI (vdev type `0x7`),
   `mgmt_txrx`/WMI RAW TX, monitor RX with the *same* `dp_rx_mon_dest_1.0.c` file name, the RX MAC
   filter WMI command, RAW decap, `WMI_PEER_TYPE_NAN_DATA`, and all three ADDBA CDP calls.
2. It contains **none of the PAS/Wondertap layer** — no `QDF_PASSTHRU_MODE`, no
   `WMI_VDEV_TYPE_WIFI_PASSTHRU`, no `wonder`, no `wondertap` string anywhere in the wlan tree.
   That is exactly what OPAirDrop's overlay supplies, and exactly what we must port.
3. So the OPAirDrop recipe transfers structurally, but it is **~3,200 lines of driver overlay across
   8 patches**, written against kernel 6.6.118 / `peach-v2`, to be re-aimed at kernel **5.15.197** /
   `qca6490`.
4. **The single hard blocker is unchanged and is firmware-side**: the stock monitor vdev never reaches
   UP (Phase 0). OPAirDrop does not avoid that — it *also* needs a monitor vdev, it just uses it only
   for reception. Independently, `owly` reports the identical PCI ID (`17cb:1103`, WCN6855) as
   *"Can't create the monitor interface both modes need"*.
5. Therefore **the userspace alternative is not an alternative** — it needs the same broken primitive.

---

## 1. Source acquisition (Task 2)

Downloaded from `opensource.samsung.com` via the browser (Cloudflare-gated; bare `curl` → 403).
Search row: model `SM-S911B`, version **`S911BXXUAGZIF`**, `uploadId 14350`, source `attachId 48681`.

| Item | Value |
|---|---|
| File | `SM-S911B_17_Opensource.zip` |
| Size | **672,580,936 B** (641.42 MB) — matches the size predicted in `HANDOFF.md` §E exactly |
| SHA-256 | `fb9abae2abe4779d5043145a5c996c4ca342a54ed2679fb45d2e741321c9a167` |
| Members | `Kernel.tar.gz` 641,074,706 B · `Platform.tar.gz` 42,325,282 B · 2 READMEs |
| Extracted to | `s23-work/src/s23` (host tree), **3.3 GB** |
| — `kernel_platform/` | 2.6 GB · `Makefile` says `VERSION=5 PATCHLEVEL=15 SUBLEVEL=197` ✅ matches `uname -r` |
| — `vendor/` | 651 MB |
| wlan subtree | `fw-api` 120 MB · `qca-wifi-host-cmn` 26 MB · `qcacld-3.0` 26 MB · `platform` 1.3 MB · `utils` 2.5 MB |
| Build target | `README_Kernel.txt`: `BUILD_TARGET=dm1q_eur_openx` → **`dm1q` = SM-S911B** ✅ right tree |
| Configs present | `arch/arm64/configs/vendor/kalama_GKI.config`, `lego.config`, `kalama_sec_defconfig` |

**Assumption / deviation, stated explicitly:** Docker (colima, `linux/amd64`) *is* available, but the
container is amd64-emulated on this arm64 host, so expanding a 641 MB gzip would be many times slower
than native. Extraction was therefore done **natively on the host** into
`s23-work/src/s23`. For builds, bind-mount it at the path the existing scripts expect:

```sh
docker run --rm --platform linux/amd64 \
  -v "<workdir>/src/s23:/work/s23" \
  -v s23kvol:/work …
```

No `/work/s23` volume was pre-created (`docker volume ls` was empty), so nothing was shadowed.

Checksum log kept at `src/SM-S911B_17_Opensource.zip.sha256`.

---

## 2. What OPAirDrop actually does (Task 1)

Sources: `docs/SM8750-AWDL.md`, `docs/PORTING.md`, `docs/TECHNICAL.md`, `kernel/patches/*`,
`kernel/driver/*`, `kernel/wonder/*`, `kernel/provider/*`, `module/bin/*.sh`.

### 2.1 The central trick: host identity ≠ firmware identity

The SM8750/PJZ110 stock firmware **lacks** native PAS, and creating the reference platform's `type 9`
passthru vdev **asserts the firmware**. OPAirDrop therefore keeps the PAS *host* object and gives the
*firmware* an identity it already understands:

```
Mosey / Wonder
      │
      ▼
QDF_PASSTHRU_MODE        ← host object, ops table, netdev, "PAS semantics"
      │
      ▼
WMI_VDEV_TYPE_NDI = 7    ← the CREATE identity actually sent to firmware
```

`mlme_get_vdev_types()` picks the firmware type; the running module sets `passthru_fwtype=7`
(`SM8750-AWDL.md` §2.1). The host keeps dispatching WonderTap init / set-freq / data callbacks while
the firmware sees an NDI.

### 2.2 Primitive inventory

| Primitive | OPAirDrop mechanism | Cited location |
|---|---|---|
| PAS host mode | `QDF_PASSTHRU_MODE`, `wlan_op_mode_passthru`, `PM_PASSTHRU_*`, netdev ops, `CONFIG_DRIVER_PASSTHRU_MODE`/`CONFIG_WONDER_SUPPORT` | `SM8750-AWDL.md` §2.1; `0003` |
| Firmware vdev identity | `WMI_VDEV_TYPE_NDI` = 7, chosen by `mlme_get_vdev_types`, `passthru_fwtype` | §2.1 |
| Passthru vdev type (rejected) | `WMI_VDEV_TYPE_WIFI_PASSTHRU` = 9 — asserts firmware on stock | §1 |
| self-peer + AST | DEFAULT self-peer on the vdev, then real HTT peer-map for peer id / AST index | §2.2 |
| START/RESTART dispatch | PAS/NDI combined case; match to the single pending request | §2.3, `wma_dev_if.c`, `target_if_vdev_mgr_rx_ops.c` |
| host-only UP | finish UP on host, skip `WMI_VDEV_UP`; param `passthru_ndi_no_up=1`; releases the UP wakelock | §2.4, `wma_mon_mlme_vdev_up_send()` in `wma_utils.c` |
| Management TX | `mgmt_txrx`/WMA raw submit of complete probe-request and action frames | §3.1–3.2 |
| AWDL **data** TX | explicit-argument **WMI RAW TX**, `mgmt.tx_param.frame_type = DATA`, `tx_params_valid=true`, `retry_limit`, `bw_mask` (20 MHz); 6 Mbps early → VHT MCS8/2SS later | §3.2–3.3 |
| Frame discriminator | FC `0x0088` (QoS DATA), no-DS/unprotected, SA = PAS MAC, LLC/SNAP `aa aa 03 00 17 f2 08 00` | §3.3 |
| Auxiliary **RX** | native monitor vdev beside the PAS session; `packet_type` → radiotap + 802.11 → `ETH_P_802_2` → `netif_rx()` | §4.1 |
| RX MAC filter | `wmi_unified_set_mac_addr_rx_filter()` → `WMI_VDEV_ADD_MAC_ADDR_TO_RX_FILTER_CMDID` (vdev, MAC, 5745 MHz, set/clear); response `1`=success `0`=rejected; response taken on the P2P event path | §4.2 |
| Target peer | learn peer from unicast TCP or directed ADDBA → `WMI_PEER_TYPE_NAN_DATA`; 8 target slots | §4.3 |
| RAW decap | `wmi_vdev_param_rx_decap_type = htt_cmn_pkt_type_raw` | §4.3 |
| ADDBA / native RX | `cdp_addba_requestprocess` → `cdp_addba_responsesetup` → send Response → `cdp_addba_resp_tx_completion` → native HOST_BUF/RXDMA/REO | §4.4 |
| Channel policy | fixed **5745 MHz / ch 149 / 20 MHz**, list `[149]`; matcher holds the freq while armed | §5 |
| Throughput | A-MSDU (≤5 MSDU, ≤7935 B, 1 ms collect window), VHT MCS8/2SS, 20 MHz | §6 |
| Wonder binding | `opairshare_wonder_provider` exposes `cnss_set_vendor_wonder_priv_data()` via the component framework | `TECHNICAL.md` §6.1 |

### 2.3 Measured stages (the empirical ladder we are trying to reproduce)

| Stage | Result | What it proves |
|---|---|---|
| 9–10 | NDI CREATE, self-peer MAP, START, host-only UP; 2412 MHz broadcast QoS frame captured over the air | PAS/NDI lifecycle works on stock firmware |
| 12–15 | management TX + aux monitor RX on the same PAS netdev; real AWDL MIF captured | raw bridge + Wonder/Mosey plumbing |
| **23** | **fixed ch 6, native TCP probe 3/3, Android→Mac 4213-byte file received** | **discovery + small transfer over the monitor path alone** |
| 36 | RX matcher raised 256 KiB download median 14.76 → 145.43 KiB/s | RX MAC filter is the delivery accelerator |
| 41 | 1 MiB file after repeated Start/Stop re-arm | matcher session retirement works |
| 56D | monitor 248 KiB/s vs native REO 1355 KiB/s; 8 MiB + 17,113,981 B files | native RXDMA/REO is a throughput feature only |
| 62–63 | 128 MiB in 131.152 s | VHT2SS + 5-MSDUs + 1 ms batching |

**Stage 23 is the existence proof for the minimum viable subset** (§5): it needed no RX matcher, no
target peer, no ADDBA and no native REO.

---

## 3. The S911B tree — presence map (Task 3)

Queried against
`s23-work/src/s23/vendor/qcom/opensource/wlan` (tree size 176 MB total).

### 3.1 Primitive-by-primitive

| Primitive | Symbol / string searched | S911B result | Verdict |
|---|---|---|---|
| PAS host mode | `QDF_PASSTHRU_MODE` | **0 files** | **ABSENT — must add** |
| `PASSTHRU` (any case, whole tree) | `PASSTHRU` | **0 files** | **ABSENT** |
| Passthru fw vdev type | `WMI_VDEV_TYPE_WIFI_PASSTHRU` | **0 files**; enum ends `NDI 0x7`, `MESH_POINT 0x8` (`fw-api/fw/wmi_unified.h:14995,14997`) | **ABSENT — do not add (§7)** |
| NDI fw vdev type | `WMI_VDEV_TYPE_NDI` = `0x7` | **8 files** — `wmi_unified.h:14995` | **PRESENT** ✅ |
| vdev type chooser | `mlme_get_vdev_types` | `components/mlme/core/src/wlan_mlme_vdev_mgr_interface.c:1285`; `QDF_MONITOR_MODE→WMI_HOST_VDEV_TYPE_MONITOR`, `QDF_NDI_MODE→WLAN_VDEV_MLME_TYPE_NDI` (l.1317-1322) | **PRESENT — add one `case`** ✅ |
| NAN Data peers | `NAN_DATA` | **53 files** | **PRESENT** ✅ |
| NAN/NDI plumbing | — | `components/nan/`, `wlan_hdd_nan.c`, `wlan_hdd_nan_datapath.c`, `CFG_NAN_ENABLE`←`gEnableNanSupport` (`components/nan/dispatcher/inc/cfg_nan.h:50`) | **PRESENT** ✅ |
| Policy-manager NDI mode | `PM_NDI_MODE` | `wlan_policy_mgr_public_struct.h:339` | **PRESENT** ✅ |
| mgmt submit framework | `mgmt_txrx` / `mgmt_tx_wmi` | **68 files / 7 files** | **PRESENT** ✅ |
| RX MAC filter command | `wmi_unified_set_mac_addr_rx_filter` / `WMI_VDEV_ADD_MAC_ADDR_TO_RX_FILTER_CMDID` | **3 files / 3 files** | **PRESENT** ✅ |
| RAW decap | `WMI_VDEV_PARAM_RX_DECAP_TYPE` (`wmi_unified.h:16282`, `0x5b`) + `htt_cmn_pkt_type_raw` (`cdp_txrx_cmn_struct.h:368`) + `rx_decap_type` (17 files) | all present | **PRESENT** ✅ |
| ADDBA CDP API | `cdp_addba_requestprocess`, `cdp_addba_responsesetup`, `cdp_addba_resp_tx_completion` | all 3 (e.g. `lim_process_action_frame.c:1623,1642`, `lim_send_management_frames.c:6091`) | **PRESENT** ✅ |
| Monitor RX datapath | `osif_rx_mon` | `dp/wifi3.0/monitor/dp_rx_mon.c:1624` | **PRESENT** ✅ |
| Monitor DP **1.0** | `dp_rx_mon_dest_1.0.c` | **same file name exists**: `dp/wifi3.0/monitor/1.0/dp_rx_mon_dest_1.0.c` (2,396 lines) | **PRESENT** ✅ (2.0 also present) |
| Monitor vdev up (host side) | `__hdd_mon_open` / `hdd_mon_open` | `wlan_hdd_main.c:2829,2905`; `.ndo_open = hdd_mon_open` (l.6047) | **PRESENT but broken on this fw (§4)** ⚠️ |
| host-only UP hook | `wma_mon_mlme_vdev_up_send()` | **`qcacld-3.0/core/wma/src/wma_utils.c:4748`** (decl `wma_api.h:724`) | **PRESENT — 1:1 anchor** ✅ |
| Wonder provider | `wondertap`, `WONDER_SUPPORT`, `wlan_hdd_wondertap`, `wonder` in `platform/` | **0 files everywhere**; no `wonder/` dir in `vendor/qcom/opensource/wlan` | **ABSENT — must port** |
| cnss2 / pld targets | — | `platform/cnss2/`, `platform/cnss_utils/`, `platform/inc/`, `core/pld/src/pld_common.c`, `pld_pcie.{c,h}` | **PRESENT** ✅ (hooks absent) |
| HAL for the chip | — | `hal/wifi3.0/` has a **dedicated `qca6490/`** dir (`hal_6490.c`, `hal_6490_rx.h`, `hal_6490_tx.h`); also `kiwi/`, **no `peach/`** | **needs re-aim, see §3.3** ⚠️ |

### 3.2 Patch-by-patch map

Mechanical size of the donor: `0003` 14 hunks/53 lines · `0004` 1/6 · `0005` 19/422 ·
`0006` 22/1263 · `0007` **117/1458** · plus drop-in overlay headers. **Total ≈ 3,200 added lines.**

| # | OPAirDrop patch | Touches | S911B counterpart | Verdict |
|---|---|---|---|---|
| 0001 | `wonder-sun-bazel` | `vendor/oplus/kernel/wifi/oplus_local_modules.bzl` | Samsung builds qcacld via **Kbuild**, not Oplus bazel DDK | **NOT APPLICABLE** |
| 0002 | `exact-platform-target` | same `.bzl` | n/a; module name is `qca_cld3_qca6490` | **NOT APPLICABLE** (→ Kbuild edit instead) |
| 0003 | `stage2a-qdf-enums-policy-buildchain` | `fw-api/fw/wmi_unified.h`, `dp/inc/cdp_txrx_cmn_struct.h`, `qdf/inc/qdf_types.h`, `qdf/src/qdf_types.c`, `qcacld-3.0/Kbuild`, `Kconfig`, `configs/config_to_feature.h`, `policy_mgr_public_struct.h` + `.bzl` | **all 8 real files exist at identical paths**; drop the `.bzl` hunk | **NEEDS PORT** — low risk, the cleanest patch |
| 0004 | `mac80211-rate-control-for-wonder` | `arch/arm64/configs/vendor/sun_perf.config` | `arch/arm64/configs/vendor/kalama_GKI.config` (+ `lego.config`) — both exist | **NEEDS PORT** — retarget file name, re-check symbols |
| 0005 | `stage2b-pld-cnss2-wonder` | `platform/cnss2/main.c`, `platform/cnss_utils/cnss_common.h`, `platform/inc/cnss2.h`, `pld_common.{h,c}`, `pld_pcie.h` + `wonder/main.c` | every file exists; all `wonder` hooks **absent** | **NEEDS PORT** — provider registration is new work |
| 0006 | `stage3-hdd-ops-lifecycle-ddk` | `wlan_hdd_main.c` (20,328 l), `wlan_hdd_tx_rx.{c,h}`, `wlan_hdd_power.c` (3,640 l), `wlan_hdd_driver_ops.c`, **new** `wlan_hdd_wondertap.{c,h}` | all exist; adds `case QDF_PASSTHRU_MODE:` next to `case QDF_MONITOR_MODE:` in the adapter-start switch | **NEEDS PORT** — lifecycle core |
| 0007 | `session-dp-and-hardware-guards` | 40 files: `dp/wifi3.0/{dp_rx,dp_peer,dp_tx,dp_rx_err,dp_main,dp_stats}.c`, `hal/wifi3.0/{kiwi/hal_kiwi.c,peach/hal_peach.c}`, `hal_internal.h`, `hal_rx.h`, `umac/mlme/*`, `policy_mgr/*`, `components/dp/*`, `core/mac/{sir_api,wni_api}`, `lim_api.h`, `qdf_nbuf.h`, … | all exist; **`hal_peach.c` → `qca6490/hal_6490.c`**; `hal_kiwi.c` → n/a | **NEEDS PORT — the big one** (117 hunks) |
| — | overlay headers `wma_opairshare_*.h` (11), `wlan_hdd_opairshare_*.h` (7), `agg-core.h`, `collect-core.h`, `cdp_txrx_mob_def.h`, `dp_opairshare_rx_audit.h` | new files | none exist | **NEEDS PORT** — drop in, then reconcile APIs |
| — | `kernel/wonder/` (25 files) + `kernel/provider/` | vendor tree `wonder/` | **no `wonder/` dir** | **NEEDS PORT** — 6.6 → 5.15 mac80211 deltas |
| — | policy-manager concurrency rows (1081 lines / 6 files) | generated by `insert_passthru_tables.py`, **not** in any patch | `wlan_policy_mgr_pcl.c`, `wlan_policy_mgr_get_set_utils.c` present | **NEEDS PORT** — must be regenerated for qca6490's table, do not copy |

### 3.3 qca6490 (WCN6855) vs SM8750 (`peach-v2`) — the differences that actually bite

| Dimension | OPAirDrop / SM8750 | This S911B / qca6490 | Consequence |
|---|---|---|---|
| Platform / WLAN product | `sun` / **`peach-v2`** | `kalama` / **`qca6490`** | module is `qca_cld3_qca6490.ko` |
| HAL dir | `hal/wifi3.0/peach/hal_peach.c`, `kiwi/hal_kiwi.c` | **`hal/wifi3.0/qca6490/hal_6490.{c}`, `hal_6490_rx.h`, `hal_6490_tx.h`**; **no `peach/`** | every `0007` HAL hunk must be re-expressed against `hal_6490_*`; `HWIO_REO_R0_*` / `HAL_REO_R0_CONFIG` do exist (`hal_6490_rx.h:286`) so the pattern carries |
| Kernel | **6.6.118** (verified baseline) | **5.15.197** | netdev ops, cfg80211/mac80211 structs, `qdf_nbuf`, `netif_rx` semantics, ETH_P_802_2 handler registration all differ; `wonder.ko` must be rebuilt, not copied |
| Build system | Oplus bazel DDK (`define_oplus_ddk_module`) | Samsung Kbuild `M=` + `Module.symvers` | patches `0001/0002` vanish; Kbuild/Kconfig hunks from `0003` are the real work |
| Monitor DP | uses **1.0** (`dp_rx_mon_dest_1.0.c`) | **1.0 and 2.0 both present**, same filenames | good: the 1.0 path exists verbatim; must confirm which one the qca6490 config selects |
| fw-api version | their tree | 120 MB `fw-api` | **do not copy WMI structs** — recompile against this `fw-api`; TLV layout drift is the top silent-failure risk |
| Chip class | WCN7850-class (FastConnect 7800 era) | **WCN6855** (`17cb:1103`) | different firmware lineage; see §7 |
| Existing runtime evidence | NAN Data + monitor proven on their stock fw | `wifi-aware0` exists, NAN supported; **monitor vdev never UP** | NDI likely OK; monitor is the open question |

---

## 4. The blocker, restated with tree evidence

Phase 0 (`RESEARCH-LOG.md`) observed, on this exact firmware:

* `addmon` succeeds and `mon0` appears as `link/ieee802.11/radiotap`;
* `setchan` → **EBUSY** on 2437 / 5745 / 2412, interface up *and* down;
* RX counters stay 0; injected frames never appear;
* dmesg shows `__hdd_mon_open` … but **never** `monitor mode vdev up completed`.

The source explains all of it. `hdd_set_monitor_mode_freq()` (in
`wlan_hdd_main.c:8984-9048`) is guarded by `adapter->monitor_mode_vdev_up_in_progress` and returns
**`-EBUSY`** while a monitor up is outstanding; the up itself is a *blocking wait for a firmware
event* (`qdf_wait_for_event_completion(..., WLAN_MONITOR_MODE_VDEV_UP_EVT)`, timeout
`SME_CMD_VDEV_START_BSS_TIMEOUT`). The completion at `wlan_hdd_main.c:19924`
(`"monitor mode vdev up completed"`) only fires from the VDEV-UP event handler.

So: **the firmware is not completing the monitor vdev UP.** That is not a permission problem, not a
TUNABLE problem — it is the stock qca6490 firmware refusing or ignoring the monitor vdev lifecycle.
`setchan` then reports `EBUSY` because the guard is still latched.

Independent corroboration (different host driver, same silicon): `owly`'s hardware table lists

> Qualcomm WCN6855 (QCNFA765) · `ath11k_pci` · ❌ **Can't create the monitor interface both modes
> need** · ThinkPad, **`17cb:1103`**

— the same PCI ID as this phone. That is a *second, unrelated* stack failing on the same chip for the
same reason, which shifts the balance of evidence from "our kernel config" to "WCN6855 firmware".

**Consequence for OPAirDrop porting:** OPAirDrop does not sidestep the monitor. It uses the monitor
for **all reception** (`SM8750-AWDL.md` §4.1 — "create a native monitor beside the PAS session"), even
after the native REO path comes up, and it re-syncs the monitor channel
(`passthru_mon_chan_sync`). If the monitor vdev cannot come up on qca6490, **the port has no RX path**
even with PAS/NDI/RAW-TX fully working.

---

## 5. Minimum viable subset (Task 4)

### 5.1 Two candidate shapes

| Shape | Needs | Verdict |
|---|---|---|
| **A. Monitor-only** (no NDI, no RAW TX) — inject/ sniff on `mon0` | working monitor vdev + injection + channel pin | ❌ **Blocked now.** Phase 0: vdev never up, no RX, no TX, `EBUSY` on channel. |
| **B. NDI + `mgmt_txrx`/WMI RAW TX + aux monitor RX** (OPAirDrop Stage 23) | NDI CREATE/START/host-UP, RAW TX of QoS DATA, monitor for RX | ✅ **This is the minimum viable.** Discovery + a 4 KB file worked here on stock firmware before any of the RX-matching work. |

### 5.2 Exact MVP content

OPAirDrop's Stage 23 required **only** these pieces — everything in §2.3 stages 36–63 is optional:

| # | Piece | S911B status | Work |
|---|---|---|---|
| M1 | `QDF_PASSTHRU_MODE` + `wlan_op_mode_passthru` + `PM_PASSTHRU_*` + Kconfig/Kbuild switches | absent | port (mechanical) |
| M2 | `mlme_get_vdev_types`: PAS → **NDI** (`passthru_fwtype=7`) | function present, case missing | ~10 lines |
| M3 | self-peer + START/RESTART response dispatch + host-only UP (`passthru_ndi_no_up`) | `wma_mon_mlme_vdev_up_send()` present at `wma_utils.c:4748`; dispatch in `wma_dev_if.c`, `target_if_vdev_mgr_rx_ops.c` | port |
| M4 | HDD PAS netdev: `ndo_start_xmit` → `opairshare_pas_mgmt_xmit()`, radiotap strip, FC `0x0088` + Apple LLC/SNAP match, WMI RAW TX with `frame_type=DATA` | all scaffolding absent; `mgmt_txrx` present | **the core work** |
| M5 | aux monitor RX: monitor vdev → `packet_type` → `ETH_P_802_2` → `netif_rx` | `dp_rx_mon_dest_1.0.c` + `osif_rx_mon` present | port + **must make monitor come up** |
| M6 | channel pin to 5745 / ch 149 / 20 MHz | host-side policy | port |

**Explicitly NOT needed for MVP** (defer, they are throughput/latency only): RX MAC filter (M7),
target peer + RAW decap (M8), ADDBA + native RXDMA/REO (M9), A-MSDU + VHT/2SS + 1 ms batching (M10),
coexistence (`same149` state machine), RX dedup/ordering, speed history, WebUI, OShare bridge.

**But — the Mosey constraint.** End-to-end inbound needs `mosey_server` to find a **`wonder` phy**
speaking the `0x1A11` vendor commands. `wonder.ko` refuses to load without a wondertap provider
(`wonder_main.c` → `-ENODEV`), so the provider binding (patch `0005` class) and the `wonder/` tree
(ported 6.6 → 5.15) are **mandatory for a user-visible result**, even though they are not needed for
the radio proof. That splits the MVP into two gates:

| Gate | Content | Patch count | What it proves |
|---|---|---|---|
| **MVP-1 — radio proof** | M1–M6 only, driven by a throwaway test module (no wonder, no Mosey): send an AWDL QoS DATA frame, see it on a Mac capture, receive the Mac's frames via monitor | **3 patches** (`0003`, `0006`, `0007`-minimal) + ~6 overlay headers | the qca6490 firmware accepts NDI + RAW TX at all — **the project's make-or-break question** |
| **MVP-2 — inbound AirDrop** | MVP-1 + `wonder/` + provider + `0x1A11` vendor cmds + Mosey config (channels `[149]`) | **+`0005` + wonder tree + `0004`** | a Mac lists the phone and sends a small file |

### 5.3 Effort and risk

| | MVP-1 | MVP-2 |
|---|---|---|
| Donor lines to port | ~2,000 of 3,200 | ~3,200 + ~2,500 (`wonder/`) |
| Patch files | 3 of 8 | 8 of 8 |
| New uncertainties | NDI CREATE on qca6490 fw; monitor vdev UP; RAW TX DATA acceptance | + `0x1A11` vendor-cmd contract; mac80211 6.6→5.15; Mosey config protobuf field 5 |
| Order-of-magnitude effort | **weeks, not days** (~4–8 weeks part-time, incl. build bring-up) | **roughly doubles it** |
| Probability of success | **~35–45 %** (dominated by monitor-vdev-UP and RAW-TX-DATA) | ~20–30 % conditional on MVP-1 |

These are judgement calls, labelled as such — the patch counts and line counts are measured; the
probabilities are not.

The single cheapest falsifier is still one phone command: create an NDI/`nan` interface and see whether
the firmware completes its vdev UP (`dmesg | grep -iE "ndi|nan|vdev up"`). If NDI also never comes up,
MVP-1 is dead for the same reason monitor is, and the whole track closes.

---

## 6. Userspace alternative (Task 5)

The question: given Phase 0 (stock monitor vdev never reaches UP), can userspace do it instead?

### 6.1 What "userspace" could mean here

| Option | Mechanism | Blocked by |
|---|---|---|
| **owly** (`t4t5/owly`) as-is | `owlyd` takes the Wi-Fi card, runs AWDL, hands out `awdl0`; implements `owly-radio::Backend` per Linux driver (`iwlwifi`, `ath11k`, `rtw88/89`, `mt76`) | Android has **none** of those drivers — this phone is `qcacld` (`qca_cld3_qca6490.ko`). A qcacld backend would have to inject/ sniff through … the monitor vdev. Same primitive. |
| **owly "Exclusive" mode** | hidden AP via `hostapd` or ad-hoc cell instead of monitor | SAP works on this phone, but an AP vdev cannot emit arbitrary AWDL QoS DATA with Apple LLC/SNAP; no raw injection. ✗ |
| **"OPAirDrop on Android"** | OPAirDrop *is* Android — its userspace half (Mosey FFI, capability/config `LD_PRELOAD`, OShare bridge) already assumes a `wonder` phy | the pyhs comes from `wonder.ko` over qcacld PAS. Not an independent path. |
| **Pure `AF_PACKET` on `mon0`** | radiotap + `dev_queue_xmit` / `packet_type` RX | monitor vdev never UP → 0 RX, 0 TX (Phase 0, measured) |

### 6.2 Verdict

**The userspace route is not an alternative; it consumes the same broken primitive.** Every option
needs either a working monitor vdev (injection/`AF_PACKET`) or a driver-level passthru — and the
monitor vdev is precisely what fails.

The decisive piece of evidence is not ours: **owly's own supported-hardware table marks
`Qualcomm WCN6855 · 17cb:1103 · ❌ "Can't create the monitor interface both modes need"`** — the exact
PCI ID of this S23, on a completely different host driver (`ath11k_pci` on Linux 7.2.9). Two
independent stacks, one chip, the same wall. That is as close to a definitive answer as this track can
produce without firmware blobs.

**What would change this:** a firmware/`bdwlan` that completes the monitor vdev UP, or a chip that
exposes raw injection some other way. Neither is in our control, and neither is offered by owly.

**Note on owly's value regardless:** its `docs/SPEC.md`, `owly-awdl` and `owly-airdrop` crates are a
clean, readable statement of the AWDL/AirDrop protocol and a good cross-check for Mosey behaviour (owly
uses TCP **8771** on `awdl0`, matching the port recorded in `HANDOFF.md`). If the kernel side ever
works, they are the best reference implementation to validate frames against.

---

## 7. Ordered implementation plan

Sequenced so that every step either produces a usable result or kills the project cheaply.

**Phase A — falsify before building (≈1 day).** On the phone, read-only:
1. Create an NDI (`type nan`/NDI) interface; `dmesg | grep -iE "vdev up|ndi|nan|monitor"`. Question:
   does *any* non-STA vdev reach UP on this firmware?
2. `dumpsys wifiaware`; `iw phy | grep -iE "nan|ndi"`; `grep -i enable_nan_support
   /vendor/etc/wifi/WCNSS_qcom_cfg.ini`.
3. Re-run the monitor probe with a **long** window (> `SME_CMD_VDEV_START_BSS_TIMEOUT`) and capture
   `dmesg` for `monitor mode vdev up timed out` — confirms §4 directly rather than by inference.

*Kill criterion:* no non-STA vdev ever reaches UP → stop; inbound is firmware-blocked. Document and
keep the working outbound module.

**Phase B — build bring-up (≈1 week).** Reproduce the stock module from this tree first (control):
`qca_cld3_qca6490` against `kalama_GKI.config` + `lego.config`, `UTS_RELEASE` set to
`5.15.197-android13-8-34343818-abS911U1UEU8GZIF`, `Module.symvers` regenerated from *this* build's own
modules. Verify the rebuilt `.ko` boots and Wi-Fi connects before any AWDL code. Apply `0003` with the
feature **off** and re-verify the ABI is unchanged (OPAirDrop did exactly this: "587 imports / 588
versions / 0 exports, all CRCs equal").

**Phase C — MVP-1, radio proof.** In order, testing after each:
1. enums + Kconfig/Kbuild (`0003`, minus the `.bzl` hunks);
2. `mlme_get_vdev_types` PAS→NDI case + `passthru_fwtype=7`;
3. NDI CREATE → self-peer MAP → START → host-only UP (`passthru_ndi_no_up=1`); **first checkpoint:
   `dmesg` shows the NDI vdev up**;
4. HDD PAS netdev + `.ndo_start_xmit = hdd_hard_start_xmit_passthru` → **WMI RAW TX**, broadcast
   QoS DATA on ch 6; verify with a Mac capture (**second checkpoint: a frame on the air**);
5. aux monitor RX; **third checkpoint: receive a frame from an Apple device**;
6. channel pin 5745/149, Apple LLC/SNAP filter, then repeat with discovery frames;
7. run a TCP probe over the link — the Stage-23 equivalent.

**Phase D — MVP-2, Mosey end to end.** Port `0005` (pld/cnss2 provider binding) + `wonder/`
(6.6→5.15) + `0004` config; point Mosey at fixed channels `[149]`; verify `IMoseyService` registration
and that the Mac lists the phone.

**Phase E — optional performance.** `passthru_awdl_rx_mac_filter` (biggest RX win per Stage 36), then
target peer + RAW decap, then ADDBA + native REO, then A-MSDU/VHT. Each is independently valuable and
independently abortable.

---

## 8. Risks

| # | Risk | Likelihood | Impact | Mitigation / falsifier |
|---|---|---|---|---|
| R1 | **qca6490 firmware never completes monitor vdev UP** | **high** (Phase 0 + owly) | fatal — no RX | Phase A step 1/3; it is the project gate |
| R2 | Firmware rejects **NDI CREATE** or NDI+STA concurrency | medium | fatal for MVP-1 | Phase A step 1 |
| R3 | Firmware rejects **RAW TX with `frame_type=DATA`** (mgmt-only raw) | medium | no data frames; discovery might still work | Phase C step 4 with a broadcast frame first, as OPAirDrop did |
| R4 | WMI TLV drift between their `fw-api` and ours (120 MB tree) | **high** if structs copied | silent corruption / asserts | never copy WMI structs; recompile against this `fw-api`; bisect with `passthru_dry_run=1` |
| R5 | 6.6 → 5.15 API deltas in `wonder/` (mac80211/cfg80211/netdev) | high | days of reconciliation | build `wonder.ko` standalone early; reuse the repo's existing `build/build-wonder.sh` flow |
| R6 | Module ABI/CRC mismatch vs the phone's kernel (`MODVERSIONS`) | certain if not regenerated | `insmod` refused or panic | regenerate `Module.symvers.base`/`extra.symvers` from **this** build (per `AGENTS.md`); `tweaks.sh airdrop-check` |
| R7 | Policy-manager concurrency table is wrong for qca6490 (≠ copied rows) | medium | failed concurrency, Wi-Fi drop | regenerate via the donor's generator; test STA+NDI on 149 explicitly |
| R8 | CFI/KCFI mismatch across the cnss2 boundary | medium | **kernel panic / reboot** | `build/cc16wrap.sh` + `cfi_strict.log`; keep USB + DFRoot recovery |
| R9 | Wi-Fi drops during AirDrop | **certain** | expected, not a bug | already true on S24; document for the user |
| R10 | Effort overruns before any result | medium | wasted work | hard-gate at Phase A and at each Phase C checkpoint |

**Rollback** — unchanged from `AGENTS.md`: never write a partition; modules load at runtime; a reboot
restores stock; keep the working `mosey_airdrop` outbound module untouched on a separate branch.

---

## 9. What is definitively blocked

1. **Standard nl80211 monitor on the stock qca6490 driver.** Monitor vdev never reaches UP
   (Phase 0, measured: 0 RX, `EBUSY`, no `monitor mode vdev up completed`). Confirmed in source as a
   firmware-event wait (`wlan_hdd_main.c:9027-9046`), and corroborated on the same PCI ID by owly.
2. **Therefore approach 1 (monitor-bridge `wonder`)** — as specified in the plan — cannot work on the
   stock driver. It has no RX and no TX to bridge. It stays blocked until (1) is fixed by kernel work.
3. **`WMI_VDEV_TYPE_WIFI_PASSTHRU` (type 9) on this tree.** The enum doesn't exist (`fw-api` stops at
   `MESH_POINT 0x8`), and the donor proved type 9 *asserts* stock firmware. Adding it is the wrong
   move; NDI `0x7` is the supported identity.
4. **The userspace route (owly / OPAirDrop-on-Android) as a workaround.** Both consume the same
   monitor/passthru primitive; neither offers an independent path on `qcacld`.
5. **Any inbound AirDrop without rebuilding `qca_cld3_qca6490.ko`.** There is no configuration,
   flag, or app-only change that produces a usable raw 802.11 path on this phone.

**Not blocked, and worth keeping:** outbound (S23 → Mac/iPhone) via the Mosey-only module, which is
verified working and independent of all of the above.

---

## 10. Citations

**OPAirDrop** (`github.com/Weverses/OPAirDrop`, cloned to scratchpad `opairdrop/`):
`docs/SM8750-AWDL.md` §1–§10 (host/firmware identity split, `passthru_fwtype=7`, WMI RAW TX `DATA`,
aux monitor, RX MAC filter, target peer/RAW decap, ADDBA/REO, ch 149 policy, A-MSDU, stage table);
`docs/PORTING.md` §1–§9 (device-info collection, backend selection matrix, RAW TX/RX checklists,
common-debug table); `docs/TECHNICAL.md` §6–§7 (driver modules, coexistence);
`kernel/patches/0001-0007` (file lists, hunk counts, `0003` body quoted); `kernel/driver/*`,
`kernel/wonder/*`, `kernel/provider/*`; module params enumerated from `kernel/driver` (45 `module_param`)
and `module/bin/*.sh` (43 `passthru_*` knobs).

**This phone / repo:** `docs/inbound/RESEARCH-LOG.md` (Phase 0 monitor measurements);
`docs/mosey-only.md` (inbound analysis, `0x1A11`, `find_wiphy`); `AGENTS.md` (kernel build flow,
`airdrop-check`, CRC rules); `~/.commandcode/plans/inbound-airdrop-s23.md` (approaches 1/2/5);
`s23-work/HANDOFF.md` §11 E, §12.

**Samsung source** (`s23-work/src/s23`, SHA-256 `fb9abae2…a167`): file/line references in
§3–§4 are from `vendor/qcom/opensource/wlan/{fw-api,qca-wifi-host-cmn,qcacld-3.0,platform}` and
`kernel_platform/msm-kernel`. Search results are reproducible with:

```sh
cd s23-work/src/s23/vendor/qcom/opensource/wlan
grep -rl QDF_PASSTHRU_MODE .                          # 0 files
grep -rn WMI_VDEV_TYPE_NDI fw-api/fw/wmi_unified.h    # :14995  0x7
sed -n '1285,1330p' qcacld-3.0/components/mlme/core/src/wlan_mlme_vdev_mgr_interface.c
sed -n '8984,9048p' qcacld-3.0/core/hdd/src/wlan_hdd_main.c    # EBUSY guard + event wait
grep -n "wma_mon_mlme_vdev_up_send" qcacld-3.0/core/wma/src/wma_utils.c   # :4748
```

**owly** (`github.com/t4t5/owly`, README fetched 2026-11-24): supported-hardware table row
`Qualcomm WCN6855 (QCNFA765) / ath11k_pci / ❌ Can't create the monitor interface both modes need /
17cb:1103` (issue #45); "How it works" and "Modes" sections (`Air`/`Backend` traits, shared/exclusive/
active-monitor modes, TCP 8771 on `awdl0`).

## Addendum — 2026-11-24 02:00: the firmware NDI test is now GO

The map’s “first cheap phone test” (does the firmware complete any non-STA vdev UP?) has been run,
safely through the framework rather than raw nl80211. It is **GO**:

* The stock ini omits `gEnableNanSupport`, so NAN was disabled and Wi-Fi Aware attach failed.
* Bind-mounting an ini with `gEnableNanSupport=1` + `genable_nan_datapath=1` and reloading
  `qca_cld3_qca6490.ko` gives: `NAN_ENABLE status=0`, **NDI interface successfully created**,
  `NAN_START_CLUSTER`, and committed schedules at **2437 and 5745 MHz**; Wi-Fi stays connected.
* Monitor remains blocked (`policy_mgr_check_num_of_sta_sessions: … 4 sta interfaces`), so the aux
  monitor RX piece also needs the driver patch.

Consequence: MVP-1 (NDI lifecycle + PAS→NDI firmware type + RAW TX + aux RX) is worth building on this
firmware. The NAN gate belongs in the eventual module (bind the ini and reload the driver once).

## Addendum — 2026-11-24 01:45: the S24 tree is the Wondertap donor, and it targets qca6490

`src/s24` (SM-S928BXXU6EZIF, Android 17, 670,678,439 B, SHA-256 `1a9f026e…c6c7`) contains the full
Samsung Wondertap layer (`wlan_hdd_wondertap.c`, 2,235 lines), `qca-wifi-host-cmn/qdf/.../qdf_wondertap.h`
and the `wonder/` driver, plus `qcacld-3.0/configs/qca6490_defconfig` and other qca6490 profiles. So
there are two independent build routes: OPAirDrop's PAS→NDI patch on S911B (track B), or Samsung's
native Wondertap from S24 built as qca6490 (track G). The latter risks the firmware refusing PAS vdev
type 9 (OPAirDrop saw that on SM8750); the former avoids type 9 by mapping to NDI 7.

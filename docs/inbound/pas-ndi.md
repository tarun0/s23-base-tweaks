# Track B — qcacld PAS/NDI on the S23 base (qca6490)

Branch `inbound/pas-ndi`. Goal: a `qca6490` driver built from Samsung's **SM-S911B Android 17** source
that can do AWDL the OPAirDrop way (host PAS object mapped to firmware NDI type 7, WMI RAW TX, monitor
aux RX), **or** a precise statement of which piece is missing.

Nothing in this track was loaded on the phone. No module was insmod'ed. No partition was touched.

---

## 0. Verdict in one paragraph

The S911B Android-17 opensource drop ships the **complete modern qcacld-3.0** (`components/mlme`,
`components/nan`, `os_if/nan`, `core/wma`, `core/hdd`, `core/mac/.../lim`) **including every firmware
primitive OPAirDrop relies on** — NDI vdev type 7, `WMI_MGMT_TX_SEND_CMDID` with a `frame_type:1 /*Data*/`
bit, `WMI_VDEV_ADD_MAC_ADDR_TO_RX_FILTER_CMDID`, `WMI_PEER_TYPE_NAN_DATA`, ADDBA (`cdp_addba_*`),
`wmi_vdev_param_rx_decap_type`/`htt_cmn_pkt_type_raw`, monitor aux-RX plumbing and
`wma_mon_mlme_vdev_up_send()` — but it does **not** contain the PAS/wondertap layer
(`QDF_PASSTHRU_MODE`, the PAS ops table/netdev, `WMI_VDEV_TYPE_WIFI_PASSTHRU` = type 9,
`wlan_hdd_wondertap.c`). That layer is **OPAirDrop's own new host code**, not a Samsung/upstream
artifact: their repo carries 44 patched/added driver files. So the missing piece is *code we must port*,
not a firmware flag — and OPAirDrop proves that exact port works on Qualcomm firmware that also lacks
PAS type 9 (they hit a firmware assert on type 9 and used NDI 7 instead). **The blocker is therefore
engineering volume (≈44 file port + phone test cycle), not a hardware/firmware impossibility** — with
one caveat that only the phone can settle: whether the qca6490 firmware (WLAN.HSP/HSP.1.0 class) accepts
NDI create + RAW `frame_type=DATA` + monitor alongside a live STA vdev.

A stock `qca_cld3_qca6490.ko` rebuild from the S911B source is the control that proves the toolchain,
config and symbol-CRC pipeline are right; see §3.

---

## 1. Downloads and sources (shared, in `s23-work/src`)

| File | Bytes | SHA-256 |
|---|---|---|
| `SM-S911B_17_Opensource.zip` | 672,580,936 | `fb9abae2abe4779d5043145a5c996c4ca342a54ed2679fb45d2e741321c9a167` |
| `clang-r450784e.tar.gz` (AOSP prebuilt, linux-x86_64) | 581,241,387 | `4d4c610354fde0dfab022e85f9a61b60f51687437135ce9396d8abdec6f15140` |

* Samsung page row: `uploadId=14350`, version `S911BXXUAGZIF`, `SM-S911B_17_Opensource.zip`, 641.42 MB
  (`https://opensource.samsung.com/uploadSearch?searchValue=S911B`).
* Cloudflare-gated: **the download only works from the browser**, and only after the two-step popup —
  `Source` → the file-list checkbox → **`#btnAgree` (Agree)** → `#btnDownAllSelectedFiles`
  (POST `/downSrcCode` with `_csrf`, `uploadId`, `attachIds`). Clicking the download button *without*
  the Agree step just redirects to `/main`. Chrome saves to `~/Downloads`.

ZIP contents (extracted to `src/unpacked/`): `Kernel.tar.gz` (641,074,706 B), `Platform.tar.gz`
(42,325,282 B), `README_Kernel.txt`, `README_Platform.txt`. `Kernel.tar.gz` unpacks to
`kernel_platform/` + `vendor/` + `build_kernel_GKI.sh` ⇒ extracted into docker volume **`s23kvol`
at `/work/s23`** (3.4 GB).

The interesting tree is there and complete:

```
/work/s23/vendor/qcom/opensource/wlan/
    qcacld-3.0/          (cmn -> ../qca-wifi-host-cmn)
    qca-wifi-host-cmn/
    fw-api/
    platform/            (cnss2, cnss_utils, cnss_prealloc, inc/)
    utils/
```

i.e. **the S911B source does contain the same qcacld tree** the S24 payload was built from — the
AGENTS.md premise holds.

`SM-S928B_17_Opensource.zip` (uploadId **14340**, 639.61 MB) is downloaded for the `wonder` donor; see
§6. Keep/clean it in the same `src/` dir; it is not needed for the qca6490 build itself.

## 2. Toolchain

| Step | Command |
|---|---|
| clang | `curl -o clang-r450784e.tar.gz 'https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/android-13.0.0_r0.100/clang-r450784e.tar.gz'` (the `refs/tags/…` and `main` forms 400/404; the bare tag works) |
| extract | `tar xzf clang-r450784e.tar.gz -C out/clang` → `out/clang/bin/clang` = *Android (8508608, based on r450784e) clang 14.0.7* |
| image | `DOCKER_DEFAULT_PLATFORM`/`--platform` is **ignored by this docker 29 without buildx**, so `docker build --platform linux/amd64` silently yields an **arm64** image. Build the amd64 image by hand: `docker run -d --platform linux/amd64 debian:bookworm-slim sleep infinity` → `docker exec … apt-get install -y make bc bison flex libssl-dev libelf-dev python3 cpio kmod rsync xz-utils git file ca-certificates perl gcc g++ libc6-dev dwarves` → `docker commit` → **`s23kbuild-amd64`** |
| proof | `docker run --rm --platform linux/amd64 -v out/clang:/clang:ro s23kbuild-amd64 /clang/bin/clang --version` → prints `14.0.7 … target x86_64-unknown-linux-gnu` (Rosetta). ✔ |

Because the container is genuinely `linux/amd64`, the x86_64 `clang-r450784e` runs natively there;
the host is arm64 and cannot run it (`cannot execute binary file`).

## 3. Kernel prep + control build

`build/prep-vendor-tree-s911.sh` (new, mirrors `prep-vendor-tree.sh`) merges, inside the container:

```
gki_defconfig + vendor/kalama_GKI.config + lego.config + vendor/kalama_sec_defconfig
```

then `olddefconfig`, disables `TRIM_UNUSED_KSYMS`, runs `modules_prepare`, and forces
`UTS_RELEASE "5.15.197-android13-8-34343818-abS911U1UEU8GZIF"` (the phone's own `uname -r`).
Resulting config confirms `CONFIG_MODVERSIONS=y`, `CONFIG_CFI_CLANG=y`, `CONFIG_MODULE_SIG=y`
(**not** `_FORCE`), `CONFIG_CFI_CLANG_SHADOW=y` — i.e. the module must carry matching vermagic **and**
matching symbol CRCs **and** CFI type hashes. This is why the exact `r450784e` clang matters: CFI
type-hash values are compiler-derived.

`build/build-qca6490.sh` (new, mirrors `build-kiwi.sh`) builds the phone's own driver:

```
SRC=/work/s23/vendor/qcom/opensource/wlan   K=/work/s23/kernel_platform/msm-kernel
B=/work/b23   O=/work/out23v
make -C $K O=$O ARCH=arm64 LLVM=1 LLVM_IAS=1 HOSTCC=gcc HOSTCXX=g++ M=$B/qcacld-3.0 -j… modules \
  WLAN_ROOT=$B/qcacld-3.0 MODNAME=qca6490 CHIP_NAME=qca6490 WLAN_CTRL_NAME=wlan \
  CONFIG_QCA_CLD_WLAN_PROFILE=qca6490 CONFIG_QCA_CLD_WLAN=m CONFIG_QCA_WIFI_ISOC=0 \
  CONFIG_QCA_WIFI_2_0=1 QCA_WIFI_FTM_NL80211=y \
  CONFIG_CNSS2=m CONFIG_CNSS2_MODULE=y CONFIG_CNSS_OUT_OF_TREE=y \
  WLAN_PLATFORM_INC=$SRC/platform/inc \
  DATA_IPA_INC=/work/s23/vendor/qcom/opensource/dataipa/drivers/platform/msm/include \
  KBUILD_EXTRA_SYMBOLS=/work/symvers/s911/extra.symvers \
  KCFLAGS="-D__ANDROID_COMMON_KERNEL__ -Wno-error=declaration-after-statement"
```

Two non-obvious requirements, both found by building:

1. **`CONFIG_CNSS2=m` is mandatory.** `configs/default_defconfig` only defaults `CONFIG_ROME_IF = pci`
   inside `ifeq (y,$(findstring y,$(CONFIG_CNSS) $(CONFIG_CNSS_MODULE) $(CONFIG_CNSS2) $(CONFIG_CNSS2_MODULE)))`.
   Without it `CONFIG_HIF_PCI` stays unset, `HIF_INC` never gains `hif/src/dispatcher` +
   `hif/src/ce`, and the first 49 objects die on `multibus.h`, `ce_api.h`, `ce_main.h`.
2. **`CONFIG_CNSS_OUT_OF_TREE=y` is mandatory** — `Kbuild:3437 ccflags-$(CONFIG_CNSS_OUT_OF_TREE) +=
   -I$(WLAN_PLATFORM_INC)` is the only thing that puts `platform/inc` (hence `net/cnss2.h`) on the
   include path for an out-of-tree build.

Symbol CRCs: `tools/symvers.py` over **the phone's own modules** (pulled this session from
`/vendor_dlkm/lib/modules` + `/system_dlkm/lib/modules` as root:
`adb exec-out su -c 'tar -cf - -C /vendor_dlkm/lib/modules .'`; plain `adb pull` fails with
`Permission denied`). 366 modules → **4,216 symbols** in `out/Module.symvers.stock`, installed to the
volume as `/work/symvers/s911/extra.symvers`. `cfg80211`/`ieee80211` are built **into** vmlinux on
this phone (they are not shipped as modules), so for those the CRCs come from the stock
`qca_cld3_qca6490.ko`'s own `__versions` section — which `symvers.py` also ingests (517 imports); the
two sources agree (`grep -c '\tcfg80211'` = 100 symbols).

Stock module's own identity for reference:

```
vermagic=5.15.197-android13-8-34343818-abS911U1UEU8GZIF SMP preempt mod_unload modversions aarch64
name=qca6490
```

→ the file on the phone is `qca_cld3_qca6490.ko` but the **module name is `qca6490`**, so
`MODNAME=qca6490` is correct and the `qca_cld3_` prefix is only Android.bp naming.

### 3.1 Result — **the control build works**

```
make exit=0        error lines: 0        undefined symbols: 0
/out/qca6490.ko    24,429,576 bytes    sha256 4997985cccd3916cbc3d819b1891349a0feb23ca39599b7ede858e21cc47d8c4
vermagic=5.15.197-android13-8-34343818-abS911U1UEU8GZIF SMP preempt mod_unload modversions aarch64
name=qca6490
```

CRC check of that artefact against **the phone's own module set** (`tools/kocompat.py`, 366 modules,
5,556 CRCs harvested, 0 conflicts):

```
qca6490.ko: 493 imports, 0 CRC mismatches, 0 not seen in target
```

i.e. the whole pipeline — Samsung tree + Samsung config + exact `r450784e` clang + phone-derived
CRCs — reproduces the phone's driver ABI exactly. (The candidate imports 493 symbols where the stock
module imports 517; the delta is config-surface, not ABI.) Full log: `out/b6490-control2.log`,
verdict: `out/kocompat-control.txt`.

Wall clock: ~9 min for a from-scratch qcacld build on 10 vCPUs (x86_64 clang under Rosetta), plus
~2.5 min for `modules_prepare`.


## 4. Task 4 — present / absent vs OPAirDrop

Reference: OPAirDrop `docs/SM8750-AWDL.md` (saved verbatim at
`docs/inbound/evidence/OPAirDrop-SM8750-AWDL.md`). Paths below are relative to
`/work/s23/vendor/qcom/opensource/wlan/` unless stated.

| OPAirDrop dependency | Purpose in AWDL | S911B source | Evidence |
|---|---|---|---|
| `QDF_PASSTHRU_MODE` | the host-side object Mosey/wonder talks to | **ABSENT** | `qdf/inc/qdf_types.h:693` enum has `QDF_NDI_MODE`, `QDF_NAN_DISC_MODE`, no passthru; `grep -ril passthru wlan/` finds *nothing* under qcacld/qca-wifi-host-cmn |
| `WMI_VDEV_TYPE_WIFI_PASSTHRU` = 9 | firmware identity of the wondertap vdev | **ABSENT** | `fw-api/fw/wmi_unified.h:14981-14999`: AP 1, STA 2, IBSS 3, MONITOR 4, NAN 5, OCB 6, **NDI 7**, MESH 8 — end of list |
| `mlme_get_vdev_types()` | picks the firmware type from the host opmode — the hook `passthru_fwtype=7` overrides | **PRESENT** | `qcacld-3.0/components/mlme/core/src/wlan_mlme_vdev_mgr_interface.c:1285`; already maps `QDF_NDI_MODE → WLAN_VDEV_MLME_TYPE_NDI`, `QDF_NAN_DISC_MODE → …NAN`, called at `:1413` |
| `mgmt_txrx` / WMI RAW TX | send probe/action **and AWDL QoS DATA** frames | **PRESENT** | `qcacld-3.0/core/wma/src/wma_main.c:2331-2335` (`tx_ops->mgmt_txrx_tx_ops.mgmt_tx_send = wma_mgmt_unified_cmd_send`); `core/wma/src/wma_mgmt.c:2836-2846` (desc/nbuf/completion); `fw-api/fw/wmi_unified.h:7066` `/* Data:1 Mgmt:0 */ frame_type: 1` inside `wmi_mgmt_tx_send_cmd_fixed_param` (vdev_id, desc_id, chanfreq, bw_mask:7, preamble_type:5, retry bits) — exactly the DATA RAW TX OPAirDrop uses |
| monitor vdev up (`type 4`) for initial RX | receive AWDL frames before native RX exists | **PRESENT** | `core/hdd/src/wlan_hdd_cfg80211.c:25060, 25113, 25115, 25117` (`monitor mode vdev up in progress/forcefully set/timed out`); `core/hdd/src/wlan_hdd_sysfs_monitor_mode_channel.c` (`monitor_mode_channel` DEVICE_ATTR 0220 — the sysfs node the phone exposes); `wma_utils.c:4748 wma_mon_mlme_vdev_up_send()`; `components/mlme/core/src/wlan_mlme_vdev_mgr_interface.c:1572 mon_mlme_vdev_up_send()` |
| `WMI_VDEV_ADD_MAC_ADDR_TO_RX_FILTER_CMDID` | put the current AWDL MAC into the RX matcher | **PRESENT** | `fw-api/fw/wmi_unified.h:577` (cmd) + `:1767` (`…_STATUS_EVENTID`); `qca-wifi-host-cmn/wmi/src/wmi_unified_tlv.c:19916`; API `wmi_unified_api.h:919`, `wmi_unified_api.c:343`; HDD-side caller `qcacld-3.0/components/target_if/p2p/src/target_if_p2p.c:456`; response `wmi_unified_p2p_tlv.c:215` |
| peer types | `WMI_PEER_TYPE_NAN_DATA` peer for the Apple peer, DEFAULT self-peer | **PRESENT** | `fw-api/fw/wmi_unified.h:18520-18527`: DEFAULT 0, BSS 1, TDLS 2, OCB 3, **NAN_DATA 4**, TRANS_BSS 5, PASN 6, BRIDGE 7 |
| ADDBA + native REO | aggregation and native RX throughput | **PRESENT** | `qca-wifi-host-cmn/dp/inc/cdp_txrx_cmn.h:1395-1444` (`cdp_addba_resp_tx_completion`, `cdp_addba_requestprocess`, `cdp_addba_responsesetup`); used at `qcacld-3.0/core/mac/src/pe/lim/lim_process_action_frame.c:1623,1642`; WMA side `core/wma/src/wma_main.c`, `wma_features.c` |
| `rx_decap_type = htt_cmn_pkt_type_raw` | make the target peer deliver RAW 802.11 | **PRESENT** | `qca-wifi-host-cmn/umac/mlme/vdev_mgr/dispatcher/src/wlan_vdev_mgr_tgt_if_tx_api.c:595 tgt_vdev_mgr_set_tx_rx_decap_type()`; `wlan_lmac_if_def.h:486 vdev_set_tx_rx_decap_type` |
| NDI interface / NAN datapath | create/up/down the NDI netdev | **PRESENT** | `core/hdd/src/wlan_hdd_nan_datapath.c` (`hdd_ndi_open:702`, `hdd_ndi_delete:879`, create/delete rsp handlers `:920,1016`); `os_if/nan/src/os_if_nan.c`; `components/nan/`; `configs/default_defconfig:515 CONFIG_QCACLD_FEATURE_NAN := y` (the `:= n` overrides at 1553/1572 are inside `CONFIG_ARCH_SDXBAAGHA`/`SDXPINN` blocks, not kalama) |
| STA + NAN concurrency | keep the phone associated while AWDL runs | **PRESENT (config)** | `configs/default_defconfig:1606 CONFIG_WLAN_FEATURE_NO_STA_NAN_CONCURRENCY := n`, `:1608 CONFIG_WLAN_FEATURE_NO_SAP_NAN_CONCURRENCY := y` |
| Samsung/Google `wlan_hdd_wondertap.c` (`qca_s23_wonder_priv`) | the S24 payload's wonder attachment point | **ABSENT** | `grep -rl "wondertap\|wonder_priv"` over the whole wlan tree → nothing |
| PAS ops table/netdev, `wlan_hdd_opairshare_*`, `wma_opairshare_*` | OPAirDrop's own new layer | **ABSENT (by design)** | not upstream code; OPAirDrop ships it: `kernel/driver/` has 44 files incl. `wma_opairshare_pas_mgmt.h`, `wlan_hdd_opairshare_aux_rx.h`, `wma_opairshare_awdl_rx_mac_filter.h`, `wma_opairshare_awdl_target.h`, `wma_opairshare_awdl_ba.h`, `wma_opairshare_native_rx_work.h`, `wlan_hdd_wondertap.c` + full modified `wma_dev_if.c` (211 KB), `target_if_vdev_mgr_rx_ops.c` (39 KB), `target_if_p2p.c` (17 KB), `wma_mgmt.c` (135 KB), `wlan_hdd_tx_rx.c`, `dp_rx.c`, … |

**Net:** everything the *firmware* must accept is already reachable from this source; the missing
piece is the **host PAS object + bridge** that OPAirDrop wrote (their §2 "host keeps PAS, firmware
creates NDI": the PAS object is *theirs*, the NDI mapping is the `passthru_fwtype=7` knob inside
`mlme_get_vdev_types()`, which exists here and is where a port would hook in).

## 5. Candidate A — PAS plumbing in the S911B driver (`out/qca6490-pas.ko`)

`src/pas-ndi-patch/apply.py` ports OPAirDrop's *stage 2a* patch set (their
`0003-stage2a-qdf-enums-policy-buildchain.patch`, 191 lines) onto the S911B qcacld, plus the one thing
they do through a runtime knob — `passthru_fwtype`:

| File | Change |
|---|---|
| `fw-api/fw/wmi_unified.h` | `#define WMI_VDEV_TYPE_WIFI_PASSTHRU 0x9` |
| `qca-wifi-host-cmn/dp/inc/cdp_txrx_cmn_struct.h` | `wlan_op_mode_passthru` (+ doc) |
| `qca-wifi-host-cmn/qdf/inc/qdf_types.h` | `QDF_PASSTHRU_MODE` (+ doc) |
| `qca-wifi-host-cmn/qdf/src/qdf_types.c` | `qdf_opmode_str()` → `"PASSTHRU"` |
| `qcacld-3.0/Kconfig` | `DRIVER_PASSTHRU_MODE` (default n), `WONDER_SUPPORT` |
| `qcacld-3.0/Kbuild` | `-DDRIVER_PASSTHRU_MODE`, `-DCONFIG_WONDER_SUPPORT` |
| `.../policy_mgr/inc/wlan_policy_mgr_public_struct.h` | `PM_PASSTHRU_MODE`, `PM_PASSTHRU_24_1x1_2x2`, `PM_PASSTHRU_5_1x1_2x2` |
| `.../mlme/core/src/wlan_mlme_vdev_mgr_interface.c` | **the knob**: `int passthru_fwtype = 7; module_param_named(…)`, and `case QDF_PASSTHRU_MODE: *type = (uint8_t)g_passthru_fwtype;` |

Two deliberate deviations from a literal port, both learned the hard way:

* the module parameter is **`int`, not `byte`** — `param_ops_byte` is not imported by any of the
  phone's 366 modules, so modpost cannot resolve its CRC and `insmod` would refuse it;
  `param_ops_int` is present (`0x65cafe5c`) and resolves.
* the parameter and the switch case are **not** placed inside the `#ifdef WLAN_FEATURE_11BE_MLO`
  include block (that feature is off for this 6E profile, so the text would silently compile out).

Result (`PAS=1 build/build-qca6490.sh`, log `out/b6490-pas.log`):

```
make exit=0   error lines: 0   undefined symbols: 0
qca6490-pas.ko  24,442,768 B  sha256 63c767db017f2d0e42056e7a71a498571b5484e3a75eab967d8f3a2d0c98e36a
vermagic=5.15.197-android13-8-34343818-abS911U1UEU8GZIF SMP preempt mod_unload modversions aarch64
name=qca6490
parmtype=passthru_fwtype:int
parm=passthru_fwtype:firmware vdev type for QDF_PASSTHRU_MODE: 7=NDI (default), 9=passthru
```

**ABI check, the same test OPAirDrop applied to their stage 2a**: the PAS build's import list is
*byte-identical* to the control build's — 493 symbols, same CRCs (`diff out/qca6490.ko.imports
out/qca6490-pas.ko.imports` → empty), and `tools/kocompat.py` reports 0 mismatches / 0 unseen against
the phone's modules. So the enum additions and the knob change nothing the phone's ABI can see; the
difference is 12,192 bytes of new code plus the param.

What candidate A is **not**: it does not create a PAS netdev, has no wondertap ops table, does not
send RAW frames itself. It is the *mapping layer* (`host PAS opmode → firmware vdev type 7`) with
nothing above it. On its own, loading it changes nothing on the phone: `QDF_PASSTHRU_MODE` is only
reachable when some code asks for a PAS vdev, and no such code exists in this tree.

## 5a. Candidate B — Samsung's own PAS driver, built for qca6490 (`out/qca6490-s24pas.ko`)

The S24 drop changes the picture: **`SM-S928B_17_Opensource.zip` contains the complete PAS/wondertap
implementation, and it contains `qca6490` build profiles.**

```
/work/s24/vendor/qcom/opensource/wlan/
    wonder/                                   ← Google's virtual soft-MAC (the thing Mosey talks to)
    qcacld-3.0/core/hdd/src/wlan_hdd_wondertap.c       (63,907 B)
    qcacld-3.0/components/mlme/…/wlan_mlme_vdev_mgr_interface.c:1659
        case QDF_PASSTHRU_MODE: *type = WLAN_VDEV_MLME_TYPE_PASSTHRU;
    qcacld-3.0/components/configs/qca6490_defconfig    (plus anorak/autogvm/sa510m _qca6490_ variants)
    qcacld-3.0/Kbuild:594  ifeq ($(CONFIG_DRIVER_PASSTHRU_MODE), y)  HDD_OBJS += wlan_hdd_wondertap.o
```

So Samsung ships the PAS host layer **for this chip**, gated behind `CONFIG_DRIVER_PASSTHRU_MODE`,
and the repo's existing trick — build the S24 driver against the S23 kernel (what `build-kiwi.sh`
does for `kiwi_v2`) — applies unchanged. `build/build-qca6490-s24.sh` does exactly that:
`SRC=/work/s24/.../wlan`, `CONFIG_QCA_CLD_WLAN_PROFILE=qca6490`, `MODNAME=qca6490`,
`CONFIG_DRIVER_PASSTHRU_MODE=y CONFIG_WONDER_SUPPORT=y`, the repo's `src/qcacld-patch/apply.sh`
(S23 `cnss2` compat + `EXPORT_SYMBOL(qca_s23_wonder_priv)`), plus `src/pas-ndi-patch/s24_fwtype.py`
which turns the hard-coded `WLAN_VDEV_MLME_TYPE_PASSTHRU` (9) into the same `passthru_fwtype`
parameter, defaulting to **7 (NDI)**.

### 5a.1 Build outcome (after the 5.15 kernel-API work)

The first cut of this build compiled (`errors=0`) but left **8 undefined kernel symbols** in modpost
(`__page_frag_cache_drain`, `stack_trace_print`, `stack_trace_save_tsk`, `page_frag_alloc_align`,
`page_frag_free`, `dev_open`, `regulatory_set_wiphy_regd_sync`, `cfg80211_tid_to_link_map_change`).
They are resolved now; the full reasoning, 5.15 source references, the exact replacement per symbol
and the CRC tables live in **`docs/inbound/kernel-compat.md`**. Summary:

```
make exit=0  errors=0  undefined=0
/out/qca6490-s24pas-kapi.ko   30,973,768 B
sha256 c22efc4a6eba37af59dbbe2486801021f4577cf99cd3fef032e4db2f63100879
vermagic=5.15.197-android13-8-34343818-abS911U1UEU8GZIF SMP preempt mod_unload modversions aarch64
name=qca6490   parm(passthru_fwtype)=7 (NDI)
kocompat: 504 imports, 0 CRC mismatches, 0 not seen in target
```

Two build knobs changed with it:

* the S24 host code only compiles with 11be/MLO **on** (`policy_mgr_*_ml_*` and
  `lim_update_passthru_config` are `#ifdef WLAN_FEATURE_11BE_MLO`), so the build passes
  `CONFIG_WLAN_FEATURE_11BE=y CONFIG_WLAN_FEATURE_11BE_MLO=y CONFIG_WLAN_UMAC_MLO_MAX_DEV=3` as a
  build-only shim (`MLO_CFG`); the one 802.11be cfg80211 hook stays a runtime stub.
* `tools/symvers.py` now also harvests module **exports** (`--exports/--exports-only`), which is
  where the cfg80211/mac80211 APIs come from (see `tools/inbound/symvers-refresh.sh`). Without that
  half of the phone's ABI, `regulatory_set_wiphy_regd_sync` had no CRC and `wonder.ko` could not link.

Build tree note: the build now works in **`/work/b24k`**, a fresh copy of `/work/s24/...`, because
`src/qcacld-patch/apply.sh` used to hard-code `/work/b24` and a second agent patching the same
host-code tree could edit it underneath the build. `apply.sh` takes the root as `$1` now.

## 6. Firmware risk assessment (qca6490 vs the SM8750 OPAirDrop used)

| Risk | Assessment |
|---|---|
| **Type 9 (PAS) assert** | OPAirDrop's own finding: type 9 *asserts the stock SM8750 firmware*. Our source has no type 9 at all, so we would never send it — we follow them to NDI 7. Risk removed by design. |
| **NDI create accepted** | OPAirDrop got CREATE + self-peer MAP + START + host-only UP on SM8750 (`WLAN.GNG.1.0`). qca6490 here is `WLAN.HSP.1.1`-class firmware; NDI is a shipped NAN feature on WCN6855 (the phone already exposes `wifi-aware0` and Samsung's `enable_nan_support`), so NDI itself is low risk. **Unverified: NDI while STA is associated on ch 149.** |
| **RAW DATA TX (`frame_type=1`)** | Mechanism is in the WMI TLV header of *this* fw-api, and the field is `frame_type:1` in `wmi_mgmt_tx_send_cmd_fixed_param` — the same struct the phone's firmware parses today for mgmt TX. Medium risk: the FW may police `desc_id`/vdev-type combinations for DATA. |
| **Monitor + STA concurrency** | Already observed **partially broken on this phone**: monitor vdev never reaches "up" and `setchan 5745` returns `EBUSY` (`docs/inbound/RESEARCH-LOG.md` §2026-11-24). OPAirDrop does not need the monitor vdev to be *nl80211*-up — they let the PAS/NDI session drive the channel and use the monitor only as an RX tap — but this phone's monitor vdev not completing its up handshake is a real signal that the "monitor-only" shortcut will need the same host-side forcing OPAirDrop added (`wma_mon_mlme_vdev_up_send`, `passthru_ndi_no_up=1`). |
| **RX MAC matcher response** | `WMI_VDEV_ADD_MAC_ADDR_TO_RX_FILTER_STATUS_EVENTID` exists here and is routed through the P2P target-if path. Whether qca6490 FW implements the matcher at 5745 for an NDI vdev is **unknown**; it is the single highest-value phone-side probe. |
| **ADDBA / native REO** | `cdp_addba_*` and `rx_decap_type` exist; REO/RXDMA ring selection for a *non-STA* peer on this DP is the least-trodden path. OPAirDrop needed stage 56D to get it working on SM8750. High effort, but a throughput problem, not a functional one — their stage 23 shows a 4 KB AirDrop transfer completing over the monitor path alone. |
| CFI | `CONFIG_CFI_CLANG=y` on this kernel. Any ported file must be compiled with the same r450784e clang, and any new indirect call across the cnss2 boundary keeps the AGENTS.md warning (`build/cc16wrap.sh`) alive. |

## 7. wonder.ko

* `wonder` is **not** in the S911B tree; it comes from the S24 (SM-S928B) tree's
  `vendor/qcom/opensource/wlan/wonder`, and the repo's `src/wonder-patch/*.c` adapt it to 5.15
  (no `link_sta->deflink`, plus the `set_rts_threshold`/`HAS_RATE_CONTROL` bits 5.15 mac80211 wants).
* **It builds now**: `out/wonder.ko`, 116,952 B,
  sha256 `b0293b6f1f198a950ee6618d4a97b05c7e17749c78e1cb7670d65f018c04ef7c`,
  vermagic identical to the phone's, `errors=0`, `undefined=0`, `depends=mac80211,cfg80211,qca6490`.
  kocompat: 88 imports, 0 CRC mismatches, 1 "not seen" — `qca_s23_wonder_priv`, which is the symbol
  *our* driver exports; its `__versions` entry and the driver's `__crc_qca_s23_wonder_priv` are both
  `0x2f7c5740`. Details in `docs/inbound/kernel-compat.md` §6.
* It needed one more kernel symbol than the driver did: `dev_set_mtu()` in `wonder_tx_setup()`, same
  "exported by 5.15, imported by no shipped module" problem → `s23_compat_dev_set_mtu()`.
* `wonder_main.c` still returns `-ENODEV` unless the wondertap provider is registered
  (`qca_s23_wonder_priv`), i.e. wonder.ko is only useful once the qca6490 driver is loaded and its
  wondertap adapter exists. Building/linking is not the same as working.

## 8. What is actually required for a PAS/NDI AWDL qca6490 driver

Minimum viable chain (discovery + a few-KB transfer, OPAirDrop stage 12/23 level):

1. Host PAS object: `QDF_PASSTHRU_MODE` in the qdf enum, a netdev + ops table, an `hdd` open/stop
   path. (New code — port OPAirDrop `wlan_hdd_wondertap.c` + `wma_opairshare_pas_mgmt.h`.)
2. `mlme_get_vdev_types()`: `QDF_PASSTHRU_MODE → WMI_VDEV_TYPE_NDI` behind a `passthru_fwtype`
   module param defaulting to 7. (~20 lines, the only *upstream-file* edit that is small.)
3. START/UP: reuse `wma_mon_mlme_vdev_up_send()` for a host-only UP; remap START/RESTART responses
   (`wma_dev_if.c`, `target_if_vdev_mgr_rx_ops.c`).
4. TX: radiotap strip → `wma_mgmt_unified_cmd_send()` with `tx_params_valid=true, frame_type=DATA`,
   `bw_mask=20 MHz`, retry limit.
5. RX v1: monitor vdev RX tap (`packet_type` + `ETH_P_802_2` + `netif_rx`) into the PAS netdev.
6. Then (throughput) RX filter matcher, NAN_DATA peer, `rx_decap_type=raw`, ADDBA, native REO.
7. Userspace: Mosey talks through `wonder`; either port the provider or point wonder's ops at this
   bridge.

Realistic estimate: steps 1-5 ≈ the bulk of OPAirDrop's 44-file set; weeks, not hours, and each step
needs a phone cycle. Tonight's honest deliverable is therefore the infrastructure + the control build
+ this map.

### 8.1 Status after the kernel-API work (what is left for a phone test)

Done and verified without the phone:

* [x] `qca6490-s24pas-kapi.ko` — compiles, 0 undefined, 0 CRC mismatches, exact vermagic
* [x] `wonder.ko` — compiles, 0 undefined, 0 CRC mismatches, provider export/import CRC matches
* [x] `passthru_fwtype` (default 7 = NDI) present as a module parameter
* [x] `qca_s23_wonder_priv` exported by the driver (`EXPORT_SYMBOL_GPL`, CRC `0x2f7c5740`)

Still open (in order):

1. **Load the driver on the phone** — untested, and it is the first thing that can fail for reasons a
   build cannot see: module signature (`CONFIG_MODULE_SIG=y`, not forcing), CFI type hashes across
   the cnss2 boundary, and the PAS adapter itself. This is the step that needs the user's go-ahead.
2. **Wondertap vdev creation** — `passthru_fwtype=7` = NDI; the firmware must accept NDI while STA is
   associated on ch 149. Unknown.
3. **RAW DATA TX** (`frame_type=1`) on that vdev, **RX MAC matcher**
   (`WMI_VDEV_ADD_MAC_ADDR_TO_RX_FILTER`), **monitor tap while STA is up**. All firmware-side unknowns.
4. **Throughput** — NAN_DATA peer, `rx_decap_type=raw`, ADDBA, native REO. Not started.
5. **Host-side gaps of this build** (see `kernel-compat.md` §5): netdev notifier chain skipped for the
   wondertap `dev_open`/`dev_set_mtu`, `qdf_print_thread_trace()` degraded to `dump_stack()`,
   local page-frag implementation, 11be/MLO compiled in as a build-only shim.

## 9. Hand-off to the main agent

```sh
# everything below runs on the Mac in the worktree; nothing touches the phone
cd "<workdir>/wt/pas-ndi"
export PATH=/opt/homebrew/bin:$PATH

# 1. the two artefacts
ls -l out/qca6490-s24pas-kapi.ko out/wonder.ko
strings out/qca6490-s24pas-kapi.ko | grep -E '^vermagic=|^name=|^parm=passthru'

# 2. the CRC verdict that matters before any insmod: every imported symbol of both modules must agree
#    with the CRC the phone's own modules were linked against
python3 -I tools/kocompat.py ../../src/phone-mods out/qca6490-s24pas-kapi.ko out/wonder.ko
#    expect: 504/88 imports, 0 CRC mismatches; wonder's single "unseen" symbol is qca_s23_wonder_priv,
#    which the driver above exports (CRC 0x2f7c5740 on both sides).

# 3. rebuild both (container s23kbuild-amd64, volume s23kvol; needs /work/s24 + /work/out23v)
#    docker exec <ctr> sh -c 'B=/work/b24k JOBS=8 bash /repo/build/build-qca6490-s24.sh'
#    docker exec <ctr> sh -c 'Q=/work/b24k JOBS=8 bash /repo/build/build-wonder.sh'
#    if the phone's module set changes, refresh the CRCs first:
#    tools/inbound/symvers-refresh.sh ../../src/phone-mods out/symvers   (then copy into the volume)
```

Not to be done without the user's explicit go-ahead: `insmod` on the phone, any firmware blob change,
any partition write.

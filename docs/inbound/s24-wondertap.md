# Samsung's Wondertap provider on the S23 base (qca6490, 5.15.197)

Track **`inbound/s24-wondertap`**, worktree `s23-work/wt/s24-wondertap`.
Question: can the **S24 (SM-S928B, kernel 6.1.162)** qcacld Wondertap/PAS layer plus Google's `wonder`
driver be built as a **qca6490** driver for the S23 base model's 5.15.197 kernel — or where exactly does
it fail?

Nothing in this track was loaded on a phone. No module was `insmod`ed, no partition was written, no
firmware was changed.

---

## 0. Verdict

**Yes — both modules build, and the ABI checks pass.** Four artefacts:

| Artefact | What it is | Size | `name=` | vermagic | imports / CRC mismatches |
|---|---|---|---|---|---|
| `out/qca6490-s24-control.ko` | S24 qcacld, **Wondertap off** (control) | 28,040,768 B | `qca6490` | exact | 499 / **0** |
| `out/qca6490-wondertap.ko` | S24 qcacld, **Wondertap on**, PAS vdev type **9** (Samsung's code as written) | 30,967,264 B | `qca6490` | exact | 501 / **0** |
| `out/qca6490-wondertap-ndi.ko` | same, but the PAS vdev asks the firmware for **NDI type 7** (OPAirDrop's workaround) | 30,967,264 B | `qca6490` | exact | 501 / **0** |
| `out/wonder.ko` | S24 `wonder/` + the repo's 5.15 patches | 115,872 B | `wonder` | exact | 74 / **0** |

`vermagic` for all four:

```
5.15.197-android13-8-34343818-abS911U1UEU8GZIF SMP preempt mod_unload modversions aarch64
```

**What it cost, in the end:**

* the **S24 qcacld does not compile against the S23 cnss2 as-is** — 1 hard error
  (`cnss_sysfs_get_pwr_mode_for_rftestmode`), plus two enums the S23 `platform/` tree does not define
  (`BUS_EVENT_PCI_LINK_RESUME_FAIL`, `CNSS_REASON_FW_ASSERTION_FAIL`), eight S24-only cnss2 functions,
  and one CFI signature mismatch on `pld_pcie_uevent`. The repo's `src/qcacld-patch` already covered
  all of it; the only change needed was to make `apply.sh` take the target tree from `$Q` instead of
  hard-coding `/work/b24`.
* the **Wondertap provider needs `WLAN_FEATURE_11BE` *and* `WLAN_FEATURE_11BE_MLO`**. They are not in
  the qca6490 profile (11AX-only). `WLAN_FEATURE_11BE` alone is not a supported qcacld configuration
  at all — it fails with **2,990 errors** (`enum wlan_t2lm_*` / `T2LM_MAX_NUM_TIDS` only exist under
  MLO). With both on, the build is clean with **zero source edits** beyond the compat patch.
* `qca_s23_wonder_priv` **is** assigned. The repo's `s23_cnss_compat.h` implements
  `cnss_set_vendor_wonder_priv_data()` as a static inline that stores into the exported pointer, and
  the store is visible in the disassembly (§6). No new assignment code was needed.
* **`wonder` needed no extra porting.** Google wrote it version-portable
  (`#if LINUX_VERSION_CODE >= …` down to 5.15) and the repo's two hunks
  (`sta->deflink` → `sta`, `set_rts_threshold`, `HAS_RATE_CONTROL`) were sufficient. The feared
  6.1 → 5.15 mac80211 gap does not exist here because **Samsung's 5.15 GKI backports the 6.1 APIs**
  (`eth_hw_addr_set`, `cfg80211_tid_to_link_map_change`, …).

**The one thing that is built but unproven, and the reason to be careful:** Samsung's Wondertap asks
the firmware to create a vdev of **type 9 (`WMI_VDEV_TYPE_WIFI_PASSTHRU`)**. OPAirDrop's own notes say
type 9 *asserts* stock SM8750 firmware, which is why they used **NDI (7)** while keeping the host PAS
object. Whether the qca6490's WLAN.HSP-class firmware knows type 9 is unknown, and a firmware assert
on a phone is a kernel panic / reboot. That is why this track ships the **NDI variant** as well —
see §8 and the phone plan in §9.

---

## 1. Sources and environment

Everything is inside `s23-work`, nothing was re-downloaded.

| Input | Where | Notes |
|---|---|---|
| S24 kernel tree (6.1.162, SM-S928B / `e3q`) | `src/s24` → volume `/work/s24` (3.6 G) | already extracted and copied into `s23kvol` by the acquisition track; verified identical to the host tree (6,865 files under `…/wlan`, same `md5` on `wlan_hdd_wondertap.c`), so it was used in place of a read-only bind mount |
| S23 kernel tree (5.15.197, SM-S911B / `dm1q`) | `src/s23` → volume `/work/s23` (3.3 G) | `kernel_platform/msm-kernel/Makefile` = 5.15.197 |
| Vendor-module build dir | volume `/work/out23v` | already `modules_prepare`d by the `pas-ndi` track (`prep-vendor-tree-s911.sh`), `UTS_RELEASE` = the phone's `uname -r` |
| Phone symbol CRCs | volume `/work/symvers/s911/extra.symvers` | 5,484 CRCs harvested from the phone's own 366 modules + the stock driver's `__versions` |
| Phone modules (for CRC checks) | `src/phone-mods/v`, `src/phone-mods/s` | pulled from `/vendor_dlkm/lib/modules`, `/system_dlkm/lib/modules` |
| clang | `src/clang-r450784e.tar.gz` → extracted **into `src/`** (the tarball has no top-level dir), so `/clang` = `src` | `sha256 4d4c6103…5140`; `clang 14.0.7` x86_64, runs under Rosetta in the amd64 container |
| Container | `s23kbuild-amd64` (Debian bookworm + make/bc/bison/flex/libssl/libelf/python3/cpio/kmod/dwarves) | built by the `pas-ndi` track; `--platform linux/amd64` is required |

`/work/b23` and `/work/b23pas` (the `pas-ndi` track's trees) were **not touched**. This track's build
tree is `/work/b24q`.

Build wrapper (same mounts every time):

```sh
export PATH=/opt/homebrew/bin:$PATH
cd "<workdir>/wt/s24-wondertap"
run() { docker run --rm --platform linux/amd64 \
  -v s23kvol:/work \
  -v "<workdir>/src:/clang:ro" \
  -v "$PWD:/repo:ro" -v "$PWD/out:/out" "$@"; }
```

---

## 2. Build 1 — control: S24 qcacld as `qca6490`, Wondertap off

```sh
run -e WT=0 -e PATCH=1 -e LOG=bq24-control-patched.log -e KO=/out/qca6490-s24-control.ko \
    s23kbuild-amd64 bash /repo/build/build-qca6490-s24.sh
```

The script (`build/build-qca6490-s24.sh`, new) mirrors the `pas-ndi` track's working recipe, re-aimed
at the **S24** source tree:

```
SRC = /work/s24/vendor/qcom/opensource/wlan      -> copied once to B = /work/b24q
K   = /work/s23/kernel_platform/msm-kernel   O = /work/out23v
make -C $K O=$O ARCH=arm64 LLVM=1 LLVM_IAS=1 HOSTCC=gcc HOSTCXX=g++ M=$B/qcacld-3.0 -j modules \
  WLAN_ROOT=$B/qcacld-3.0 MODNAME=qca6490 CHIP_NAME=qca6490 WLAN_CTRL_NAME=wlan \
  CONFIG_QCA_CLD_WLAN_PROFILE=qca6490 CONFIG_QCA_CLD_WLAN=m CONFIG_QCA_WIFI_ISOC=0 \
  CONFIG_QCA_WIFI_2_0=1 QCA_WIFI_FTM_NL80211=y \
  CONFIG_CNSS2=m CONFIG_CNSS2_MODULE=y CONFIG_CNSS_OUT_OF_TREE=y \
  WLAN_PLATFORM_INC=/work/s23/vendor/qcom/opensource/wlan/platform/inc \
  DATA_IPA_INC=/work/s23/vendor/qcom/opensource/dataipa/drivers/platform/msm/include \
  KBUILD_EXTRA_SYMBOLS=/work/symvers/s911/extra.symvers \
  KCFLAGS="-D__ANDROID_COMMON_KERNEL__ -Wno-error=declaration-after-statement \
           -include $B/qcacld-3.0/core/pld/src/s23_cnss_compat.h \
           -I/work/s24/vendor/qcom/opensource/wlan/wonder/include"
```

`CONFIG_QCA_CLD_WLAN_PROFILE=qca6490` picks `qcacld-3.0/configs/qca6490_defconfig`
(`CONFIG_CNSS_QCA6490 := y` + `default_defconfig`) — the S24 tree ships one and it is the same profile
name the S23 tree uses, so the module name and the CNSS target match the phone (`name=qca6490`, file
on the phone `qca_cld3_qca6490.ko`).

**First result — the S24 tree does not build against S23 cnss2 unpatched.** `out/bq24-pristine-nopatch.log`
(`WT=0 PATCH=0`) stops at:

```
wlan_hdd_main.c:22470:13: error: implicit declaration of function
        'cnss_sysfs_get_pwr_mode_for_rftestmode' [-Werror,-Wimplicit-function-declaration]
```

That symbol, and `cnss_update_time_sync_period` / `cnss_reset_time_sync_period` /
`cnss_pci_get_iova_info` / `cnss_get_fw_lpass_shared_mem` / `cnss_ipa_wlan_shared_smmu_supported` /
`cnss_get_audio_shared_iommu_group_cap` / `cnss_audio_is_direct_link_supported` /
`cnss_set_vendor_wonder_priv_data`, are all **S24-cnss2-only** (verified: absent from
`s23/vendor/qcom/opensource/wlan/platform/inc/cnss2.h`). The repo's `s23_cnss_compat.h` supplies
static-inline shims and must be **force-included** (`-include`), which is how `build-kiwi.sh` did it.
With it, the control build is clean.

**Control result** (`out/bq24-control-patched.log`, 711 lines, `make exit=0`, 0 errors):

```
out/qca6490-s24-control.ko   28,040,768 B   sha256 6ea05c29660aed5cf6cc78e9bc680f6b71ed9b9cce4d5d4605a06054f0c8b0f9
vermagic=5.15.197-android13-8-34343818-abS911U1UEU8GZIF SMP preempt mod_unload modversions aarch64
name=qca6490        depends=      license=Dual BSD/GPL
```

and, against the phone's own module set:

```
$ python3 -I tools/kocompat.py ../../src/phone-mods/v out/qca6490-s24-control.ko
target: 5484 symbol CRCs harvested (0 conflicts)
qca6490-s24-control.ko: 499 imports, 0 CRC mismatches, 0 not seen in target
```

Six modpost `undefined!` warnings (`__page_frag_cache_drain`, `page_frag_alloc_align`,
`page_frag_free`, `stack_trace_print`, `stack_trace_save_tsk`,
`regulatory_set_wiphy_regd_sync`) — see §7, they are *not* missing symbols.

**This is the important negative control:** turning the Wondertap feature off changes the imported
symbol set by **two** symbols only (see §7), i.e. the S24 source configured as qca6490 is
ABI-equivalent to a stock-shaped driver.

---

## 3. The S24 → S23 compatibility patch (`src/qcacld-patch`)

`src/qcacld-patch/apply.sh` was **adapted, not rewritten**: the only change is that the target tree is
now `Q=${Q:-/work/b24q/qcacld-3.0}` instead of a hard-coded `/work/b24/qcacld-3.0`, so the same patch
still serves the kiwi track (which passes `Q=/work/b24/qcacld-3.0`). Everything else is the original
five edits, and each one is genuinely required:

| # | Edit | File | Why it is needed (verified against the S23 tree) |
|---|---|---|---|
| 1 | copy `s23_cnss_compat.h` into `core/pld/src/` and `-include` it | `pld/src/s23_cnss_compat.h` (new) | stubs 8 S24-only cnss2 APIs; implements `cnss_set_vendor_wonder_priv_data()` as a store into `qca_s23_wonder_priv` |
| 2 | drop the `#include "s23_cnss_compat.h"` line if present | `pld/src/pld_pcie.h` | idempotency only (the header is force-included) |
| 3 | delete the `case BUS_EVENT_PCI_LINK_RESUME_FAIL:` arm (3 lines) | `pld/src/pld_pcie.c` | `BUS_EVENT_PCI_LINK_RESUME_FAIL` does not exist in S23 `platform/` (grep: 0 hits) |
| 4 | `CNSS_REASON_FW_ASSERTION_FAIL` → `CNSS_REASON_DEFAULT` | `pld/src/pld_pcie.c` | `CNSS_REASON_FW_ASSERTION_FAIL` does not exist in S23 `platform/` (0 hits) |
| 5 | define + `EXPORT_SYMBOL_GPL(qca_s23_wonder_priv)` | `hdd/src/wlan_hdd_wondertap.c` | the S23 tree has no "vendor-wlan-wonder" component device; this is the hand-off point to `wonder.ko` |
| 6 | `pld_pcie_uevent(struct pci_dev *, uint32_t status)` (was `enum cnss_driver_status`) | `pld/src/pld_pcie.c` | **CFI**. S23 `cnss2.h:166` declares `void (*update_status)(struct pci_dev *pdev, uint32_t status)`; S24 pld used the enum. With `CONFIG_CFI_CLANG=y` a mismatch panics the phone |

`apply.sh` prints the post-conditions it asserts:

```
7:const void *qca_s23_wonder_priv;
8:EXPORT_SYMBOL_GPL(qca_s23_wonder_priv);
291:static void pld_pcie_uevent(struct pci_dev *pdev, uint32_t status)
```

---

## 4. Build 2 — Wondertap enabled

```sh
run -e WT=1 -e PATCH=1 -e BE=1 -e MLO=1 -e LOG=bq24-wondertap.log -e KO=/out/qca6490-wondertap.ko \
    s23kbuild-amd64 bash /repo/build/build-qca6490-s24.sh
```

### 4.1 What "enable Wondertap" actually means in this tree

There is **no `CONFIG_WLAN_FEATURE_WONDERTAP`** in the S24 qcacld (grep over the whole tree: only
`wlan_hdd_wondertap.[ch]` mention "WONDERTAP" at all). The switch is:

* `Kbuild:594` `ifeq ($(CONFIG_DRIVER_PASSTHRU_MODE), y) → HDD_OBJS += …/wlan_hdd_wondertap.o`
* `Kbuild:3726` `ccflags-$(CONFIG_DRIVER_PASSTHRU_MODE) += -DDRIVER_PASSTHRU_MODE`
* `Kconfig:2995` `config DRIVER_PASSTHRU_MODE` (default n)
* `wlan_hdd_wondertap.h` turns the whole provider into `static inline` stubs without the define, and
  `pld_common.h:2319` turns `pld_set_vendor_wonder_priv_data()` into `return 0;`

So the configs added on the command line are:

```
CONFIG_DRIVER_PASSTHRU_MODE=y          # the Wondertap/PAS provider itself
CONFIG_WLAN_FEATURE_11BE=y             # requires: wondertap code lives inside #ifdef WLAN_FEATURE_11BE
CONFIG_WLAN_FEATURE_11BE_MLO=y         # requires: it calls policy_mgr MLO APIs unguarded
CONFIG_WLAN_UMAC_MLO_MAX_DEV=3         # as in Samsung's pineapple_gki_kiwi-v2 profile
```

### 4.2 The 11BE/MLO requirement, measured

The qca6490 profile is 11AX-only: the built `.lim.o.cmd` shows `-DWLAN_FEATURE_11AX`,
`-DWLAN_FEATURE_11AX_BSS_COLOR`, and **no** `-DWLAN_FEATURE_11BE`. Samsung ships Wondertap only in
`configs/pineapple_gki_kiwi-v2_defconfig`, which sets `CONFIG_WLAN_FEATURE_11BE=y` and
`CONFIG_WLAN_FEATURE_11BE_MLO=y`.

Two build attempts, in order:

**(a) Wondertap on, no 11BE at all** — 6 errors:

```
lim_assoc_utils.c:2408: error: implicit declaration of 'lim_update_passthru_config'
wlan_mlme_vdev_mgr_interface.c:1988: error: implicit declaration of 'lim_passthru_mlme_vdev_disconnect_peers'
wlan_hdd_wondertap.c:325/421: error: implicit declaration of 'policy_mgr_get_ml_sta_info_psoc'
wlan_hdd_wondertap.c:332:     error: implicit declaration of 'policy_mgr_sta_ml_link_enable_allowed'
wlan_hdd_wondertap.c:337:     error: implicit declaration of 'policy_mgr_mlo_sta_set_link'
```

Cause, from the source: the callers are guarded by `#ifdef DRIVER_PASSTHRU_MODE` but
`lim_utils.h`'s *declarations* (`lim_update_passthru_config`,
`lim_passthru_mlme_vdev_disconnect_peers`) sit inside `#ifdef WLAN_FEATURE_11BE` (opened at
`lim_utils.h:1950`, the passthru arm at 2161), and the three policy-manager APIs are inside
`#ifdef WLAN_FEATURE_11BE_MLO` (`wlan_policy_mgr_api.h:1333`). **Samsung's Wondertap provider is
11BE/MLO code.**

**(b) 11BE on, MLO off** — **2,990 errors** (`out/bq24-wondertap-be-only.log`): `enum
wlan_t2lm_direction`, `enum wlan_t2lm_status`, `T2LM_MAX_NUM_TIDS`, `WLAN_T2LM_MAX_DIRECTION` are
incomplete/undeclared throughout `cmn/wmi/inc/wmi_unified_param.h`. 11BE without MLO is simply not a
supported qcacld configuration in this tree.

**(c) 11BE + MLO on** — clean, `make exit=0`, **0 errors, 0 source edits**. Result:

```
out/qca6490-wondertap.ko   30,967,264 B   sha256 cf9f6da33e6fecb16c8700c47ba2e4b5fe9711b171741deb0aa7cd0cc23b0ba7
vermagic=5.15.197-android13-8-34343818-abS911U1UEU8GZIF SMP preempt mod_unload modversions aarch64
name=qca6490        depends=      license=Dual BSD/GPL
501 imports, 0 CRC mismatches, 0 not seen in target
```

Consequences to carry into any phone test:

* the module is **+2.9 MB** over the control and now contains the 11BE/MLO host paths;
* `mlme_get_vdev_types()` is not the only PAS hook — `wma_dev_if.c`, `lim_*`, `sme`, `policy_mgr`
  and `dp` all have `QDF_PASSTHRU_MODE`/`WMI_VDEV_TYPE_WIFI_PASSTHRU` arms that are now compiled in;
* the MLO runtime paths are inert without an ML STA (`policy_mgr_is_mlo_sta_present()` gates them),
  but on a Wi-Fi 6E chip this is **not a configuration Samsung ever ships** — treat it as
  experimental.

---

## 5. Where the Wondertap provider lives (patch/diff inventory)

Files the S24 tree has that the S23 tree does not (all compiled here):

| File | Lines | Role |
|---|---|---|
| `qcacld-3.0/core/hdd/src/wlan_hdd_wondertap.c` | **2,235** | the provider: 11 ops, PAS vdev start/stop, peer table, channel schedule, TSF, channel-status report |
| `qcacld-3.0/core/hdd/inc/wlan_hdd_wondertap.h` | 175 | `struct hdd_wondertap_context`, op prototypes, all-stub `#else` arm |
| `qca-wifi-host-cmn/qdf/inc/qdf_wondertap.h` | 216 | QDF typedefs (pure renames) |
| `qca-wifi-host-cmn/qdf/linux/src/i_qdf_wondertap.h` | — | `#include <wonder/wondertap.h>` — **the vendor header** |
| `wonder/` (whole dir, 26 entries) | ~5.5 k | Google's virtual mac80211 driver |

**Build coupling that is easy to miss:** `i_qdf_wondertap.h` includes `<wonder/wondertap.h>` from the
**vendor tree**, so qcacld must be compiled with
`-I/work/s24/vendor/qcom/opensource/wlan/wonder/include`. Both modules then share one definition of
`struct wondertap_ops` / `wondertap_station_info`, and the runtime `wonder_ver_can_support()` check
(`WONDER_VERSION_1_6_5`) guards the handshake. If the two ever disagree the failure is silent memory
corruption, not a link error — hence: **always rebuild both from the same `wonder/` tree.**

Files modified by the port (this track) — 6 edits total, all in §3:

```
qcacld-3.0/core/pld/src/s23_cnss_compat.h            new
qcacld-3.0/core/pld/src/pld_pcie.h                   1 deletion (idempotency)
qcacld-3.0/core/pld/src/pld_pcie.c                   2 deletions + 1 rename + 1 type change
qcacld-3.0/core/hdd/src/wlan_hdd_wondertap.c         2 added lines (the export)
```

plus, only for the optional NDI variant, one line in
`qcacld-3.0/components/mlme/core/src/wlan_mlme_vdev_mgr_interface.c` (§8).

**No Samsung/qcacld source was edited to make the Wondertap feature build.**

---

## 6. Proof that `qca_s23_wonder_priv` receives the provider

The concern in the brief — *"the patch may define and export `qca_s23_wonder_priv` without ever
assigning it"* — does not apply, and this was checked at the instruction level rather than by reading.

Chain: `wlan_hdd_driver_ops.c:833` (end of hdd probe) and `:1015` (after SSR recovery) call

```
wlan_hdd_wondertap_register_ops(dev)
  -> pld_set_vendor_wonder_priv_data(dev, &wlan_drv_wondertap_priv)   /* wlan_hdd_wondertap.c:2163 */
     -> pld_pcie_set_vendor_wonder_priv_data(priv)                    /* inline, pld_pcie.h:1208 */
        -> cnss_set_vendor_wonder_priv_data(priv)                     /* s23_cnss_compat.h:18 */
             qca_s23_wonder_priv = priv;   return 0;
```

`CONFIG_PLD_PCIE_CNSS` is defined in this build (present in `.pld_common.o.cmd`), so the *real* branch
of `pld_pcie.h` is taken, not the `-EINVAL` stub. And because `s23_cnss_compat.h` is force-included
before everything else, `cnss_set_vendor_wonder_priv_data()` resolves to the inline that stores —
S23's `cnss2.h` does not declare that name (grep: 0 hits), so there is no conflicting `extern`.

Disassembly of `pld_set_vendor_wonder_priv_data` in `out/qca6490-wondertap.ko`:

```
792554: adrp x8, …               R_AARCH64_ADR_PREL_PG_HI21    qca_s23_wonder_priv
79255c: str  x19, [x8]           R_AARCH64_LDST64_ABS_LO12_NC qca_s23_wonder_priv
```

`x19` is the second argument — i.e. `&wlan_drv_wondertap_priv`. And `wlan_hdd_wondertap_register_ops`
itself is 7 instructions: load `&wlan_drv_wondertap_priv` (adrp/add), `bl
pld_set_vendor_wonder_priv_data`.

Exported symbol in the artefact:

```
$ grep qca_s23_wonder_priv out/qca6490-wondertap.Module.symvers
0x2f7c5740  qca_s23_wonder_priv  /work/b24q/qcacld-3.0/qca6490  EXPORT_SYMBOL_GPL
$ llvm-nm out/qca6490-wondertap.ko | grep qca_s23_wonder_priv
000000002f7c5740 A __crc_qca_s23_wonder_priv
00000000001ae358 B qca_s23_wonder_priv
```

So `qca_s23_wonder_priv` is **non-NULL from the moment the qca6490 probe completes**, and `wonder.ko`
must be loaded *after* the WLAN driver is up (this is what `wonder_main.c`'s `-ENODEV` message says).

One caveat worth knowing: the store is behind the pld bus lookup, which returns `-EOPNOTSUPP` if the
`struct device *` handed to `pld_set_vendor_wonder_priv_data()` is not a registered pld bus device
(same check `pld_get_bus_type()` makes). On the normal probe path that always succeeds. If
`wonder.ko` reports "Wondertap provider not registered" while Wi-Fi is up, that is the thing to look
at, not the export.

---

## 7. ABI evidence

Vermagic (all four): exact match to `uname -r` on the phone.
Every import checked against the phone's own 366 modules (`tools/kocompat.py`, 5,484 CRCs, 0 conflicts):

| Artefact | imports | CRC mismatches | not seen in target |
|---|---|---|---|
| `qca6490-s24-control.ko` | 499 | 0 | 0 |
| `qca6490-wondertap.ko` | 501 | 0 | 0 |
| `qca6490-wondertap-ndi.ko` | 501 | 0 | 0 |
| `wonder.ko` | 74 | 0 | **1** — `qca_s23_wonder_priv`, expected (only the patched driver exports it; its CRC `0x2f7c5740` matches `qca6490-wondertap.Module.symvers` exactly) |

Import delta between control and Wondertap build — **two symbols**, nothing dropped:

```
+ 87361a72  dev_close
+ d36dc10c  get_random_u32
```

### 7.1 `undefined!` warnings are *not* missing symbols

`modpost` prints `WARNING: modpost: "<sym>" … undefined!` when a symbol has no CRC in
`KBUILD_EXTRA_SYMBOLS`. Because the list was harvested from the phone's *modules*, any kernel symbol
that no phone module imports has no CRC recorded — even though the kernel exports it. Each one was
checked in the S23 source:

| Symbol | Exported by (5.15.197 tree) | control | wondertap | wonder |
|---|---|---|---|---|
| `__page_frag_cache_drain` | `mm/page_alloc.c` | ✔ | ✔ | |
| `page_frag_alloc_align` | `mm/page_alloc.c` | ✔ | ✔ | |
| `page_frag_free` | `mm/page_alloc.c` | ✔ | ✔ | |
| `stack_trace_print` | `kernel/stacktrace.c` | ✔ | ✔ | |
| `stack_trace_save_tsk` | `kernel/stacktrace.c` | ✔ | ✔ | |
| `regulatory_set_wiphy_regd_sync` | `net/wireless/reg.c` | ✔ | ✔ | |
| `dev_open` | `net/core/dev.c:1591` | | ✔ | |
| `cfg80211_tid_to_link_map_change` | `net/wireless/nl80211.c:20186` (Samsung 5.15 backport) | | ✔ | |
| `ieee80211_*` (13), `wiphy_to_ieee80211_hw`, `get_wiphy_regdom`, `dev_set_mtu` | `net/mac80211/*`, `net/wireless/reg.c`, `net/core/dev.c` | | | ✔ (15) |

None of these appear in the artefact's `__versions` section, so `MODVERSIONS` will not CRC-check them;
they simply resolve against the kernel's symbol table at `insmod`. **Load-time failure mode if one is
absent on the real kernel: `insmod: … Unknown symbol` (a refusal, not a panic).** They were all present
in Samsung's 5.15.197 tree, which is the same tree the phone runs; §9 step 2 verifies this on the
device in one command before anything is loaded.

### 7.2 `.modinfo` (both driver artefacts)

```
author=Qualcomm Atheros, Inc.      description=WLAN HOST DEVICE DRIVER      license=Dual BSD/GPL
name=qca6490     depends=     vermagic=5.15.197-android13-8-34343818-abS911U1UEU8GZIF SMP preempt mod_unload modversions aarch64
parmtype=country_code:charp parmtype=enable_11d:int parmtype=enable_dfs_chan_scan:int
parmtype=prealloc_disabled:bool parmtype=qdf_log_dump_at_kernel_enable:bool parmtype=qdf_log_flush_timer_period:uint
```

`wonder.ko`:

```
author=Google Android WiFi Team    description=Google Wonder Virtual mac80211 Driver    license=GPL
name=wonder     depends=qca6490
parm=physical_name:Interface name to use (e.g., wlan0, radiotap0, ...)   parmtype=physical_name:charp
vermagic=5.15.197-android13-8-34343818-abS911U1UEU8GZIF SMP preempt mod_unload modversions aarch64
```

`depends=qca6490` is the module dependency created by importing `qca_s23_wonder_priv` — `insmod
wonder.ko` before the WLAN driver is loaded will fail, and `modprobe` ordering matters if the module
is installed rather than hand-loaded.

---

## 8. Build 3 — `wonder.ko`

```sh
run s23kbuild-amd64 bash /repo/build/build-wonder-s24.sh
```

`build/build-wonder-s24.sh` (new) is `build-wonder.sh` re-aimed:

```
W  = /work/wonderq                       fresh copy of /work/s24/…/wlan/wonder
cp /repo/src/wonder-patch/wonder_main.c     $W/main.c
cp /repo/src/wonder-patch/wonder_mac80211.c $W/mac80211.c
make -C $K O=$O ARCH=arm64 LLVM=1 LLVM_IAS=1 HOSTCC=gcc HOSTCXX=g++ M=$W -j modules \
  CONFIG_DEBUG_FS=y CONFIG_WONDER_RX_FILTER_SUPPORT=y \
  KCFLAGS="-D__ANDROID_COMMON_KERNEL__ -Wno-error=declaration-after-statement -I$W/include" \
  KBUILD_EXTRA_SYMBOLS="/work/symvers/s911/extra.symvers /out/qca6490-wondertap.Module.symvers"
```

**Result: `make exit=0`, 0 errors, first attempt.**

```
out/wonder.ko   115,872 B   sha256 3e49b43dbe49bbfe5a440e0795ca478b9edb48040f0341a5b575b3448a12ded5
vermagic=5.15.197-android13-8-34343818-abS911U1UEU8GZIF SMP preempt mod_unload modversions aarch64
name=wonder  depends=qca6490     74 imports, 0 CRC mismatches
```

### 8.1 The 6.1 → 5.15 API gaps — the answer is "almost none"

The repo's patch is 2 files / 4 hunks:

| File | Change | Why |
|---|---|---|
| `main.c` → `wonder_main.c` | replace the DT/component-master `platform_driver` (`google,wonder-drv-v1` + `wondertap-provider` phandle) with a plain `module_init` that reads the exported `qca_s23_wonder_priv` | the S23 DT has no `google,wonder-drv-v1` node and S23 cnss2 has no "vendor-wlan-wonder" component device |
| `mac80211.c` → `wonder_mac80211.c` | `struct ieee80211_link_sta *link_sta = &sta->deflink;` → `struct ieee80211_sta *link_sta = sta;` | 5.15 has no `deflink` |
| " | add `wonder_set_rts_threshold()` | `HAS_RATE_CONTROL` requires the op in this mac80211 |
| " | `ieee80211_hw_set(hw, HAS_RATE_CONTROL)` | 5.15 has no software rate control (no minstrel); the firmware picks rates |

**Nothing else was needed.** The upstream `wonder/` source is written defensively for a wide kernel
range — `mac80211.c` carries `#if LINUX_VERSION_CODE >= KERNEL_VERSION(5,17|6,0|6,4|6,12|6,18,0)`
guards (`eth_hw_addr_set`, `dev_core_stats_tx_dropped_inc`, `link_sta_rc_update` vs `sta_rc_update`,
…) — and 5.15.197 lands in the right arm of every one of them. This is the opposite of the
`porting-map.md` R5 fear ("days of reconciliation").

Two notes for anyone re-reading the patch:

* `wonder_main.c` keeps `module_param(physical_name, charp, 0444)`; the variable itself is defined in
  `mac80211.c` (`char *physical_name = PDEV_NAME;`, `PDEV_NAME = "wondertap0"`) and `core.h` sets
  `DRV_NAME "wonder"`, which is the name passed to `ieee80211_alloc_hw_nm()` — so the phy is called
  **`wonder`**, which is what Mosey's `find_wiphy` wants.
* The vendor command family is `WONDER_VENDOR_ID = OUI_GOOGLE` = **0x001A11** (`core.h:22`), the
  `0x1A11` commands the plan doc says the daemon needs. Subcommands:
  `SET_FREQUENCY 0x1`, `SET_FILTER 0x2`, `SET_FIXED_TX_RATE 0x3`, `SET_REGULATORY 0x4`,
  `GET_IF_MAC_ADDR 0x5`, `SET_CHANNEL_SCHEDULE_REQ 0x6`, `GET_MAC_TSF 0x7`, `GET_CAP 0x8`,
  `GET_CHANNEL_STATUS_REPORT 0x9`, `SET_STATION_INFO 0xA`, `SET_FEATURES 0xB`, `SET_TX_RATE_TEST 0xF`.

---

## 9. Firmware risk: PAS vdev type 9 vs NDI 7

This is the single most dangerous difference between "it builds" and "it can run".

Samsung's provider maps the host PAS mode straight onto a firmware vdev type:

```
qcacld-3.0/components/mlme/core/src/wlan_mlme_vdev_mgr_interface.c:1659
        case QDF_PASSTHRU_MODE:
                *type = WLAN_VDEV_MLME_TYPE_PASSTHRU;      /* = 0x9 */
```

and `fw-api/fw/wmi_unified.h`:

```
18786: #define WMI_VDEV_TYPE_NDI            0x7
18790: #define WMI_VDEV_TYPE_WIFI_PASSTHRU  0x9
```

* The S23 tree's own `fw-api` stops at `MESH_POINT 0x8` — the qca6490 firmware lineage
  (WLAN.HSP-class) has **no PAS vdev type at all**.
* OPAirDrop's field note (`docs/SM8750-AWDL.md` §1) is that creating the reference platform's type-9
  passthru vdev **asserts stock SM8750 firmware**, which is why they kept the host PAS object and sent
  **NDI (7)** to the firmware instead (`passthru_fwtype=7`).
* Sending an unknown vdev type to a Qualcomm target typically produces a firmware assert →
  `CNSS_REASON_FW_ASSERTION` → **kernel panic / reboot**, i.e. the one failure mode that is hard to
  recover from on a phone (recoverable here: reboot, DFRoot Start at Boot).

So the track ships a second candidate that performs exactly OPAirDrop's swap, without touching the
host-side PAS machinery:

**`out/qca6490-wondertap-ndi.ko`** — identical to `qca6490-wondertap.ko` except

```
case QDF_PASSTHRU_MODE:
        *type = WLAN_VDEV_MLME_TYPE_NDI;        /* 0x7 */
```

applied deterministically and reversibly by `src/qcacld-patch/fwtype.py` (`FWTYPE=7` /
`FWTYPE=9` in the build script; it rewrites only the `QDF_PASSTHRU_MODE` arm and leaves the real
`QDF_NDI_MODE` arm alone).

```
out/qca6490-wondertap-ndi.ko  30,967,264 B  sha256 685690a92a90e3d4926afa1c57b40667ba428acdf26e1d91769fa66ab2bfec42
501 imports, 0 CRC mismatches, vermagic exact
```

Honest caveat, stated because it matters: switching the WMI type also switches `wma`'s view of the
interface — `wma_dev_if.c` special-cases `iface->type == WMI_VDEV_TYPE_WIFI_PASSTHRU` in four places
(UP handling, self-peer, …). With NDI those arms no longer trigger, so the *host* behaviour changes
too. OPAirDrop needed extra work to finish the lifecycle in that configuration (their
`passthru_ndi_no_up` / `wma_mon_mlme_vdev_up_send` path). **The NDI artefact is therefore a safer bet
against the firmware, but not a drop-in equivalent** — it is the next engineering step, not a finished
port.

---

## 10. Hand-off: the phone test plan

Nothing here has been run. Read `AGENTS.md` rules 1, 2, 7, 9 first. Every step is runtime-only: a
reboot restores stock, no partition is written, the sales code is untouched.

### 10.0 Artefacts

`out/` and `*.ko` are gitignored repo-wide, so the four binaries exist **only in this worktree**
(`s23-work/wt/s24-wondertap/out/`), not in git. `out/SHA256SUMS.txt` and `out/VERIFY.txt`
are the record of what they are.

```sh
cd "<workdir>/wt/s24-wondertap"
shasum -a 256 out/*.ko        # see out/SHA256SUMS.txt
```

| Push as | from | note |
|---|---|---|
| `/data/local/tmp/inbound/qca_cld3_qca6490.ko` | `out/qca6490-wondertap.ko` | Samsung's type 9 — the "as designed" candidate |
| `/data/local/tmp/inbound/qca_cld3_qca6490_ndi.ko` | `out/qca6490-wondertap-ndi.ko` | type 7 — try this **first** |
| `/data/local/tmp/inbound/qca_cld3_qca6490_control.ko` | `out/qca6490-s24-control.ko` | the "S24 tree, Wondertap off" sanity driver |
| `/data/local/tmp/inbound/wonder.ko` | `out/wonder.ko` | load after the WLAN driver |

### 10.1 Pre-flight (read-only, do this before loading anything)

```sh
# 1) the 8 imports that MODVERSIONS cannot check must exist in the running kernel
for s in __page_frag_cache_drain page_frag_alloc_align page_frag_free stack_trace_print \
         stack_trace_save_tsk regulatory_set_wiphy_regd_sync dev_open cfg80211_tid_to_link_map_change \
         ieee80211_tx_status_ext wiphy_to_ieee80211_hw ieee80211_alloc_hw_nm get_wiphy_regdom; do
  printf '%-34s %s\n' $s "$(su -c "grep -c \" $s\$\" /proc/kallsyms")"
done                                  # every line must be >= 1

# 2) rollback copy + baseline
su -c 'cp /vendor_dlkm/lib/modules/qca_cld3_qca6490.ko /data/local/tmp/inbound/stock-qca6490.ko'
su -c 'dmesg -c >/dev/null'; uname -r; lsmod | grep -E 'qca6490|cfg80211|mac80211'

# 3) the DFRoot/KernelSU recovery path is live (AGENTS.md rule 9): Start at Boot on, auto-apply off
su -c 'ls /data/adb/modules 2>/dev/null; ls /data/adb/s23us/airdrop.ok 2>/dev/null'
```

If step 1 shows a `0` for any symbol, **stop** — that module cannot load and the reason is the kernel,
not the driver.

### 10.2 Load (Wi-Fi off first, driver swap detached — a USB blip must not kill the rollback)

```sh
# AGENTS.md warns WifiSelfRecovery turns Wi-Fi back on ~0.4 s after a hotspot stops.
svc wifi disable; sleep 5; cmd wifi status          # must say "Wifi is disabled"
su -c "nsenter -t 1 -m -- setsid sh /data/local/tmp/inbound/swap.sh </dev/null >/data/local/tmp/inbound/swap.log 2>&1 &"
```

`swap.sh` body (runtime-only, same shape as `tools/inbound/swap-qca-driver.sh`):

```sh
#!/system/bin/sh
set -x
D=/data/local/tmp/inbound
rmmod qca6490 2>&1
insmod $D/qca_cld3_qca6490_ndi.ko 2>&1          # or qca_cld3_qca6490.ko for the type-9 build
sleep 3; lsmod | grep qca6490
svc wifi enable; sleep 20; cmd wifi status
dmesg | grep -iE 'qca6490|qca_cld|cnss|wlan_hdd_wondertap|passthru|wonder' | tail -80
```

Then, once Wi-Fi is associated again:

```sh
su -c "insmod /data/local/tmp/inbound/wonder.ko"     # -ENODEV => the provider is not registered
dmesg | tail -40
```

### 10.3 What "good" looks like

| Stage | Expected, per the source |
|---|---|
| `insmod` accepted | no `disagrees about version of symbol`, no `Unknown symbol` |
| driver probe | normal stock-looking bring-up (`wlan_hdd_wondertap_register_ops` runs at the **end** of hdd probe, `wlan_hdd_driver_ops.c:833`) |
| Wi-Fi still works | `cmd wifi status` connected — the PAS provider must not disturb STA |
| `insmod wonder.ko` | in `dmesg`: **`wonder: connected to wlan ver 10 (wonder ver 10)`** — the string is `pr_info("wonder: connected to wlan ver %d (wonder ver %d)\n", …)` in `src/wonder-patch/wonder_main.c`; `ver` is `WONDER_VERSION_1_6_5`, whose enum value is **10** on both sides (`wondertap_ver` in `wonder/include/wonder/wondertap.h`) |
| | then `wonder: HW started.`, `wondertap version: …`, `wondertap capabilities: 0x…` on the first `ip link set` / mac80211 start |
| phy visible | `ls /sys/class/ieee80211/` gains a phy whose `/sys/class/ieee80211/phyN/device`/name is **`wonder`**; `iw phy` shows the wonder phy |
| mosey sees it | `mosey_server` starts using it; `0x1A11` vendor commands start flowing (`SET_FREQUENCY`, `GET_CAP`, `SET_FILTER`, …) |

If `insmod wonder.ko` prints `wonder: Wondertap provider not registered (is the patched Wi-Fi driver up?)`,
the WLAN driver is not the patched one, or its probe has not reached `wlan_hdd_wondertap_register_ops`
(firmware load / `wlan_hdd_startup` failure) — check `dmesg` for the qca6490 probe result before
retrying.

### 10.4 What "bad" looks like, and what to do

| Symptom | Meaning | Action |
|---|---|---|
| phone reboots / kernel panic right after `insmod` | **firmware assert** — almost certainly vdev type 9 rejected (or the NDI variant's host-side mismatch) | reboot; DFRoot Start at Boot restores root; retry only with the other artefact, and record `dmesg -c` / `/sys/fs/pstore` first |
| `insmod: Unknown symbol …` | one of §7.1's unverified imports is missing on this kernel | no harm; report the symbol |
| `disagrees about version of symbol` | CRC mismatch — should be impossible with these artefacts (0 mismatches over 1,575 imports across the four files) | stop, re-pull the phone's modules, regenerate `extra.symvers` |
| Wi-Fi never reassociates | the driver loaded but PAS/MLO code broke the STA path (the 11BE+MLO config is not one Samsung ships for this chip) | `rmmod` + load the control artefact; if that also fails, reboot |
| CFI failure panic | a function pointer type crossed a module boundary | `build/cc16wrap.sh` / `cfi_strict.log`; the `pld_pcie_uevent` fix in §3 is the known one |

### 10.5 Rollback

```sh
# a reboot is the whole rollback: nothing was written to a partition
adb reboot
# or, live:
svc wifi disable; sleep 5
su -c 'rmmod wonder; rmmod qca6490; insmod /data/local/tmp/inbound/stock-qca6490.ko'
svc wifi enable
```

If the module was installed rather than hand-loaded (`/vendor_dlkm` bind mount / overlay), delete the
overlay and reboot — the stock `qca_cld3_qca6490.ko` on the partition is untouched.

---

## 11. What is still unknown (and can only be settled on the phone)

1. **Does qca6490 firmware accept vdev type 9?** (The S24 code assumes yes; the S23 `fw-api` has no
   such type; OPAirDrop saw an assert on other Qualcomm firmware.) → §10.4, and the NDI artefact is
   the fallback.
2. **Does the NDI mapping work end-to-end with `wma`'s PAS special-casing removed?** OPAirDrop needed
   a host-only vdev-up (`passthru_ndi_no_up`, `wma_mon_mlme_vdev_up_send`) on top of the type swap;
   that work has *not* been ported here.
3. **Is the 11BE+MLO build benign for a Wi-Fi 6E STA?** It builds; whether Samsung's EHT/MLO host code
   coexists with a 6E firmware's connect path is untested.
4. **Does Mosey actually drive this phy?** `wonder.ko` is the radio Mosey wants, but the
   Quick-Share→Mosey→`wonder` binding was never proven (`mosey-app.md` shows GMS never starts its
   external-provider registry, which is a separate blocker).
5. **Monitor/aux-RX**: OPAirDrop's RX path needs a monitor vdev, which this phone's firmware never
   raised before (`monitor-wonder.md`). The Wondertap provider does have a monitor-ish PAS path
   (`mon_mlme_ops` for `QDF_PASSTHRU_MODE`, `wlan_mlme_vdev_mgr_interface.c:161`), so this may be
   sidestepped — untested.

---

## 12. Reproduction appendix

```sh
export PATH=/opt/homebrew/bin:$PATH
cd "<workdir>/wt/s24-wondertap"
run() { docker run --rm --platform linux/amd64 -v s23kvol:/work \
  -v "<workdir>/src:/clang:ro" \
  -v "$PWD:/repo:ro" -v "$PWD/out:/out" "$@"; }

# 0. kernel tree + CRCs were prepared by the pas-ndi track (nothing to redo):
#    /work/out23v = modules_prepare of gki_defconfig+kalama_GKI+lego+kalama_sec, UTS_RELEASE = phone's
#    /work/symvers/s911/extra.symvers = tools/symvers.py over the phone's own modules

# 1. control (S24 qcacld, Wondertap off)                    ~10 min
run -e WT=0 -e PATCH=1 -e LOG=bq24-control-patched.log -e KO=/out/qca6490-s24-control.ko \
    s23kbuild-amd64 bash /repo/build/build-qca6490-s24.sh

# 2. Wondertap on, Samsung's PAS type 9                     ~7 min
run -e WT=1 -e PATCH=1 -e BE=1 -e MLO=1 -e LOG=bq24-wondertap.log -e KO=/out/qca6490-wondertap.ko \
    s23kbuild-amd64 bash /repo/build/build-qca6490-s24.sh

# 3. Wondertap on, NDI type 7 (OPAirDrop's firmware identity) ~7 min
run -e WT=1 -e PATCH=1 -e BE=1 -e MLO=1 -e FWTYPE=7 -e LOG=bq24-wondertap-ndi.log \
    -e KO=/out/qca6490-wondertap-ndi.ko \
    s23kbuild-amd64 bash /repo/build/build-qca6490-s24.sh

# 4. wonder.ko against /work/out23v + the qca6490-wondertap exports   ~20 s
run s23kbuild-amd64 bash /repo/build/build-wonder-s24.sh

# 5. ABI checks
for f in out/qca6490-s24-control.ko out/qca6490-wondertap.ko out/qca6490-wondertap-ndi.ko out/wonder.ko; do
  python3 -I tools/kocompat.py ../../src/phone-mods/v $f | tail -1
done
```

Logs kept in `out/`: `bq24-pristine-nopatch.log` (the 1-error "S24 does not build unpatched" proof),
`bq24-control-patched.log`, `bq24-wondertap.log`, `bq24-wondertap-be-only.log` (the 2,990-error
11BE-without-MLO proof), `bq24-wondertap-ndi.log`, `bwonder-s24.log`, plus `SHA256SUMS.txt`,
`VERIFY.txt` and the `*.imports` symbol/CRC dumps.

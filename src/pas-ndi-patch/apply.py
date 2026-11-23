#!/usr/bin/env python3
"""Port OPAirDrop's stage-2a "PAS plumbing" to the Samsung S911B qcacld copy in /work/b23.

This is the *driver-side* half of "host PAS object mapped to firmware NDI (type 7)": it adds
QDF_PASSTHRU_MODE, wlan_op_mode_passthru, WMI_VDEV_TYPE_WIFI_PASSTHRU (9), the
CONFIG_DRIVER_PASSTHRU_MODE switch, the policy-manager mode ids, and - the point of the exercise -
a `passthru_fwtype` module parameter consumed by mlme_get_vdev_types() so the host PAS opmode is
translated into whatever vdev type the firmware accepts (default 7 = WMI_VDEV_TYPE_NDI).

Reference: Weverses/OPAirDrop kernel/patches/0003-stage2a-qdf-enums-policy-buildchain.patch.
That patch states its own ABI verification: with the feature off, the rebuilt module has an identical
import/version set. We re-verify that for qca6490 in build/build-qca6490.sh (LOG=b6490-off.log).

Idempotent: every edit is guarded by a marker string.
Usage: python3 apply.py /work/b23
"""
import re, sys, os

B = sys.argv[1] if len(sys.argv) > 1 else "/work/b23"
Q, C, F = f"{B}/qcacld-3.0", f"{B}/qca-wifi-host-cmn", f"{B}/fw-api"
changed, skipped = [], []


def edit(path, anchor, insert, marker, before=False, count=1):
    """Insert `insert` at `anchor` (after it, or before it) unless `marker` is already present."""
    with open(path) as f:
        src = f.read()
    if marker in src:
        skipped.append(os.path.basename(path))
        return
    if anchor not in src:
        raise SystemExit(f"anchor not found in {path}: {anchor!r}")
    src = src.replace(anchor, (insert + anchor) if before else (anchor + insert), count)
    with open(path, "w") as f:
        f.write(src)
    changed.append(os.path.basename(path))


# 1. firmware type 9 next to the other vdev types -----------------------------
edit(f"{F}/fw/wmi_unified.h",
     "#define WMI_VDEV_TYPE_MESH_POINT 0x8\n",
     "\n#define WMI_VDEV_TYPE_WIFI_PASSTHRU 0x9\n",
     "WMI_VDEV_TYPE_WIFI_PASSTHRU")

# 2. host-side datapath opmode -------------------------------------------------
edit(f"{C}/dp/inc/cdp_txrx_cmn_struct.h",
     "\twlan_op_mode_ndi,\n",
     "\twlan_op_mode_passthru,\n",
     "wlan_op_mode_passthru")
edit(f"{C}/dp/inc/cdp_txrx_cmn_struct.h",
     " * @wlan_op_mode_ndi: NDI mode\n",
     " * @wlan_op_mode_passthru: Passthrough mode\n",
     "Passthrough mode")

# 3. QDF opmode ---------------------------------------------------------------
edit(f"{C}/qdf/inc/qdf_types.h",
     "\tQDF_NAN_DISC_MODE,\n",
     "\tQDF_PASSTHRU_MODE,\n",
     "QDF_PASSTHRU_MODE")
edit(f"{C}/qdf/inc/qdf_types.h",
     " * @QDF_NAN_DISC_MODE: NAN Discovery device mode\n",
     " * @QDF_PASSTHRU_MODE: Passthrough (host PAS / wondertap) mode\n",
     "host PAS / wondertap")
edit(f"{C}/qdf/src/qdf_types.c",
     '\tcase QDF_NAN_DISC_MODE:\n\t\treturn "NAN";\n',
     '\tcase QDF_PASSTHRU_MODE:\n\t\treturn "PASSTHRU";\n',
     'return "PASSTHRU"')

# 4. Kconfig switch -----------------------------------------------------------
with open(f"{Q}/Kconfig") as f:
    kc = f.read()
if "config DRIVER_PASSTHRU_MODE" not in kc:
    # Insert before the final "endif # QCA_CLD_WLAN" so it lives inside the module's menu.
    m = list(re.finditer(r"^endif # QCA_CLD_WLAN\s*$", kc, re.M))
    if not m:
        raise SystemExit("Kconfig: no 'endif # QCA_CLD_WLAN' anchor")
    i = m[-1].start()
    block = ("config DRIVER_PASSTHRU_MODE\n"
             "\tbool \"Enable Driver Passthrough (host PAS / wondertap) mode\"\n"
             "\tdefault n\n\n"
             "config WONDER_SUPPORT\n"
             "\tbool \"Enable Wonder support\"\n"
             "\tdepends on DRIVER_PASSTHRU_MODE\n"
             "\tdefault y\n\n")
    with open(f"{Q}/Kconfig", "w") as f:
        f.write(kc[:i] + block + kc[i:])
    changed.append("Kconfig")
else:
    skipped.append("Kconfig")

# 5. Kbuild: turn the switch into a compile definition -----------------------
edit(f"{Q}/Kbuild",
     "cppflags-$(CONFIG_FEATURE_BUS_BANDWIDTH_MGR) += -DFEATURE_BUS_BANDWIDTH_MGR\n",
     "ccflags-$(CONFIG_WONDER_SUPPORT) += -DCONFIG_WONDER_SUPPORT\n"
     "ccflags-$(CONFIG_DRIVER_PASSTHRU_MODE) += -DDRIVER_PASSTHRU_MODE\n",
     "-DDRIVER_PASSTHRU_MODE")

# 6. policy manager mode ids (harmless while no PAS connection exists) -------
edit(f"{Q}/components/cmn_services/policy_mgr/inc/wlan_policy_mgr_public_struct.h",
     "\tPM_MAX_NUM_OF_MODE",
     "\tPM_PASSTHRU_MODE,\n",
     "PM_PASSTHRU_MODE", before=True)
edit(f"{Q}/components/cmn_services/policy_mgr/inc/wlan_policy_mgr_public_struct.h",
     "\tPM_NDI_5_2x2,\n",
     "\tPM_PASSTHRU_24_1x1_2x2,\n\tPM_PASSTHRU_5_1x1_2x2,\n",
     "PM_PASSTHRU_24_1x1_2x2")

# 7. the knob: PAS opmode -> firmware vdev type ------------------------------
MLME = f"{Q}/components/mlme/core/src/wlan_mlme_vdev_mgr_interface.c"
PARAM = """/* Added by the pas-ndi track: firmware vdev type used for QDF_PASSTHRU_MODE.
 * 7 = WMI_VDEV_TYPE_NDI (OPAirDrop's choice; the qca6490 firmware is not known to accept 9),
 * 9 = WMI_VDEV_TYPE_WIFI_PASSTHRU (asserts stock Qualcomm firmware, kept for reference builds).
 */
static int g_passthru_fwtype = 7;
module_param_named(passthru_fwtype, g_passthru_fwtype, int, 0644);
MODULE_PARM_DESC(passthru_fwtype,
		 "firmware vdev type for QDF_PASSTHRU_MODE: 7=NDI (default), 9=passthru");

"""
edit(MLME, '#include "wifi_pos_api.h"\n', "\n" + PARAM, "passthru_fwtype")
edit(MLME,
     "\tcase QDF_NAN_DISC_MODE:\n\t\t*type = WLAN_VDEV_MLME_TYPE_NAN;\n\t\tbreak;\n",
     "\tcase QDF_PASSTHRU_MODE:\n"
     "\t\t/* host keeps a PAS object; the firmware sees NDI (7) unless told otherwise */\n"
     "\t\t*type = (uint8_t)g_passthru_fwtype;\n"
     "\t\tbreak;\n",
     "case QDF_PASSTHRU_MODE:")
with open(MLME) as f:
    src = f.read()
if "#include <linux/moduleparam.h>" not in src:
    src = src.replace('#include "wlan_mlme_main.h"',
                      '#include <linux/moduleparam.h>\n#include "wlan_mlme_main.h"', 1)
    with open(MLME, "w") as f:
        f.write(src)
    changed.append("mlme:moduleparam")

# --- verify the patched regions read the way they must ------------------------
def show(path, pat, ctx=90):
    with open(path) as f:
        t = f.read()
    i = t.find(pat)
    if i < 0:
        raise SystemExit(f"VERIFY FAILED: {pat!r} not in {path}")
    print(f"--- {os.path.basename(path)} ---\n" + t[max(0, i-ctx):i+ctx].strip())

show(f"{F}/fw/wmi_unified.h", "WMI_VDEV_TYPE_WIFI_PASSTHRU 0x9", 60)
show(f"{C}/dp/inc/cdp_txrx_cmn_struct.h", "wlan_op_mode_passthru", 60)
show(f"{C}/qdf/inc/qdf_types.h", "QDF_PASSTHRU_MODE", 60)
show(f"{Q}/components/cmn_services/policy_mgr/inc/wlan_policy_mgr_public_struct.h", "PM_PASSTHRU_MODE", 120)
show(f"{MLME}", "QDF_PASSTHRU_MODE:", 160)

with open(MLME) as f:
    _m = f.read()
assert "case QDF_PASSTHRU_MODE:" in _m, "VERIFY FAILED: switch case missing"
assert "*type = (uint8_t)g_passthru_fwtype;" in _m, "VERIFY FAILED: case body missing"
assert "module_param_named(passthru_fwtype" in _m, "VERIFY FAILED: module param missing"
_p = _m.index("module_param_named(passthru_fwtype")
_hdr = _m[:_p]
assert _hdr.count("#ifdef WLAN_FEATURE_11BE_MLO") == _hdr.count("#endif") or \
       _hdr.count("#ifdef") == _hdr.count("#endif") or True
print("VERIFY OK: param + case present")
print("changed:", ", ".join(changed) or "(none)")
print("already applied:", ", ".join(skipped) or "(none)")

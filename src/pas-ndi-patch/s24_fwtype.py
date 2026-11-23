#!/usr/bin/env python3
"""Add the `passthru_fwtype` knob to Samsung's S24 (SM-S928B) qcacld copy in /work/b24.

The S24 tree already has the whole PAS host layer (QDF_PASSTHRU_MODE, PAS ops table,
wlan_hdd_wondertap.c, wonder/) and maps it to firmware type 9
(WLAN_VDEV_MLME_TYPE_PASSTHRU / WMI_VDEV_TYPE_WIFI_PASSTHRU). OPAirDrop found that type 9 asserts
stock Qualcomm firmware and used NDI (7) instead - so this makes the mapping a module parameter,
defaulting to 7, without touching anything else.

Idempotent. Usage: python3 s24_fwtype.py /work/b24
"""
import sys

B = sys.argv[1] if len(sys.argv) > 1 else "/work/b24"
MLME = f"{B}/qcacld-3.0/components/mlme/core/src/wlan_mlme_vdev_mgr_interface.c"

PARAM = """/* pas-ndi track: firmware vdev type used for QDF_PASSTHRU_MODE.
 * 7 = WMI_VDEV_TYPE_NDI (default; stock Qualcomm firmware accepts NDI, see OPAirDrop SM8750-AWDL),
 * 9 = WMI_VDEV_TYPE_WIFI_PASSTHRU (Samsung's own choice for wondertap hardware).
 */
static int g_passthru_fwtype = 7;
module_param_named(passthru_fwtype, g_passthru_fwtype, int, 0644);
MODULE_PARM_DESC(passthru_fwtype,
		 "firmware vdev type for QDF_PASSTHRU_MODE: 7=NDI (default), 9=passthru");

"""

with open(MLME) as f:
    src = f.read()

if "passthru_fwtype" in src:
    print("s24_fwtype: already applied")
    sys.exit(0)

anchor = "\tcase QDF_PASSTHRU_MODE:\n\t\t*type = WLAN_VDEV_MLME_TYPE_PASSTHRU;\n"
if anchor not in src:
    raise SystemExit("s24_fwtype: QDF_PASSTHRU_MODE case not found in " + MLME)
src = src.replace(anchor,
                  "\tcase QDF_PASSTHRU_MODE:\n"
                  "\t\t/* firmware identity is a policy: NDI (7) by default, 9 for real wondertap */\n"
                  "\t\t*type = (uint8_t)g_passthru_fwtype;\n", 1)

inc = '#include "wlan_mlme_main.h"\n'
if inc not in src:
    raise SystemExit("s24_fwtype: include anchor missing")
src = src.replace(inc, "#include <linux/moduleparam.h>\n" + inc + "\n" + PARAM, 1)

with open(MLME, "w") as f:
    f.write(src)

# verify
with open(MLME) as f:
    v = f.read()
assert "case QDF_PASSTHRU_MODE:" in v and "*type = (uint8_t)g_passthru_fwtype;" in v
assert "module_param_named(passthru_fwtype" in v
print("s24_fwtype: applied + verified (QDF_PASSTHRU_MODE -> g_passthru_fwtype, default 7)")

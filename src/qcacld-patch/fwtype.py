#!/usr/bin/env python3
# Point the wondertap/passthru vdev at a firmware vdev type the target firmware already knows.
#
# Samsung's S24 driver maps the host PAS mode to WLAN_VDEV_MLME_TYPE_PASSTHRU (= 0x9 =
# WMI_VDEV_TYPE_WIFI_PASSTHRU). OPAirDrop found that asking stock SM8750 firmware for type 9 asserts
# it, and used NDI (0x7) instead while keeping the host-side PAS object. This script flips that single
# mapping, both ways, so the switch is deterministic and idempotent.
#
#   usage: fwtype.py <qcacld-3.0 dir> 7|9
#     7 -> NDI   (WLAN_VDEV_MLME_TYPE_NDI)
#     9 -> PAS   (WLAN_VDEV_MLME_TYPE_PASSTHRU, Samsung's original)
import re, sys

path = sys.argv[1] + "/components/mlme/core/src/wlan_mlme_vdev_mgr_interface.c"
want = {"7": "WLAN_VDEV_MLME_TYPE_NDI", "9": "WLAN_VDEV_MLME_TYPE_PASSTHRU"}[sys.argv[2]]
src = open(path).read()

# only the QDF_PASSTHRU_MODE arm of mlme_get_vdev_types(); the NDI arm below it is left alone
pat = re.compile(r"(case QDF_PASSTHRU_MODE:\s*\n\s*\*type = )(WLAN_VDEV_MLME_TYPE_\w+)(;)")
m = pat.search(src)
if not m:
    sys.exit("fwtype.py: QDF_PASSTHRU_MODE arm not found in " + path)
src = src[:m.start(2)] + want + src[m.end(2):]
open(path, "w").write(src)
print("fwtype: QDF_PASSTHRU_MODE -> %s" % want)

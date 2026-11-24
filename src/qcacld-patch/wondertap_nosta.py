#!/usr/bin/env python3
"""Mosey starts the wondertap with Wi-Fi off, so there is no STA connection for
policy_mgr to update. `__wlan_hdd_set_wondertap_channel()` still calls
`wlan_hdd_change_hw_mode_for_given_chnl()`, which sends a `set dual mac config`
WMI that resets the WCN6855 firmware (MHI RDDM) in that state; the wait then
times out and the cleanup path asserts.

Skip the HW-mode change when the STA connection count is zero and go straight to
`sme_send_channel_change_req()`, which is what actually sets the vdev channel.
(Observed: the NDI vdev create itself is accepted — the firmware only dies on the
dual-mac config.)

Idempotent. Usage: wondertap_nosta.py <qcacld-3.0 dir>
"""
import re
import sys

Q = sys.argv[1] if len(sys.argv) > 1 else "/work/b24k/qcacld-3.0"
F = Q + "/core/hdd/src/wlan_hdd_wondertap.c"
src = open(F).read()

if "S23_NOSTA_SKIP_HWMODE" in src:
    print("wondertap_nosta: already applied")
    sys.exit(0)

pat = re.compile(
    r'\tif \(wlan_hdd_change_hw_mode_for_given_chnl\(adapter, params->freq,\s*\n'
    r'\s*POLICY_MGR_UPDATE_REASON_SET_OPER_CHAN\)\) \{\s*\n'
    r'\s*hdd_err\("Failed to change HW mode"\);\s*\n'
    r'\s*return QDF_STATUS_E_FAILURE;\s*\n'
    r'\s*\}\n'
)

new = (
    '\t/* S23_NOSTA_SKIP_HWMODE: with no STA there is nothing for policy_mgr to\n'
    '\t * update, and the dual-mac config it sends resets the WCN6855 firmware.\n'
    '\t * Set the channel directly instead. */\n'
    '\tif (policy_mgr_mode_specific_connection_count(hdd_ctx->psoc,\n'
    '\t\t\t\t\t\t      PM_STA_MODE, NULL) == 0) {\n'
    '\t\thdd_info("S23_NOSTA_SKIP_HWMODE: no STA, setting channel directly");\n'
    '\t} else if (wlan_hdd_change_hw_mode_for_given_chnl(adapter, params->freq,\n'
    '\t\t\t\t\t\t   POLICY_MGR_UPDATE_REASON_SET_OPER_CHAN)) {\n'
    '\t\thdd_err("Failed to change HW mode");\n'
    '\t\treturn QDF_STATUS_E_FAILURE;\n'
    '\t}\n'
)

src, n = pat.subn(new, src, count=1)
if n != 1:
    sys.exit("wondertap_nosta: HW-mode call not found (source drifted?)")

open(F, "w").write(src)
print("wondertap_nosta: applied (skip hw-mode change when STA count == 0)")

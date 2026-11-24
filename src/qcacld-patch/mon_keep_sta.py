#!/usr/bin/env python3
"""Keep the STA connected when an RX monitor (NL80211_MNTR_FLAG_OTHER_BSS) interface is created.

wlan_hdd_add_monitor_check() (core/hdd/src/wlan_hdd_main.c) disconnects the STA with REASON_UNSPEC_FAILURE whenever
is_rx_mon and a STA connection exists. Module param mon_keep_sta (bool, default 1, 0644) skips that disconnect.
STA+MON concurrency itself is already allowed on this build (ucfg_mlme_is_sta_mon_conc_supported() is true, otherwise
wlan_hdd_cfg80211_add_virtual_intf would have refused the monitor interface).
Idempotent. Usage: mon_keep_sta.py <qcacld-3.0 dir>
"""
import sys

Q = sys.argv[1] if len(sys.argv) > 1 else "/work/b24n/qcacld-3.0"
F = Q + "/core/hdd/src/wlan_hdd_main.c"
s = open(F).read()
if "S23_MONKEEPSTA" in s:
    print("mon_keep_sta: already applied")
    sys.exit(0)
old = "\t\tif (num_open_session) {\n\t\t\t/* Try disconnecting if already in connected state */"
new = "\t\tif (num_open_session && !READ_ONCE(mon_keep_sta)) { /* S23_MONKEEPSTA */\n\t\t\t/* Try disconnecting if already in connected state */"
fn = "QDF_STATUS\nwlan_hdd_add_monitor_check("
if s.count(old) != 1:
    sys.exit("mon_keep_sta: disconnect anchor found %d times" % s.count(old))
i = s.find("wlan_hdd_add_monitor_check(struct hdd_context *hdd_ctx,")
if i < 0:
    sys.exit("mon_keep_sta: function not found")
j = s.rfind("\n\n", 0, i)
param = ("\n/* S23_MONKEEPSTA param */\nstatic bool mon_keep_sta = true;\nmodule_param(mon_keep_sta, bool, 0644);\n"
         "MODULE_PARM_DESC(mon_keep_sta, \"do not disconnect the STA when an RX monitor (OTHER_BSS) interface is added\");\n")
s = s[:j + 1] + param + s[j + 1:]
s = s.replace(old, new)
open(F, "w").write(s)
print("mon_keep_sta: applied")

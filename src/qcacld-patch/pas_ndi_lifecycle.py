#!/usr/bin/env python3
"""Let a host QDF_PASSTHRU_MODE vdev whose *firmware* type is NDI (passthru_fwtype=7) finish START+UP.

Mirrors OPAirDrop (docs/SM8750-AWDL.md 2.2-2.4; kernel/driver/{wma_dev_if,wma_utils,target_if_vdev_mgr_rx_ops}.c).
The S24 code keys everything on iface->type == WMI_VDEV_TYPE_WIFI_PASSTHRU; with fw type NDI none of it
matches, so (seen on the phone) no host self peer exists ("dp_peer_map_ast: Peer is NULL"), the START
response goes down the BSS path ("Failed to get bssid") and the UP never completes. Each hunk adds the
test "opmode == PASSTHRU && fw type == NDI" (s23_pas_ndi). Nothing changes for other vdev types.

wma_dev_if.c   A helper s23_pas_ndi()                             (OPAirDrop opairshare_pas_ndi_peer)
               B wma_vdev_self_peer_delete: self peer removed also for PAS/NDI
               C wma_vdev_delete handler: detach-after-self-peer logic treats PAS/NDI as self-peer vdev
               D wma_vdev_pre_start-ish create path (~3282): create the DEFAULT self peer for PAS/NDI
               E wma_handle_channel_switch_resp: PAS/NDI failure goes to LIM like PASSTHRU
               F wma_vdev_start_resp_handler: PAS/NDI takes the channel-switch-resp branch (no bssid lookup)
               G wma_set_and_update_mac_id: cdp_update_mac_id for PAS/NDI (as MONITOR)
               H wma_vdev_set_... (NDI/IBSS early return): PAS/NDI skips the BSS-only vdev params
wma_utils.c    I wma_mon_mlme_vdev_up_send: module param passthru_ndi_no_up (default 1) -> host-only UP
target_if_vdev_mgr_rx_ops.c
               J start resp: route to the sole pending START/RESTART bit for PASSTHRU vdevs
               K start resp: release START_WAKELOCK / rt lock (no WMI_VDEV_UP is sent to do it)
Not copied (OPAirDrop does not either): 2286 wma_remove_peer type (peer stays NDP), 3686 set_param list,
6562 add_sta oper mode (the self peer is created by D; Apple peers are NAN_DATA peers).

Idempotent. Usage: pas_ndi_lifecycle.py <qcacld-3.0 dir>
"""
import sys

Q = sys.argv[1] if len(sys.argv) > 1 else "/work/b24n/qcacld-3.0"
MARK = "S23_NDILC"


def edit(path, edits):
    s = open(path).read()
    name = path.rsplit("/", 1)[-1]
    if MARK in s:
        print("pas_ndi_lifecycle: %s already patched" % name)
        return
    for tag, old, new in edits:
        if s.count(old) != 1:
            sys.exit("pas_ndi_lifecycle: hunk %s: anchor found %d times in %s (source drifted?)"
                     % (tag, s.count(old), name))
        s = s.replace(old, new)
    open(path, "w").write(s)
    print("pas_ndi_lifecycle: patched %s (%d hunks)" % (name, len(edits)))


H = "/* S23_NDILC */"
SP = "s23_pas_ndi"

edit(Q + "/core/wma/src/wma_dev_if.c", [
    ("A", "static QDF_STATUS\nwma_vdev_self_peer_delete(tp_wma_handle wma_handle,",
     H + "\n/* host PAS vdev running on an NDI firmware vdev */\n"
     "static inline bool s23_pas_ndi(struct wlan_objmgr_vdev *vdev, uint32_t type)\n{\n"
     "\treturn vdev && type == WMI_VDEV_TYPE_NDI &&\n"
     "\t       wlan_vdev_mlme_get_opmode(vdev) == QDF_PASSTHRU_MODE;\n}\n\n"
     "static QDF_STATUS\nwma_vdev_self_peer_delete(tp_wma_handle wma_handle,"),
    ("B", "\tif (mlme_vdev_uses_self_peer(iface->type, iface->sub_type)) {\n\t\tstatus = wma_self_peer_remove",
     "\tif (mlme_vdev_uses_self_peer(iface->type, iface->sub_type) ||\n"
     "\t    s23_pas_ndi(iface->vdev, iface->type)) {\n\t\tstatus = wma_self_peer_remove"),
    ("C", "\tif (!mlme_vdev_uses_self_peer(iface->type, iface->sub_type) ||\n\t    !wmi_service_enabled(wma_handle->wmi_handle,",
     "\tif (!(mlme_vdev_uses_self_peer(iface->type, iface->sub_type) ||\n"
     "\t      s23_pas_ndi(iface->vdev, iface->type)) ||\n\t    !wmi_service_enabled(wma_handle->wmi_handle,"),
    ("D", "\tif (mlme_vdev_uses_self_peer(vdev_mlme->mgmt.generic.type,\n\t\t\t\t     vdev_mlme->mgmt.generic.subtype)) {\n\t\tstatus = wma_create_peer(",
     "\tif (s23_pas_ndi(vdev, vdev_mlme->mgmt.generic.type) ||\n"
     "\t    mlme_vdev_uses_self_peer(vdev_mlme->mgmt.generic.type,\n\t\t\t\t     vdev_mlme->mgmt.generic.subtype)) {\n\t\tstatus = wma_create_peer("),
    ("E", "\t     iface->type == WMI_VDEV_TYPE_WIFI_PASSTHRU ||\n\t     wma_is_vdev_in_ap_mode(wma, rsp->vdev_id) ||",
     "\t     iface->type == WMI_VDEV_TYPE_WIFI_PASSTHRU ||\n\t     s23_pas_ndi(iface->vdev, iface->type) ||\n\t     wma_is_vdev_in_ap_mode(wma, rsp->vdev_id) ||"),
    ("F", "\t    iface->type == WMI_VDEV_TYPE_WIFI_PASSTHRU ||\n\t    (iface->type == WMI_VDEV_TYPE_STA &&",
     "\t    iface->type == WMI_VDEV_TYPE_WIFI_PASSTHRU ||\n\t    s23_pas_ndi(iface->vdev, iface->type) ||\n\t    (iface->type == WMI_VDEV_TYPE_STA &&"),
    ("G", "\t    wma->interfaces[rsp->vdev_id].type ==\n\t    WMI_VDEV_TYPE_MONITOR)\n\t\tcdp_update_mac_id(",
     "\t    wma->interfaces[rsp->vdev_id].type ==\n\t    WMI_VDEV_TYPE_MONITOR ||\n"
     "\t    s23_pas_ndi(wma->interfaces[rsp->vdev_id].vdev,\n\t\t\twma->interfaces[rsp->vdev_id].type))\n\t\tcdp_update_mac_id("),
    ("H", "\tif (wlan_vdev_mlme_get_opmode(vdev) == QDF_NDI_MODE ||\n\t    wlan_vdev_mlme_get_opmode(vdev) == QDF_IBSS_MODE) {\n\t\t/* Initialize protection mode",
     "\tif (wlan_vdev_mlme_get_opmode(vdev) == QDF_NDI_MODE ||\n\t    s23_pas_ndi(vdev, intr->type) ||\n\t    wlan_vdev_mlme_get_opmode(vdev) == QDF_IBSS_MODE) {\n\t\t/* Initialize protection mode"),
])

# I: host-only UP
p = Q + "/core/wma/src/wma_utils.c"
s = open(p).read()
if MARK in s:
    print("pas_ndi_lifecycle: wma_utils.c already patched")
else:
    fn = s.find("QDF_STATUS wma_mon_mlme_vdev_up_send(")
    a = s.find("\tvdev_mlme->proto.sta.assoc_id = 0;\n", fn)
    if fn < 0 or a < 0 or a - fn > 800:
        sys.exit("pas_ndi_lifecycle: hunk I anchor not found (source drifted?)")
    s = (s[:fn] + H + "\n#include <linux/moduleparam.h>\n"
         "static bool passthru_ndi_no_up = true;\nmodule_param(passthru_ndi_no_up, bool, 0444);\n"
         "MODULE_PARM_DESC(passthru_ndi_no_up, \"PAS vdev on an NDI firmware vdev: host-only UP, send no WMI_VDEV_UP (default 1)\");\n\n"
         + s[fn:a]
         + "\tif (passthru_ndi_no_up && iface->type == WMI_VDEV_TYPE_NDI &&\n"
           "\t    wlan_vdev_mlme_get_opmode(vdev_mlme->vdev) == QDF_PASSTHRU_MODE) {\n"
           "\t\t/* normal NDI's lim_ap_mlme_vdev_up_send also sends no UP */\n"
           "\t\twma_info(\"S23 PAS/NDI host-only UP vdev %u, no WMI_VDEV_UP\", vdev_id);\n"
           "\t\treturn QDF_STATUS_SUCCESS;\n\t}\n"
         + s[a:])
    open(p, "w").write(s)
    print("pas_ndi_lifecycle: patched wma_utils.c (1 hunk)")

edit(Q + "/../qca-wifi-host-cmn/target_if/mlme/vdev_mgr/src/target_if_vdev_mgr_rx_ops.c", [
    ("J", "\twlan_objmgr_vdev_release_ref(vdev, WLAN_VDEV_TARGET_IF_ID);\n\n\tif (vdev_start_resp.resp_type == WMI_HOST_VDEV_RESTART_RESP_EVENT) {",
     "\twlan_objmgr_vdev_release_ref(vdev, WLAN_VDEV_TARGET_IF_ID);\n\n" + H + "\n#ifdef DRIVER_PASSTHRU_MODE\n"
     "\tif (mode == QDF_PASSTHRU_MODE) {\n"
     "\t\tbool start_pending = qdf_atomic_test_bit(START_RESPONSE_BIT, &vdev_rsp->rsp_status);\n"
     "\t\tbool restart_pending = qdf_atomic_test_bit(RESTART_RESPONSE_BIT, &vdev_rsp->rsp_status);\n"
     "\t\tuint32_t raw_type = vdev_start_resp.resp_type;\n\n"
     "\t\t/* PAS/NDI firmware classifies START vs RESTART differently: match the sole pending one */\n"
     "\t\tif (start_pending != restart_pending &&\n"
     "\t\t    (raw_type == WMI_HOST_VDEV_START_RESP_EVENT ||\n"
     "\t\t     raw_type == WMI_HOST_VDEV_RESTART_RESP_EVENT))\n"
     "\t\t\tvdev_start_resp.resp_type = restart_pending ?\n"
     "\t\t\t\tWMI_HOST_VDEV_RESTART_RESP_EVENT : WMI_HOST_VDEV_START_RESP_EVENT;\n"
     "\t\tmlme_info(\"S23 PAS rsp: vdev=%u raw=%u routed=%u status=%u start_pending=%u restart_pending=%u\",\n"
     "\t\t\t  vdev_id, raw_type, vdev_start_resp.resp_type, vdev_start_resp.status,\n"
     "\t\t\t  start_pending, restart_pending);\n\t}\n#endif\n"
     "\tif (vdev_start_resp.resp_type == WMI_HOST_VDEV_RESTART_RESP_EVENT) {"),
    ("K", "\tstatus = rx_ops->vdev_mgr_start_response(psoc, &vdev_start_resp);\n\nerr:\n\treturn qdf_status_to_os_return(status);\n}\n\nstatic int target_if_vdev_mgr_stop_response_handler(",
     "#ifdef DRIVER_PASSTHRU_MODE\n\tif (mode == QDF_PASSTHRU_MODE) {\n"
     "\t\t/* host-only UP sends no WMI_VDEV_UP, which is what normally releases these */\n"
     "\t\ttarget_if_wake_lock_timeout_release(psoc, START_WAKELOCK);\n"
     "\t\ttarget_if_release_vdev_cmd_rt_lock(psoc, vdev_id);\n\t}\n#endif\n"
     "\tstatus = rx_ops->vdev_mgr_start_response(psoc, &vdev_start_resp);\n\nerr:\n\treturn qdf_status_to_os_return(status);\n}\n\nstatic int target_if_vdev_mgr_stop_response_handler("),
])

#!/usr/bin/env python3
"""Build Samsung's S24 Wondertap/PAS host layer WITHOUT CONFIG_WLAN_FEATURE_11BE/_MLO.

Cause (measured, see docs/inbound/s24-wondertap.md 4.2a): with 11BE off the PAS code still compiles
(`DRIVER_PASSTHRU_MODE`) but three things it uses are only *declared* inside 11BE/MLO blocks. That is
all that breaks (6 errors, 3 sites). The definitions are not 11BE-guarded, so this only restores the
declarations / stubs; no behaviour is changed for a build that has 11BE+MLO on.

  0. lim_utils.c: the two definitions are inside an enclosing `#ifdef WLAN_FEATURE_11BE` (opened far
     above them) -> close that guard before the DRIVER_PASSTHRU_MODE block and reopen it after.
  1. lim_utils.h: lim_update_passthru_config() / lim_passthru_mlme_vdev_disconnect_peers() are
     declared inside `#ifdef WLAN_FEATURE_11BE` -> declare them again when 11BE is off.
  2. wlan_hdd_wondertap.c: policy_mgr_get_ml_sta_info_psoc / _sta_ml_link_enable_allowed /
     _mlo_sta_set_link only exist with MLO. They are reached only when
     policy_mgr_is_mlo_sta_present() (false without MLO) -> no-op macros.

Why: the 11BE+MLO build made every STA connect on the phone crash the WCN6855 firmware (same
cmnos_thread.c assert as every Wondertap start), while the 11AX-only control driver connects fine.

Idempotent. Usage: wt_no11be.py <qcacld-3.0 dir>
"""
import sys

Q = sys.argv[1] if len(sys.argv) > 1 else "/work/b24n/qcacld-3.0"
MARK = "S23_NO11BE"


def patch(path, anchor, add, where):
    s = open(path).read()
    if MARK in s:
        print("wt_no11be: %s already patched" % path.rsplit("/", 1)[-1])
        return
    i = s.rfind(anchor) if where == "before_last" else s.find(anchor)
    if i < 0:
        sys.exit("wt_no11be: anchor %r not found in %s (source drifted?)" % (anchor, path))
    if where == "after":
        i += len(anchor)
    open(path, "w").write(s[:i] + add + s[i:])
    print("wt_no11be: patched", path.rsplit("/", 1)[-1])


def split_guard(path):
    s = open(path).read()
    name = path.rsplit("/", 1)[-1]
    if "S23_NO11BE: PAS block" not in s:
        a = s.find("\n#ifdef DRIVER_PASSTHRU_MODE\nQDF_STATUS\nlim_passthru_mlme_vdev_disconnect_peers(")
        b = s.find("\n}\n#endif\n", s.find("\nvoid lim_update_passthru_config(", a)) if a >= 0 else -1
        if a < 0 or b < 0:
            sys.exit("wt_no11be: PAS block not found in lim_utils.c (source drifted?)")
        b += len("\n}\n#endif\n")
        s = (s[:a] + "\n#endif /* S23_NO11BE: PAS block must exist without 11BE */" + s[a:b]
             + "#ifdef WLAN_FEATURE_11BE /* S23_NO11BE: reopen */\n" + s[b:])
        print("wt_no11be: split 11BE guard in", name)
    if "S23_NO11BE_EHT" not in s:
        # tAddStaParams::eht_capable only exists with 11BE; the PAS peer is never EHT.
        # Only touch the lim_update_passthru_config() body (the same line occurs in 11BE-only code).
        f = s.find("\nvoid lim_update_passthru_config(")
        e = s.find("\n}\n", f)
        o1 = "\tadd_sta_params->eht_capable = 0;\n"
        o2 = "\t\t add_sta_params->eht_capable, add_sta_params->he_capable,"
        body = s[f:e]
        if f < 0 or o1 not in body or o2 not in body:
            sys.exit("wt_no11be: eht_capable uses not found in lim_update_passthru_config (source drifted?)")
        body = body.replace(o1, "#ifdef WLAN_FEATURE_11BE /* S23_NO11BE_EHT */\n" + o1 + "#endif\n", 1)
        body = body.replace(o2, "\t\t 0, add_sta_params->he_capable,", 1)
        s = s[:f] + body + s[e:]
        print("wt_no11be: dropped eht_capable use in", name)
    open(path, "w").write(s)


split_guard(Q + "/core/mac/src/pe/lim/lim_utils.c")
patch(Q + "/core/mac/src/pe/lim/lim_utils.h", "#endif /* __LIM_UTILS_H */", """/* S23_NO11BE: the PAS declarations above sit inside #ifdef WLAN_FEATURE_11BE; the definitions
 * (lim_utils.c) are only guarded by DRIVER_PASSTHRU_MODE. */
#if defined(DRIVER_PASSTHRU_MODE) && !defined(WLAN_FEATURE_11BE)
void lim_update_passthru_config(struct mac_context *mac,
				tpAddStaParams add_sta_params,
				tpDphHashNode sta_ds,
				struct pe_session *session_entry);
QDF_STATUS
lim_passthru_mlme_vdev_disconnect_peers(struct vdev_mlme_obj *vdev_mlme,
					uint16_t data_len, void *data);
#endif

""", "before_last")

patch(Q + "/core/hdd/src/wlan_hdd_wondertap.c", "#include <wlan_hdd_wondertap.h>\n", """
/* S23_NO11BE: ML-STA helpers exist only with WLAN_FEATURE_11BE_MLO; every caller is behind
 * policy_mgr_is_mlo_sta_present(), which is false without MLO. */
#ifndef WLAN_FEATURE_11BE_MLO
#define policy_mgr_get_ml_sta_info_psoc(psoc, n_ml, n_dis, vdevs, freqs, ...) \\
	({ (void)(vdevs); (void)(freqs); *(n_ml) = 0; *(n_dis) = 0; QDF_STATUS_SUCCESS; })
#define policy_mgr_sta_ml_link_enable_allowed(...) (false)
#define policy_mgr_mlo_sta_set_link(...) QDF_STATUS_SUCCESS
#endif
""", "after")

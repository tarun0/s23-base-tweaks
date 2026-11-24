#!/usr/bin/env python3
"""RX MAC filter for the PAS/NDI wondertap vdev (OPAirDrop M7, docs/SM8750-AWDL.md 4.2).

Sends WMI_VDEV_ADD_MAC_ADDR_TO_RX_FILTER_CMDID (wmi_unified_set_mac_addr_rx_filter, enable=1) for the vdev's own
MAC on the current frequency so the hardware ACKs unicast frames addressed to it. Soft-fail everywhere:
errors are only logged and counted. The command has no WMI service bit in this tree, so there is nothing to test
before sending; look for the status event instead (S23RXF logs, param passthru_rx_filter_state).

  wma_data.c (appended)   s23_pas_rx_filter_set(vdev_id, freq) / _clear() / s23_pas_rx_filter_reply()
                          params: passthru_rx_filter (bool, default 1, 0644), passthru_rx_filter_state (ro)
  wlan_hdd_wondertap.c    __wlan_hdd_set_wondertap_channel: after the vdev is UP on the new channel -> set
                          (start and every channel change; a changed freq first clears the old one)
                          wlan_hdd_wondertap_deinit: clear right after the rawtx drain
  target_if_p2p.c         WMI_VDEV_ADD_MACADDR_RX_FILTER_STATUS event: our reply is consumed first
                          (status 1=success, 0=rejected, as OPAirDrop); others go on to the P2P handler
Idempotent. Usage: pas_ndi_rxfilter.py <qcacld-3.0 dir>
"""
import sys

Q = sys.argv[1] if len(sys.argv) > 1 else "/work/b24n/qcacld-3.0"
MARK = "S23_RXF"

C = r'''
/* S23_RXF: native RX MAC filter for the PAS/NDI vdev (see src/qcacld-patch/pas_ndi_rxfilter.py) */
#include "wlan_vdev_mgr_tgt_if_tx_defs.h"

static bool passthru_rx_filter = true;
module_param(passthru_rx_filter, bool, 0644);
MODULE_PARM_DESC(passthru_rx_filter, "PAS vdev on NDI fw: add the vdev MAC to the firmware RX filter on up/channel change (1)");

static DEFINE_SPINLOCK(s23_rxf_lock);
static bool s23_rxf_armed;
static uint8_t s23_rxf_id = 0xff;
static uint32_t s23_rxf_freq;
static uint8_t s23_rxf_mac[QDF_MAC_ADDR_SIZE];
static int s23_rxf_last_reply = -1;
static unsigned int s23_rxf_expect, s23_rxf_submits, s23_rxf_errors, s23_rxf_replies;

static int s23_rxf_state_get(char *buf, const struct kernel_param *kp)
{
	unsigned long flags;
	int n;

	spin_lock_irqsave(&s23_rxf_lock, flags);
	n = scnprintf(buf, PAGE_SIZE,
		      "armed=%u vdev=%u freq=%u last_reply=%d (1=ok 0=rejected -1=none) submits=%u send_errors=%u replies=%u pending=%u\n",
		      s23_rxf_armed, s23_rxf_id, s23_rxf_freq, s23_rxf_last_reply, s23_rxf_submits,
		      s23_rxf_errors, s23_rxf_replies, s23_rxf_expect);
	spin_unlock_irqrestore(&s23_rxf_lock, flags);
	return n;
}
static const struct kernel_param_ops s23_rxf_state_ops = { .get = s23_rxf_state_get };
module_param_cb(passthru_rx_filter_state, &s23_rxf_state_ops, NULL, 0444);

static void s23_rxf_send(uint8_t id, const uint8_t *mac, uint32_t freq, bool set)
{
	tp_wma_handle wma = cds_get_context(QDF_MODULE_ID_WMA);
	struct set_rx_mac_filter param = {0};
	QDF_STATUS status;
	unsigned long flags;

	if (!wma)
		return;
	param.vdev_id = id;
	param.freq = freq;
	qdf_mem_copy(param.mac, mac, QDF_MAC_ADDR_SIZE);
	param.set = set;
	status = wmi_unified_set_mac_addr_rx_filter(wma->wmi_handle, &param);
	pr_info("S23RXF: %s vdev=%u freq=%u mac=%pM status=%d\n", set ? "set" : "clear", id, freq, param.mac, status);
	spin_lock_irqsave(&s23_rxf_lock, flags);
	s23_rxf_submits++;
	if (QDF_IS_STATUS_ERROR(status))
		s23_rxf_errors++;
	else
		s23_rxf_expect++;
	spin_unlock_irqrestore(&s23_rxf_lock, flags);
}

void s23_pas_rx_filter_set(uint8_t id, uint32_t freq);
void s23_pas_rx_filter_set(uint8_t id, uint32_t freq)
{
	tp_wma_handle wma = cds_get_context(QDF_MODULE_ID_WMA);
	struct wlan_objmgr_vdev *vdev;
	uint8_t mac[QDF_MAC_ADDR_SIZE];
	unsigned long flags;
	bool had;
	uint32_t old;

	if (!READ_ONCE(passthru_rx_filter) || !wma || id >= wma->max_bssid || !freq)
		return;
	vdev = wma->interfaces[id].vdev;
	if (!vdev || wma->interfaces[id].type != WMI_VDEV_TYPE_NDI ||
	    wlan_vdev_mlme_get_opmode(vdev) != QDF_PASSTHRU_MODE)
		return;
	qdf_mem_copy(mac, wlan_vdev_mlme_get_macaddr(vdev), sizeof(mac));
	spin_lock_irqsave(&s23_rxf_lock, flags);
	had = s23_rxf_armed && s23_rxf_id == id;
	old = s23_rxf_freq;
	spin_unlock_irqrestore(&s23_rxf_lock, flags);
	if (had && old == freq)
		return;
	if (had)
		s23_rxf_send(id, mac, old, false);
	s23_rxf_send(id, mac, freq, true);
	spin_lock_irqsave(&s23_rxf_lock, flags);
	s23_rxf_armed = true;
	s23_rxf_id = id;
	s23_rxf_freq = freq;
	qdf_mem_copy(s23_rxf_mac, mac, sizeof(mac));
	spin_unlock_irqrestore(&s23_rxf_lock, flags);
}

void s23_pas_rx_filter_clear(void);
void s23_pas_rx_filter_clear(void)
{
	unsigned long flags;
	uint8_t id, mac[QDF_MAC_ADDR_SIZE];
	uint32_t freq;
	bool armed;

	spin_lock_irqsave(&s23_rxf_lock, flags);
	armed = s23_rxf_armed;
	id = s23_rxf_id;
	freq = s23_rxf_freq;
	qdf_mem_copy(mac, s23_rxf_mac, sizeof(mac));
	s23_rxf_armed = false;
	spin_unlock_irqrestore(&s23_rxf_lock, flags);
	if (armed)
		s23_rxf_send(id, mac, freq, false);
}

/* true = this status event answered one of our commands (1=success, 0=rejected) */
bool s23_pas_rx_filter_reply(struct wlan_objmgr_psoc *psoc, uint32_t id, uint32_t status);
bool s23_pas_rx_filter_reply(struct wlan_objmgr_psoc *psoc, uint32_t id, uint32_t status)
{
	unsigned long flags;
	bool owned;

	spin_lock_irqsave(&s23_rxf_lock, flags);
	owned = s23_rxf_expect && id == s23_rxf_id;
	if (owned) {
		s23_rxf_expect--;
		s23_rxf_replies++;
		s23_rxf_last_reply = status;
	}
	spin_unlock_irqrestore(&s23_rxf_lock, flags);
	if (owned)
		pr_info("S23RXF: reply vdev=%u status=%u (1=success, 0=rejected)\n", id, status);
	return owned;
}
'''


def sub(s, old, new):
    if s.count(old) != 1:
        sys.exit("pas_ndi_rxfilter: anchor found %d times: %r" % (s.count(old), old[:70]))
    return s.replace(old, new)


def patch(path, fn):
    s = open(path).read()
    if MARK in s:
        print("pas_ndi_rxfilter: %s already patched" % path.rsplit("/", 1)[-1])
        return
    open(path, "w").write(fn(s))
    print("pas_ndi_rxfilter: patched", path.rsplit("/", 1)[-1])


def hdd(s):
    s = sub(s, "void s23_pas_rawtx_stop(void);\n",
            "void s23_pas_rawtx_stop(void);\nvoid s23_pas_rx_filter_set(uint8_t id, uint32_t freq); /* S23_RXF */\nvoid s23_pas_rx_filter_clear(void);\n")
    s = sub(s, "\t\t\t\t\tCDP_VDEV_SET_PASSTHRU_FREQ, val);\n",
            "\t\t\t\t\tCDP_VDEV_SET_PASSTHRU_FREQ, val);\n\t\ts23_pas_rx_filter_set(adapter->deflink->vdev_id, params->freq);\n")
    return sub(s, "\ts23_pas_rawtx_stop();\n", "\ts23_pas_rawtx_stop();\n\ts23_pas_rx_filter_clear();\n")


def p2p(s):
    s = sub(s, "\tp2p_rx_ops = target_if_psoc_get_p2p_rx_ops(psoc);\n\tif (p2p_rx_ops && p2p_rx_ops->add_mac_addr_filter_evt_handler)",
            "\t/* S23_RXF */\n\tif (s23_pas_rx_filter_reply(psoc, event_info.vdev_id, event_info.status))\n\t\treturn 0;\n"
            "\tp2p_rx_ops = target_if_psoc_get_p2p_rx_ops(psoc);\n\tif (p2p_rx_ops && p2p_rx_ops->add_mac_addr_filter_evt_handler)")
    return sub(s, "static int target_p2p_mac_rx_filter_event_handler(",
               "bool s23_pas_rx_filter_reply(struct wlan_objmgr_psoc *psoc, uint32_t id, uint32_t status);\n"
               "static int target_p2p_mac_rx_filter_event_handler(")


p = Q + "/core/wma/src/wma_data.c"
s = open(p).read()
if MARK in s:
    print("pas_ndi_rxfilter: wma_data.c already patched")
else:
    open(p, "w").write(s + C)
    print("pas_ndi_rxfilter: patched wma_data.c")
patch(Q + "/core/hdd/src/wlan_hdd_wondertap.c", hdd)
patch(Q + "/components/target_if/p2p/src/target_if_p2p.c", p2p)

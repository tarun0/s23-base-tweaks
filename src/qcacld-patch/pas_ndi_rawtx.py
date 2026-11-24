#!/usr/bin/env python3
"""TX bridge for a host QDF_PASSTHRU_MODE vdev whose firmware type is NDI (minimal port of OPAirDrop's
opairshare_pas_mgmt_xmit(); docs/SM8750-AWDL.md 3.1-3.3).

Why: the Samsung PAS TX op (hdd_hard_start_xmit_passthru -> ucfg_dp_start_xmit -> dp/HTT "passthru" TX)
assumes a firmware PAS vdev. With an NDI firmware vdev the frames leave the host (tx counters rise) but
never go out as valid AWDL. OPAirDrop sends the complete 802.11 frame through the native
mgmt_txrx/WMI mgmt-TX path instead, with explicit TX params.

Frame format seen at the TX entry: what wonder.ko's mac80211 TX hands to dev_queue_xmit() = radiotap
header + full 802.11 frame. The radiotap header is stripped (version 0, little-endian length at +2).

Hunks
  wma_data.c       (appended) s23_pas_rawtx_xmit()/s23_pas_rawtx_stop(): queue + worker; per frame
                   cds_packet_alloc, copy 802.11 bytes, struct wmi_mgmt_params{tx_params_valid=true,
                   6 Mbps OFDM via wma_update_tx_send_params(RATEID_6MBPS), bw_mask=BIT(2) (20 MHz),
                   retry_limit, frame_type = MGMT(0) or DATA(1 for QoS data)}, then
                   wlan_mgmt_txrx_mgmt_frame_tx(self_peer, ..., NULL, s23_pas_rawtx_comp,
                   WLAN_UMAC_COMP_MLME, &mgmt). Completion cb frees the cds buffer.
                   module params: passthru_rawtx (default 1), read-only counters
                   passthru_rawtx_{queued,sent,failed,completed,dropped}
  wlan_hdd_tx_rx.c hdd_hard_start_xmit_passthru: try s23_pas_rawtx_xmit() first; fall through to the
                   old ucfg_dp_start_xmit path when it returns false
  wlan_hdd_wondertap.c wlan_hdd_wondertap_deinit: s23_pas_rawtx_stop() (drain worker) after dev_close()

Idempotent. Usage: pas_ndi_rawtx.py <qcacld-3.0 dir>
"""
import sys

Q = sys.argv[1] if len(sys.argv) > 1 else "/work/b24n/qcacld-3.0"
MARK = "S23_RAWTX"

C = r'''
/* S23_RAWTX: PAS-host/NDI-firmware raw TX bridge (see src/qcacld-patch/pas_ndi_rawtx.py) */
#include <linux/moduleparam.h>
#include <linux/workqueue.h>
#include <linux/skbuff.h>
#include "wlan_utility.h"

static bool passthru_rawtx = true;
module_param(passthru_rawtx, bool, 0644);
MODULE_PARM_DESC(passthru_rawtx, "PAS vdev on NDI fw: send TX through mgmt_txrx/WMI (1) or the old DP/HTT path (0)");

static atomic64_t s23_rawtx_queued = ATOMIC64_INIT(0);
static atomic64_t s23_rawtx_sent = ATOMIC64_INIT(0);
static atomic64_t s23_rawtx_failed = ATOMIC64_INIT(0);
static atomic64_t s23_rawtx_completed = ATOMIC64_INIT(0);
static atomic64_t s23_rawtx_dropped = ATOMIC64_INIT(0);

static int s23_rawtx_cnt_get(char *buf, const struct kernel_param *kp)
{
	return scnprintf(buf, PAGE_SIZE, "%lld\n", (long long)atomic64_read(kp->arg));
}
static const struct kernel_param_ops s23_rawtx_cnt_ops = { .get = s23_rawtx_cnt_get };
module_param_cb(passthru_rawtx_queued, &s23_rawtx_cnt_ops, &s23_rawtx_queued, 0444);
module_param_cb(passthru_rawtx_sent, &s23_rawtx_cnt_ops, &s23_rawtx_sent, 0444);
module_param_cb(passthru_rawtx_failed, &s23_rawtx_cnt_ops, &s23_rawtx_failed, 0444);
module_param_cb(passthru_rawtx_completed, &s23_rawtx_cnt_ops, &s23_rawtx_completed, 0444);
module_param_cb(passthru_rawtx_dropped, &s23_rawtx_cnt_ops, &s23_rawtx_dropped, 0444);

#define S23_RAWTX_QMAX 256

struct s23_rawtx_item {
	struct list_head list;
	struct sk_buff *skb;
	struct wlan_objmgr_vdev *vdev;	/* holds a WLAN_MGMT_NB_ID ref */
	unsigned int rtlen;
};

static DEFINE_SPINLOCK(s23_rawtx_lock);
static LIST_HEAD(s23_rawtx_queue);
static unsigned int s23_rawtx_qlen;
static void s23_rawtx_worker(struct work_struct *work);
static DECLARE_WORK(s23_rawtx_work, s23_rawtx_worker);

static QDF_STATUS s23_rawtx_comp(void *context, qdf_nbuf_t buf, uint32_t status, void *params)
{
	atomic64_inc(&s23_rawtx_completed);
	pr_info_ratelimited("S23RAWTX: comp status=%u len=%u\n", status, (unsigned int)qdf_nbuf_len(buf));
	cds_packet_free(buf);
	return QDF_STATUS_SUCCESS;
}

static void s23_rawtx_worker(struct work_struct *work)
{
	static const uint8_t awdl_llc[8] = {0xaa, 0xaa, 0x03, 0x00, 0x17, 0xf2, 0x08, 0x00};
	struct s23_rawtx_item *item;
	struct wlan_objmgr_peer *peer;
	struct wmi_mgmt_params mgmt;
	struct wlan_channel *chan;
	tp_wma_handle wma;
	qdf_nbuf_t buf;
	uint8_t *data;
	unsigned long flags;
	unsigned int len;
	uint8_t id;
	bool is_data;
	QDF_STATUS status;

	for (;;) {
		spin_lock_irqsave(&s23_rawtx_lock, flags);
		if (list_empty(&s23_rawtx_queue)) {
			spin_unlock_irqrestore(&s23_rawtx_lock, flags);
			return;
		}
		item = list_first_entry(&s23_rawtx_queue, struct s23_rawtx_item, list);
		list_del(&item->list);
		s23_rawtx_qlen--;
		spin_unlock_irqrestore(&s23_rawtx_lock, flags);

		wma = cds_get_context(QDF_MODULE_ID_WMA);
		id = wlan_vdev_get_id(item->vdev);
		if (!wma || id >= wma->max_bssid || wma->interfaces[id].vdev != item->vdev ||
		    wma->interfaces[id].type != WMI_VDEV_TYPE_NDI || cds_is_driver_recovering() ||
		    !wmi_service_enabled(wma->wmi_handle, wmi_service_mgmt_tx_wmi))
			goto drop;
		len = item->skb->len - item->rtlen;
		if (QDF_IS_STATUS_ERROR(cds_packet_alloc(len, (void **)&data, (void **)&buf)))
			goto drop;
		if (skb_copy_bits(item->skb, item->rtlen, data, len)) {
			cds_packet_free(buf);
			goto drop;
		}
		is_data = data[0] == 0x88 && data[1] == 0;
		if (is_data && qdf_mem_cmp(data + 26, awdl_llc, sizeof(awdl_llc))) {
			cds_packet_free(buf);
			goto drop;
		}
		/* send on the self peer of THIS vdev (created by pas_ndi_lifecycle.py) */
		peer = wlan_objmgr_get_peer(wma->psoc, wlan_objmgr_pdev_get_pdev_id(wma->pdev),
					    wlan_vdev_mlme_get_macaddr(item->vdev), WLAN_MGMT_NB_ID);
		if (!peer || wlan_peer_get_vdev(peer) != item->vdev) {
			if (peer)
				wlan_objmgr_peer_release_ref(peer, WLAN_MGMT_NB_ID);
			pr_info_ratelimited("S23RAWTX: no self peer vdev=%u\n", id);
			cds_packet_free(buf);
			goto drop;
		}
		chan = wlan_vdev_get_active_channel(item->vdev);
		qdf_mem_zero(&mgmt, sizeof(mgmt));
		mgmt.tx_frame = buf;
		mgmt.frm_len = len;
		mgmt.vdev_id = id;
		mgmt.pdata = data;
		/* like OPAirDrop: explicit channel for action frames, home channel otherwise */
		mgmt.chanfreq = (data[0] == 0xd0 && chan) ? chan->ch_freq : 0;
		mgmt.qdf_ctx = cds_get_context(QDF_MODULE_ID_QDF_DEVICE);
		mgmt.use_6mbps = chan && chan->ch_freq > 3000;
		mgmt.tx_type = GENERIC_NODOWLOAD_ACK_COMP_INDEX;
		mgmt.tx_params_valid = true;
		wma_update_tx_send_params(&mgmt.tx_param, RATEID_6MBPS);	/* legacy OFDM 6 Mbps, frame_type=MGMT */
		mgmt.tx_param.bw_mask = BIT(2);					/* 20 MHz */
		mgmt.tx_param.retry_limit = (data[4] & 1) ? 1 : 3;		/* addr1 group bit: broadcast/multicast */
		if (is_data)
			mgmt.tx_param.frame_type = WMA_TX_SEND_DATA_TYPE;
		pr_info_ratelimited("S23RAWTX: send vdev=%u freq=%u fc=%02x%02x len=%u ftype=%u\n", id,
				    mgmt.chanfreq, data[1], data[0], len, mgmt.tx_param.frame_type);
		status = wlan_mgmt_txrx_mgmt_frame_tx(peer, wma->mac_context, buf, NULL, s23_rawtx_comp,
						      WLAN_UMAC_COMP_MLME, &mgmt);
		wlan_objmgr_peer_release_ref(peer, WLAN_MGMT_NB_ID);
		if (QDF_IS_STATUS_ERROR(status)) {
			/* on failure the framework did not take buf */
			atomic64_inc(&s23_rawtx_failed);
			pr_info_ratelimited("S23RAWTX: tx failed status=%d\n", status);
			cds_packet_free(buf);
			goto done;
		}
		atomic64_inc(&s23_rawtx_sent);
		goto done;
drop:
		atomic64_inc(&s23_rawtx_dropped);
done:
		dev_kfree_skb_any(item->skb);
		wlan_objmgr_vdev_release_ref(item->vdev, WLAN_MGMT_NB_ID);
		kfree(item);
	}
}

/* true = skb consumed; false = caller keeps the old DP/HTT path */
bool s23_pas_rawtx_xmit(struct sk_buff *skb, struct wlan_objmgr_vdev *vdev);
bool s23_pas_rawtx_xmit(struct sk_buff *skb, struct wlan_objmgr_vdev *vdev)
{
	static const uint8_t awdl_llc[8] = {0xaa, 0xaa, 0x03, 0x00, 0x17, 0xf2, 0x08, 0x00};
	struct s23_rawtx_item *item;
	tp_wma_handle wma;
	uint8_t rt[4], fc[2], llc[8], src[6];
	unsigned int rtlen = 0, len;
	unsigned long flags;
	uint8_t id;

	if (!READ_ONCE(passthru_rawtx) || !vdev)
		return false;
	wma = cds_get_context(QDF_MODULE_ID_WMA);
	id = wlan_vdev_get_id(vdev);
	if (!wma || id >= wma->max_bssid || wma->interfaces[id].type != WMI_VDEV_TYPE_NDI ||
	    wlan_vdev_mlme_get_opmode(vdev) != QDF_PASSTHRU_MODE)
		return false;
	/* strip radiotap if present (version 0, LE length at +2) */
	if (!skb_copy_bits(skb, 0, rt, sizeof(rt)) && rt[0] == 0) {
		rtlen = rt[2] | (rt[3] << 8);
		if (rtlen < 8 || rtlen >= skb->len)
			return false;
	}
	len = skb->len - rtlen;
	if (len < 24 || len > 2304 || skb_copy_bits(skb, rtlen, fc, sizeof(fc)))
		return false;
	/* probe request, action, or ordinary no-DS QoS data carrying the AWDL LLC/SNAP */
	if (!(fc[0] == 0x40 || fc[0] == 0xd0 ||
	      (fc[0] == 0x88 && fc[1] == 0 && len >= 42 &&
	       !skb_copy_bits(skb, rtlen + 26, llc, sizeof(llc)) && !qdf_mem_cmp(llc, awdl_llc, sizeof(llc)))))
		return false;
	if (fc[0] == 0xd0 && len < 25)
		return false;
	if (skb_copy_bits(skb, rtlen + 10, src, sizeof(src)) ||
	    qdf_mem_cmp(src, wlan_vdev_mlme_get_macaddr(vdev), sizeof(src)))
		return false;
	item = kzalloc(sizeof(*item), GFP_ATOMIC);
	if (!item)
		return false;
	if (QDF_IS_STATUS_ERROR(wlan_objmgr_vdev_try_get_ref(vdev, WLAN_MGMT_NB_ID))) {
		kfree(item);
		return false;
	}
	item->skb = skb;
	item->vdev = vdev;
	item->rtlen = rtlen;
	spin_lock_irqsave(&s23_rawtx_lock, flags);
	if (s23_rawtx_qlen >= S23_RAWTX_QMAX) {
		spin_unlock_irqrestore(&s23_rawtx_lock, flags);
		wlan_objmgr_vdev_release_ref(vdev, WLAN_MGMT_NB_ID);
		kfree(item);
		atomic64_inc(&s23_rawtx_dropped);
		dev_kfree_skb_any(skb);
		return true;
	}
	list_add_tail(&item->list, &s23_rawtx_queue);
	s23_rawtx_qlen++;
	spin_unlock_irqrestore(&s23_rawtx_lock, flags);
	atomic64_inc(&s23_rawtx_queued);
	schedule_work(&s23_rawtx_work);
	return true;
}

/* drain: called from wondertap deinit after dev_close() */
void s23_pas_rawtx_stop(void);
void s23_pas_rawtx_stop(void)
{
	flush_work(&s23_rawtx_work);
}
'''


def edit(path, edits, append=None):
    s = open(path).read()
    name = path.rsplit("/", 1)[-1]
    if MARK in s:
        print("pas_ndi_rawtx: %s already patched" % name)
        return
    for old, new in edits:
        if s.count(old) != 1:
            sys.exit("pas_ndi_rawtx: anchor found %d times in %s: %r" % (s.count(old), name, old[:60]))
        s = s.replace(old, new)
    if append:
        s += append
    open(path, "w").write(s)
    print("pas_ndi_rawtx: patched", name)


edit(Q + "/core/wma/src/wma_data.c", [], C)

edit(Q + "/core/hdd/src/wlan_hdd_tx_rx.c", [(
    "\tqdf_mem_zero(skb->cb, sizeof(skb->cb));\n\n\t/*\n\t * vdev in link_info is directly dereferenced because this is per\n\t * packet path, hdd_get_vdev_by_user() usage will be very costly\n\t * as it involves lock access.\n\t * Expectation here is vdev will be present during TX/RX processing\n\t * and also DP internally maintaining vdev ref count\n\t */\n\tstatus = ucfg_dp_start_xmit((qdf_nbuf_t)skb, adapter->deflink->vdev);\n\tif (QDF_IS_STATUS_SUCCESS(status)) {\n\t\tnetif_trans_update(dev);\n\t\twlan_hdd_sar_unsolicited_timer_start(adapter->hdd_ctx);",
    "\t/* S23_RAWTX */\n\tif (s23_pas_rawtx_xmit(skb, adapter->deflink->vdev)) {\n\t\tnetif_trans_update(dev);\n\t\treturn NETDEV_TX_OK;\n\t}\n\n"
    "\tqdf_mem_zero(skb->cb, sizeof(skb->cb));\n\n\t/*\n\t * vdev in link_info is directly dereferenced because this is per\n\t * packet path, hdd_get_vdev_by_user() usage will be very costly\n\t * as it involves lock access.\n\t * Expectation here is vdev will be present during TX/RX processing\n\t * and also DP internally maintaining vdev ref count\n\t */\n\tstatus = ucfg_dp_start_xmit((qdf_nbuf_t)skb, adapter->deflink->vdev);\n\tif (QDF_IS_STATUS_SUCCESS(status)) {\n\t\tnetif_trans_update(dev);\n\t\twlan_hdd_sar_unsolicited_timer_start(adapter->hdd_ctx);"),
    ("#if defined(DRIVER_PASSTHRU_MODE)\nnetdev_tx_t hdd_hard_start_xmit_passthru(",
     "#if defined(DRIVER_PASSTHRU_MODE)\nbool s23_pas_rawtx_xmit(struct sk_buff *skb, struct wlan_objmgr_vdev *vdev);\nnetdev_tx_t hdd_hard_start_xmit_passthru(")])

edit(Q + "/core/hdd/src/wlan_hdd_wondertap.c", [(
    "\tdev_close(adapter->dev);\n\n\tpeer_tbl = g_wt_ctx->peer_tbl;",
    "\tdev_close(adapter->dev);\n\t/* S23_RAWTX: drain queued raw TX before the vdev goes away */\n\ts23_pas_rawtx_stop();\n\n\tpeer_tbl = g_wt_ctx->peer_tbl;"),
    ("#include <wlan_hdd_wondertap.h>\n", "#include <wlan_hdd_wondertap.h>\nvoid s23_pas_rawtx_stop(void);\n")])

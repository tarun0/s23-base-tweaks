#!/usr/bin/env python3
"""A-MSDU aggregation in the PAS/NDI raw TX worker (needs pas_ndi_rawtx.py + pas_ndi_rawtx2.py applied first).

The raw TX path costs one WMI mgmt-TX command + completion per frame, which caps unicast goodput. The worker now
coalesces consecutive queued unicast AWDL QoS DATA frames (FC 0x0088, addr1 not group) that share
addr1/addr2/addr3/TID/QoS-byte-1 (and vdev) into ONE A-MSDU MPDU (OPAirDrop stage54, docs/SM8750-AWDL.md section 6):
  one 802.11 QoS header from the first frame (QoS control byte0 bit7 'A-MSDU present' set, FC Order bit clear),
  then per frame DA(addr1) SA(addr2) Length(BE16) body(LLC/SNAP + payload), padded to 4 bytes except the last.
Only the head run of the queue is taken (strict FIFO: a non-aggregatable frame ends the run and is sent next,
unreordered). Layout code lives in s23_amsdu.h (copied next to wma_data.c; host test: s23_amsdu_test.c).
  passthru_amsdu_max      uint, default 5, 0644: max subframes per aggregate (1 disables), hard cap 16, total <= 7935 B
  passthru_amsdu_wait_us  uint, default 1000, 0644: if fewer than max were queued, sleep this long once and gather again
  passthru_amsdu_aggregates / passthru_amsdu_subframes: ro counters (aggregates sent, frames merged into them)
Sent through the same wlan_mgmt_txrx_mgmt_frame_tx DATA path; rate/bw/retry logic unchanged.
Idempotent. Usage: pas_ndi_amsdu_tx.py <qcacld-3.0 dir>
"""
import os
import sys

Q = sys.argv[1] if len(sys.argv) > 1 else "/work/b24n/qcacld-3.0"
HERE = os.path.dirname(os.path.abspath(__file__))
F = Q + "/core/wma/src/wma_data.c"
MARK = "S23_AMSDUTX"

HELPERS = r'''/* S23_AMSDUTX: A-MSDU aggregation (src/qcacld-patch/pas_ndi_amsdu_tx.py) */
#include "s23_amsdu.h"

static unsigned int passthru_amsdu_max = 5;
module_param(passthru_amsdu_max, uint, 0644);
MODULE_PARM_DESC(passthru_amsdu_max, "raw TX: max unicast AWDL data frames per A-MSDU (1 = off, hard cap 16)");
static unsigned int passthru_amsdu_wait_us = 1000;
module_param(passthru_amsdu_wait_us, uint, 0644);
MODULE_PARM_DESC(passthru_amsdu_wait_us, "raw TX: wait this long once for more frames when fewer than passthru_amsdu_max are queued");
static atomic64_t s23_amsdu_aggs = ATOMIC64_INIT(0);
static atomic64_t s23_amsdu_subs = ATOMIC64_INIT(0);
module_param_cb(passthru_amsdu_aggregates, &s23_rawtx_cnt_ops, &s23_amsdu_aggs, 0444);
module_param_cb(passthru_amsdu_subframes, &s23_rawtx_cnt_ops, &s23_amsdu_subs, 0444);

/* aggregatable = unicast no-DS QoS data, not already an A-MSDU, with room for the LLC */
static bool s23_rawtx_agg_hdr(struct s23_rawtx_item *it, uint8_t *hdr)
{
	unsigned int l = it->skb->len - it->rtlen;

	if (l < 42 || skb_copy_bits(it->skb, it->rtlen, hdr, S23_AMSDU_HDR))
		return false;
	return hdr[0] == 0x88 && hdr[1] == 0 && !(hdr[4] & 1) && !(hdr[24] & 0x80);
}

/* take consecutive matching items off the queue head into fol[]; *bytes = running A-MSDU payload size */
static unsigned int s23_amsdu_gather(struct s23_rawtx_item *lead, const uint8_t *lh, struct s23_rawtx_item **fol,
				     unsigned int nfol, unsigned int maxfol, unsigned int *bytes)
{
	struct s23_rawtx_item *it;
	struct net_device *wake = NULL;
	uint8_t h[S23_AMSDU_HDR];
	unsigned int add;
	unsigned long flags;

	spin_lock_irqsave(&s23_rawtx_lock, flags);
	while (nfol < maxfol && !list_empty(&s23_rawtx_queue)) {
		it = list_first_entry(&s23_rawtx_queue, struct s23_rawtx_item, list);
		if (it->vdev != lead->vdev || !s23_rawtx_agg_hdr(it, h) || memcmp(h + 4, lh + 4, 18) ||
		    ((h[24] ^ lh[24]) & 0xf) || h[25] != lh[25])
			break;
		add = s23_amsdu_sub_len(it->skb->len - it->rtlen - S23_AMSDU_HDR, 0);
		if (*bytes + add > S23_AMSDU_MAX_BYTES)
			break;
		list_del(&it->list);
		s23_rawtx_qlen--;
		fol[nfol++] = it;
		*bytes += add;
	}
	if (s23_rawtx_stopped && s23_rawtx_qlen <= S23_RAWTX_LOW) {
		s23_rawtx_stopped = false;
		wake = s23_rawtx_dev;
	}
	spin_unlock_irqrestore(&s23_rawtx_lock, flags);
	if (wake)
		netif_wake_queue(wake);
	return nfol;
}

static unsigned int s23_amsdu_total(struct s23_rawtx_item *lead, struct s23_rawtx_item **fol, unsigned int nfol)
{
	unsigned int k, tot = S23_AMSDU_HDR;

	for (k = 0; k <= nfol; k++) {
		struct s23_rawtx_item *it = k ? fol[k - 1] : lead;

		tot += s23_amsdu_sub_len(it->skb->len - it->rtlen - S23_AMSDU_HDR, k == nfol);
	}
	return tot;
}

static int s23_amsdu_fill(uint8_t *data, const uint8_t *lh, struct s23_rawtx_item *lead,
			  struct s23_rawtx_item **fol, unsigned int nfol)
{
	unsigned int k, off = S23_AMSDU_HDR, bl;
	uint8_t addr[12];

	s23_amsdu_put_hdr(data, lh);
	for (k = 0; k <= nfol; k++) {
		struct s23_rawtx_item *it = k ? fol[k - 1] : lead;

		bl = it->skb->len - it->rtlen - S23_AMSDU_HDR;
		if (skb_copy_bits(it->skb, it->rtlen + 4, addr, sizeof(addr)))
			return -1;
		off += s23_amsdu_put_sub(data + off, addr, addr + 6, bl);
		if (skb_copy_bits(it->skb, it->rtlen + S23_AMSDU_HDR, data + off, bl))
			return -1;
		off += bl;
		if (k != nfol)
			while ((off - S23_AMSDU_HDR) & 3)
				data[off++] = 0;
	}
	return 0;
}

'''


def sub(s, old, new):
    if s.count(old) != 1:
        sys.exit("pas_ndi_amsdu_tx: anchor found %d times: %r" % (s.count(old), old[:80]))
    return s.replace(old, new)


s = open(F).read()
if MARK in s:
    print("pas_ndi_amsdu_tx: already applied")
    sys.exit(0)
if "S23_RAWTX2" not in s:
    sys.exit("pas_ndi_amsdu_tx: apply pas_ndi_rawtx.py and pas_ndi_rawtx2.py first")

s = sub(s, "static void s23_rawtx_worker(struct work_struct *work)\n{\n", HELPERS +
        "static void s23_rawtx_worker(struct work_struct *work)\n{\n")
s = sub(s, "\tbool is_data;\n\tQDF_STATUS status;\n\n\tfor (;;) {\n",
        "\tbool is_data;\n\tQDF_STATUS status;\n"
        "\tstruct s23_rawtx_item *fol[S23_AMSDU_HARD_MAX];\n\tuint8_t lh[S23_AMSDU_HDR];\n\tunsigned int nfol, k, amax, bytes;\n\n\tfor (;;) {\n")
s = sub(s, "\t\twma = cds_get_context(QDF_MODULE_ID_WMA);\n\t\tid = wlan_vdev_get_id(item->vdev);\n\t\tif (!wma ||",
        "\t\tnfol = 0;\n\t\twma = cds_get_context(QDF_MODULE_ID_WMA);\n\t\tid = wlan_vdev_get_id(item->vdev);\n\t\tif (!wma ||")
s = sub(s, "\t\tlen = item->skb->len - item->rtlen;\n\t\tif (QDF_IS_STATUS_ERROR(cds_packet_alloc(len, (void **)&data, (void **)&buf)))\n\t\t\tgoto drop;\n\t\tif (skb_copy_bits(item->skb, item->rtlen, data, len)) {\n\t\t\tcds_packet_free(buf);\n\t\t\tgoto drop;\n\t\t}\n",
        "\t\tlen = item->skb->len - item->rtlen;\n"
        "\t\tamax = min_t(unsigned int, READ_ONCE(passthru_amsdu_max), S23_AMSDU_HARD_MAX);\n"
        "\t\tif (amax > 1 && s23_rawtx_agg_hdr(item, lh)) {\n"
        "\t\t\tunsigned int w = READ_ONCE(passthru_amsdu_wait_us);\n\n"
        "\t\t\tbytes = s23_amsdu_sub_len(len - S23_AMSDU_HDR, 0);\n"
        "\t\t\tnfol = s23_amsdu_gather(item, lh, fol, 0, amax - 1, &bytes);\n"
        "\t\t\tif (nfol < amax - 1 && w) {\n\t\t\t\tusleep_range(w, w + w / 4 + 1);\n"
        "\t\t\t\tnfol = s23_amsdu_gather(item, lh, fol, nfol, amax - 1, &bytes);\n\t\t\t}\n\t\t}\n"
        "\t\tif (nfol)\n\t\t\tlen = s23_amsdu_total(item, fol, nfol);\n"
        "\t\tif (QDF_IS_STATUS_ERROR(cds_packet_alloc(len, (void **)&data, (void **)&buf)))\n\t\t\tgoto drop;\n"
        "\t\tif (nfol ? s23_amsdu_fill(data, lh, item, fol, nfol) : skb_copy_bits(item->skb, item->rtlen, data, len)) {\n"
        "\t\t\tcds_packet_free(buf);\n\t\t\tgoto drop;\n\t\t}\n")
s = sub(s, "\t\tif (is_data && qdf_mem_cmp(data + 26, awdl_llc, sizeof(awdl_llc))) {",
        "\t\tif (is_data && !nfol && qdf_mem_cmp(data + 26, awdl_llc, sizeof(awdl_llc))) {")
s = sub(s, "\t\tatomic64_inc(&s23_rawtx_sent);\n\t\tgoto done;\n",
        "\t\tatomic64_inc(&s23_rawtx_sent);\n\t\tif (nfol) {\n\t\t\tatomic64_inc(&s23_amsdu_aggs);\n\t\t\tatomic64_add(nfol + 1, &s23_amsdu_subs);\n\t\t}\n\t\tgoto done;\n")
s = sub(s, "done:\n\t\tdev_kfree_skb_any(item->skb);\n\t\twlan_objmgr_vdev_release_ref(item->vdev, WLAN_MGMT_NB_ID);\n\t\tkfree(item);\n\t}\n}",
        "done:\n\t\tdev_kfree_skb_any(item->skb);\n\t\twlan_objmgr_vdev_release_ref(item->vdev, WLAN_MGMT_NB_ID);\n\t\tkfree(item);\n"
        "\t\tfor (k = 0; k < nfol; k++) {\n\t\t\tdev_kfree_skb_any(fol[k]->skb);\n"
        "\t\t\twlan_objmgr_vdev_release_ref(fol[k]->vdev, WLAN_MGMT_NB_ID);\n\t\t\tkfree(fol[k]);\n\t\t}\n\t}\n}")
open(F, "w").write(s)
open(Q + "/core/wma/src/s23_amsdu.h", "w").write(open(HERE + "/s23_amsdu.h").read())
print("pas_ndi_amsdu_tx: applied (wma_data.c + s23_amsdu.h)")

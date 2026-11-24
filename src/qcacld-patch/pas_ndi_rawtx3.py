#!/usr/bin/env python3
"""Follow-up to pas_ndi_rawtx2.py (+ pas_ndi_amsdu_tx.py): keep the AWDL link alive under bulk TX.

Seen on a 30 MB S23 -> Mac send (v1.1.5, 400 KB/s): after ~11 MB the mgmt_txrx descriptor pool ran dry,
frames were dropped (passthru_rawtx_failed), the 768-deep queue then held ~2.5 s of data in front of
the AWDL sync/action frames, the netdev queue stopped, mosey_daemon got EAGAIN on every send and the
peer link dropped.

  * When wlan_mgmt_txrx_mgmt_frame_tx() returns QDF_STATUS_E_RESOURCES (no free descriptor; it returns
    before touching buf), wait 250-500 us and retry, up to S23_RAWTX_RETRIES times, instead of dropping.
    Counter: passthru_rawtx_retried.
  * Probe request / action frames go on a separate priority list that the worker drains first and that
    never stops the netdev queue, so AWDL sync frames are not stuck behind bulk data.
  * Data queue backpressure is shallow (stop at 96, wake at 32) so queued data stays ~0.3 s.
Idempotent. Usage: pas_ndi_rawtx3.py <qcacld-3.0 dir>
"""
import sys

Q = sys.argv[1] if len(sys.argv) > 1 else "/work/b24n/qcacld-3.0"
MARK = "S23_RAWTX3"


def sub(s, old, new, n=1):
    if s.count(old) != n:
        sys.exit("pas_ndi_rawtx3: anchor found %d times (want %d): %r" % (s.count(old), n, old[:70]))
    return s.replace(old, new)


def wma_data(s):
    if "S23_AMSDUTX" not in s:
        sys.exit("pas_ndi_rawtx3: apply pas_ndi_rawtx.py, pas_ndi_rawtx2.py and pas_ndi_amsdu_tx.py first")
    s = sub(s, "#define S23_RAWTX_HIGH 768\n#define S23_RAWTX_LOW 256\n",
            "/* S23_RAWTX3 */\n#define S23_RAWTX_HIGH 96\n#define S23_RAWTX_LOW 32\n#define S23_RAWTX_PMAX 256\n"
            "#define S23_RAWTX_RETRIES 40\n"
            "static atomic64_t s23_rawtx_retried = ATOMIC64_INIT(0);\n")
    s = sub(s, "static LIST_HEAD(s23_rawtx_queue);\nstatic unsigned int s23_rawtx_qlen;\n",
            "static LIST_HEAD(s23_rawtx_queue);\nstatic unsigned int s23_rawtx_qlen;\n"
            "static LIST_HEAD(s23_rawtx_prio);\t/* S23_RAWTX3: probe req / action frames, sent first */\n"
            "static unsigned int s23_rawtx_plen;\n")
    # the counter param needs s23_rawtx_cnt_ops, defined above the RAWTX2 block
    s = sub(s, "#define S23_RAWTX_RETRIES 40\nstatic atomic64_t s23_rawtx_retried = ATOMIC64_INIT(0);\n",
            "#define S23_RAWTX_RETRIES 40\nstatic atomic64_t s23_rawtx_retried = ATOMIC64_INIT(0);\n"
            "module_param_cb(passthru_rawtx_retried, &s23_rawtx_cnt_ops, &s23_rawtx_retried, 0444);\n")
    # worker: priority list first
    s = sub(s, "\t\tif (list_empty(&s23_rawtx_queue)) {\n\t\t\tspin_unlock_irqrestore(&s23_rawtx_lock, flags);\n"
               "\t\t\treturn;\n\t\t}\n\t\titem = list_first_entry(&s23_rawtx_queue, struct s23_rawtx_item, list);\n"
               "\t\tlist_del(&item->list);\n\t\ts23_rawtx_qlen--;\n",
            "\t\tif (!list_empty(&s23_rawtx_prio)) {\n"
            "\t\t\titem = list_first_entry(&s23_rawtx_prio, struct s23_rawtx_item, list);\n"
            "\t\t\tlist_del(&item->list);\n\t\t\ts23_rawtx_plen--;\n"
            "\t\t} else if (list_empty(&s23_rawtx_queue)) {\n\t\t\tspin_unlock_irqrestore(&s23_rawtx_lock, flags);\n"
            "\t\t\treturn;\n\t\t} else {\n"
            "\t\t\titem = list_first_entry(&s23_rawtx_queue, struct s23_rawtx_item, list);\n"
            "\t\t\tlist_del(&item->list);\n\t\t\ts23_rawtx_qlen--;\n\t\t}\n")
    # worker: retry when the mgmt descriptor pool is empty (buf untouched on E_RESOURCES)
    s = sub(s, "\t\tstatus = wlan_mgmt_txrx_mgmt_frame_tx(peer, wma->mac_context, buf, NULL, s23_rawtx_comp,\n"
               "\t\t\t\t\t\t      WLAN_UMAC_COMP_MLME, &mgmt);\n",
            "\t\tfor (k = 0;; k++) {\n"
            "\t\t\tstatus = wlan_mgmt_txrx_mgmt_frame_tx(peer, wma->mac_context, buf, NULL, s23_rawtx_comp,\n"
            "\t\t\t\t\t\t\t      WLAN_UMAC_COMP_MLME, &mgmt);\n"
            "\t\t\tif (status != QDF_STATUS_E_RESOURCES || k >= S23_RAWTX_RETRIES || cds_is_driver_recovering())\n"
            "\t\t\t\tbreak;\n"
            "\t\t\tatomic64_inc(&s23_rawtx_retried);\n"
            "\t\t\tusleep_range(250, 500);\n"
            "\t\t}\n")
    # xmit: action / probe frames to the priority list, never stopping the netdev queue
    s = sub(s, "\tspin_lock_irqsave(&s23_rawtx_lock, flags);\n\tif (s23_rawtx_qlen >= S23_RAWTX_QMAX) {\n",
            "\tspin_lock_irqsave(&s23_rawtx_lock, flags);\n"
            "\tif (fc[0] != 0x88 && s23_rawtx_plen < S23_RAWTX_PMAX) {\n"
            "\t\tlist_add_tail(&item->list, &s23_rawtx_prio);\n\t\ts23_rawtx_plen++;\n"
            "\t\tspin_unlock_irqrestore(&s23_rawtx_lock, flags);\n"
            "\t\tatomic64_inc(&s23_rawtx_queued);\n\t\tschedule_work(&s23_rawtx_work);\n\t\treturn true;\n\t}\n"
            "\tif (s23_rawtx_qlen >= S23_RAWTX_QMAX) {\n")
    return s


p = Q + "/core/wma/src/wma_data.c"
s = open(p).read()
if MARK in s:
    print("pas_ndi_rawtx3: wma_data.c already patched")
else:
    open(p, "w").write(wma_data(s))
    print("pas_ndi_rawtx3: patched wma_data.c")

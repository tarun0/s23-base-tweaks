#!/usr/bin/env python3
"""Follow-up to pas_ndi_rawtx.py (needs it applied first): TX backpressure and a faster unicast rate.

  * queue cap 256 -> 1024; at 768 queued the PAS netdev queue is stopped (netif_stop_queue) and woken by
    the worker when it drains to 256, so the stack/qdisc absorbs the burst instead of the socket seeing EAGAIN.
    s23_pas_rawtx_xmit() now takes the net_device (hdd_hard_start_xmit_passthru passes dev).
  * unicast QoS DATA frames use module param passthru_rawtx_ucast_rate (default 0x18 = OFDM 24 Mbps);
    broadcast/multicast, probe request and action frames stay at legacy 6 Mbps.
      rate code = (preamble << 8) | (nss << 4) | mcs      (0 = keep 6 Mbps for unicast too)
        preamble: 0 OFDM, 1 CCK, 2 HT, 3 VHT, 4 HE        (WMI_RATE_PREAMBLE_*)
        nss:      1 or 2 (0 is read as 1)
        mcs:      HT/VHT/HE mcs index; OFDM uses the WMA table index: 4=6M 5=9M 6=12M 7=18M 8=24M 9=36M 10=48M 11=54M
      examples: 0x18 OFDM 24M | 0x314 VHT MCS4 1SS | 0x328 VHT MCS8 2SS (OPAirDrop's later setting)
    The fields set are the same tx_send_params ones as OPAirDrop (preamble_type=BIT(pre), mcs_mask=BIT(mcs),
    nss_mask=BIT(nss-1)); bandwidth stays 20 MHz.
Idempotent. Usage: pas_ndi_rawtx2.py <qcacld-3.0 dir>
"""
import sys

Q = sys.argv[1] if len(sys.argv) > 1 else "/work/b24n/qcacld-3.0"
MARK = "S23_RAWTX2"


def sub(s, old, new, n=1):
    if s.count(old) != n:
        sys.exit("pas_ndi_rawtx2: anchor found %d times (want %d): %r" % (s.count(old), n, old[:70]))
    return s.replace(old, new)


def patch(path, fn):
    s = open(path).read()
    if MARK in s:
        print("pas_ndi_rawtx2: %s already patched" % path.rsplit("/", 1)[-1])
        return
    open(path, "w").write(fn(s))
    print("pas_ndi_rawtx2: patched", path.rsplit("/", 1)[-1])


def wma_data(s):
    if "S23_RAWTX" not in s:
        sys.exit("pas_ndi_rawtx2: run pas_ndi_rawtx.py first")
    s = sub(s, "#define S23_RAWTX_QMAX 256\n",
            "/* S23_RAWTX2 */\n#define S23_RAWTX_QMAX 1024\n#define S23_RAWTX_HIGH 768\n#define S23_RAWTX_LOW 256\n"
            "static struct net_device *s23_rawtx_dev;\nstatic bool s23_rawtx_stopped;\n\n"
            "static int passthru_rawtx_ucast_rate = 0x18;\nmodule_param(passthru_rawtx_ucast_rate, int, 0644);\n"
            "MODULE_PARM_DESC(passthru_rawtx_ucast_rate, \"unicast QoS data rate code (preamble<<8)|(nss<<4)|mcs; "
            "preamble 0=OFDM 1=CCK 2=HT 3=VHT 4=HE; OFDM mcs 4=6M 8=24M 11=54M; 0x18=OFDM24M 0x314=VHT-MCS4 0x328=VHT-MCS8-2SS; 0=6M\");\n\n"
            "static void s23_rawtx_apply_ucast(struct tx_send_params *tp)\n{\n"
            "\tint c = READ_ONCE(passthru_rawtx_ucast_rate);\n\tint nss = (c >> 4) & 0xf;\n\n"
            "\tif (c <= 0)\n\t\treturn;\n"
            "\ttp->preamble_type = BIT((c >> 8) & 0xf);\n\ttp->nss_mask = BIT(nss ? nss - 1 : 0);\n\ttp->mcs_mask = BIT(c & 0xf);\n}\n")
    s = sub(s, "\t\tlist_del(&item->list);\n\t\ts23_rawtx_qlen--;\n\t\tspin_unlock_irqrestore(&s23_rawtx_lock, flags);\n",
            "\t\tlist_del(&item->list);\n\t\ts23_rawtx_qlen--;\n"
            "\t\twake_dev = NULL;\n"
            "\t\tif (s23_rawtx_stopped && s23_rawtx_qlen <= S23_RAWTX_LOW) {\n"
            "\t\t\ts23_rawtx_stopped = false;\n\t\t\twake_dev = s23_rawtx_dev;\n\t\t}\n"
            "\t\tspin_unlock_irqrestore(&s23_rawtx_lock, flags);\n"
            "\t\tif (wake_dev)\n\t\t\tnetif_wake_queue(wake_dev);\n")
    s = sub(s, "\tstruct wlan_channel *chan;\n\ttp_wma_handle wma;\n\tqdf_nbuf_t buf;\n\tuint8_t *data;\n\tunsigned long flags;\n\tunsigned int len;\n\tuint8_t id;\n\tbool is_data;",
            "\tstruct wlan_channel *chan;\n\tstruct net_device *wake_dev;\n\ttp_wma_handle wma;\n\tqdf_nbuf_t buf;\n\tuint8_t *data;\n\tunsigned long flags;\n\tunsigned int len;\n\tuint8_t id;\n\tbool is_data;")
    s = sub(s, "\t\tif (is_data)\n\t\t\tmgmt.tx_param.frame_type = WMA_TX_SEND_DATA_TYPE;\n",
            "\t\tif (is_data)\n\t\t\tmgmt.tx_param.frame_type = WMA_TX_SEND_DATA_TYPE;\n"
            "\t\tif (is_data && !(data[4] & 1))\n\t\t\ts23_rawtx_apply_ucast(&mgmt.tx_param);\n")
    s = sub(s, "bool s23_pas_rawtx_xmit(struct sk_buff *skb, struct wlan_objmgr_vdev *vdev)",
            "bool s23_pas_rawtx_xmit(struct sk_buff *skb, struct wlan_objmgr_vdev *vdev, struct net_device *dev)", 2)
    s = sub(s, "\tlist_add_tail(&item->list, &s23_rawtx_queue);\n\ts23_rawtx_qlen++;\n",
            "\tlist_add_tail(&item->list, &s23_rawtx_queue);\n\ts23_rawtx_qlen++;\n"
            "\ts23_rawtx_dev = dev;\n"
            "\tif (dev && s23_rawtx_qlen >= S23_RAWTX_HIGH && !s23_rawtx_stopped) {\n"
            "\t\ts23_rawtx_stopped = true;\n\t\tnetif_stop_queue(dev);\n\t}\n")
    s = sub(s, "void s23_pas_rawtx_stop(void)\n{\n\tflush_work(&s23_rawtx_work);\n}",
            "void s23_pas_rawtx_stop(void)\n{\n\tunsigned long flags;\n\tstruct net_device *dev = NULL;\n\n"
            "\tflush_work(&s23_rawtx_work);\n\tspin_lock_irqsave(&s23_rawtx_lock, flags);\n"
            "\tif (s23_rawtx_stopped)\n\t\tdev = s23_rawtx_dev;\n\ts23_rawtx_stopped = false;\n\ts23_rawtx_dev = NULL;\n"
            "\tspin_unlock_irqrestore(&s23_rawtx_lock, flags);\n\tif (dev)\n\t\tnetif_wake_queue(dev);\n}")
    return s


def tx_rx(s):
    s = sub(s, "bool s23_pas_rawtx_xmit(struct sk_buff *skb, struct wlan_objmgr_vdev *vdev);",
            "bool s23_pas_rawtx_xmit(struct sk_buff *skb, struct wlan_objmgr_vdev *vdev, struct net_device *dev); /* S23_RAWTX2 */")
    return sub(s, "s23_pas_rawtx_xmit(skb, adapter->deflink->vdev)", "s23_pas_rawtx_xmit(skb, adapter->deflink->vdev, dev)")


patch(Q + "/core/wma/src/wma_data.c", wma_data)
patch(Q + "/core/hdd/src/wlan_hdd_tx_rx.c", tx_rx)

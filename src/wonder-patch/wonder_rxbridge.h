/* SPDX-License-Identifier: GPL-2.0 */
/*
 * S23 port: RX bridge. The qca6490 firmware sees the wondertap vdev as NDI and never delivers
 * raw AWDL frames, but a native monitor interface (mon0, radiotap+802.11) does capture them.
 * Included by wonder_mac80211.c (needs its static g_wonder / wonder_rx_handler).
 *
 *   echo mon0 > /sys/module/wonder/parameters/rxbridge     # attach (empty string = detach)
 *   cat /sys/module/wonder/parameters/rxbridge_count       # frames fed to wonder
 *
 * Each frame (data = radiotap header + 802.11 frame, as on a monitor netdev) that passes the
 * filter is skb_copy()'d and handed to wonder_rx_handler(), the same entry the vendor RX
 * rx_handler uses; for an ADHOC vif that strips radiotap, fills ieee80211_rx_status
 * (freq/band/mactime/signal) from it and calls ieee80211_rx_ni().
 * Filter: addr3 == AWDL BSSID 00:25:00:ff:94:73, or addr1 == our own vdev MAC.
 * (wonder's own wonder_80211_common_filter then applies its usual rules.)
 */
#include <linux/moduleparam.h>
#include <linux/notifier.h>
#include <linux/mutex.h>
#include "wonder_amsdu.h"

static const u8 rxbridge_awdl_bssid[ETH_ALEN] = { 0x00, 0x25, 0x00, 0xff, 0x94, 0x73 };
static char rxbridge_name[IFNAMSIZ];
static unsigned long rxbridge_count, rxbridge_amsdu_count, rxbridge_llcfix_count, rxbridge_dup_count;
static bool rxbridge_ready;
static struct net_device *rxbridge_dev;
static DEFINE_MUTEX(rxbridge_lock);
static DEFINE_SPINLOCK(rxbridge_dup_lock);
static struct amsdu_dupcache rxbridge_dups;

static void rxbridge_feed(struct sk_buff *c)
{
	rxbridge_count++;
	if (wonder_rx_handler(&c) == RX_HANDLER_PASS)	/* not ADHOC: nobody consumed it */
		kfree_skb(c);
}

struct rxbridge_ctx { struct sk_buff *orig; unsigned int rtlen; };

static void rxbridge_emit(void *p, const u8 *hdr, size_t hlen, const u8 *pl, size_t pllen,
			  int llcfix)
{
	struct rxbridge_ctx *ctx = p;
	struct sk_buff *c = alloc_skb(ctx->rtlen + hlen + pllen + 32, GFP_ATOMIC);

	if (!c)
		return;
	skb_reserve(c, 32);
	skb_put_data(c, ctx->orig->data, ctx->rtlen);
	skb_put_data(c, hdr, hlen);
	skb_put_data(c, pl, pllen);
	c->dev = ctx->orig->dev;
	c->pkt_type = ctx->orig->pkt_type;
	c->protocol = ctx->orig->protocol;
	skb_reset_mac_header(c);
	rxbridge_amsdu_count++;
	rxbridge_llcfix_count += llcfix;
	rxbridge_feed(c);
}

static int rxbridge_rcv(struct sk_buff *skb, struct net_device *dev,
			struct packet_type *pt, struct net_device *orig)
{
	struct wonder_data *wonder = READ_ONCE(g_wonder);
	struct ieee80211_hdr_3addr *hdr;
	struct sk_buff *c;
	unsigned int rtlen;
	int ret;

	if (!wonder || !wonder->vdev || skb->pkt_type == PACKET_OUTGOING || skb->len < 8 + 24 ||
	    skb->data[0] != 0 /* radiotap version */)
		goto out;
	rtlen = get_unaligned_le16(skb->data + 2);
	if (rtlen < 8 || skb->len < rtlen + 24)
		goto out;
	hdr = (void *)(skb->data + rtlen);
	if (!ether_addr_equal(hdr->addr3, rxbridge_awdl_bssid) &&
	    !ether_addr_equal(hdr->addr1, wonder->vdev->dev_addr))
		goto out;
	spin_lock_bh(&rxbridge_dup_lock);
	ret = amsdu_is_dup(&rxbridge_dups, skb->data, skb->len, rtlen);
	spin_unlock_bh(&rxbridge_dup_lock);
	if (ret) {	/* MAC retry of a frame we already fed (we never ACK, so the Mac resends) */
		rxbridge_dup_count++;
		goto out;
	}
	/* A-MSDU: one skb per subframe (radiotap kept, FCS dropped); malformed -> drop all */
	ret = amsdu_split(skb->data, skb->len, rtlen, NULL, NULL);
	if (ret < 0)
		goto out;
	if (ret > 0) {
		struct rxbridge_ctx ctx = { skb, rtlen };

		amsdu_split(skb->data, skb->len, rtlen, rxbridge_emit, &ctx);
		goto out;
	}
	c = skb_copy(skb, GFP_ATOMIC);	/* writable: the handler pulls radiotap in place */
	if (c) {
		size_t b = amsdu_dup_body(c->data, c->len, rtlen);

		if (b) {	/* drop the first of the two LLC headers: slide radiotap+hdr up 8 */
			memmove(c->data + 8, c->data, b);
			skb_pull(c, 8);
			skb_reset_mac_header(c);
			rxbridge_llcfix_count++;
		}
		rxbridge_feed(c);
	}
out:
	kfree_skb(skb);
	return NET_RX_SUCCESS;
}

static struct packet_type rxbridge_pt = {
	.type = cpu_to_be16(ETH_P_ALL),
	.func = rxbridge_rcv,
};

static void rxbridge_detach(void)	/* rxbridge_lock held */
{
	if (!rxbridge_dev)
		return;
	dev_remove_pack(&rxbridge_pt);
	pr_info("wonder: rxbridge detached from %s (%lu frames)\n", rxbridge_dev->name,
		rxbridge_count);
	dev_put(rxbridge_dev);
	rxbridge_dev = NULL;
}

static int rxbridge_attach(const char *name)	/* rxbridge_lock held */
{
	struct net_device *dev;

	rxbridge_detach();
	if (!*name)
		return 0;
	dev = dev_get_by_name(&init_net, name);
	if (!dev)
		return -ENODEV;
	rxbridge_dev = dev;
	rxbridge_pt.dev = dev;
	dev_add_pack(&rxbridge_pt);
	memset(&rxbridge_dups, 0, sizeof(rxbridge_dups));
	pr_info("wonder: rxbridge attached to %s\n", name);
	return 0;
}

static int rxbridge_set(const char *val, const struct kernel_param *kp)
{
	char name[IFNAMSIZ];
	int ret = 0;

	if (strnlen(val, IFNAMSIZ + 2) >= IFNAMSIZ + 1)	/* name + optional '\n' */
		return -EINVAL;
	strscpy(name, val, sizeof(name));
	strim(name);
	mutex_lock(&rxbridge_lock);
	if (rxbridge_ready)
		ret = rxbridge_attach(name);
	if (!ret)
		strscpy(rxbridge_name, name, sizeof(rxbridge_name));
	mutex_unlock(&rxbridge_lock);
	return ret;
}

static int rxbridge_get(char *buf, const struct kernel_param *kp)
{
	return scnprintf(buf, PAGE_SIZE, "%s\n", rxbridge_name);
}

static const struct kernel_param_ops rxbridge_ops = { .set = rxbridge_set, .get = rxbridge_get };
module_param_cb(rxbridge, &rxbridge_ops, NULL, 0644);
MODULE_PARM_DESC(rxbridge, "Monitor ifname whose radiotap+802.11 frames are fed to wonder RX (empty=off)");
module_param(rxbridge_count, ulong, 0444);
module_param(rxbridge_amsdu_count, ulong, 0444);
module_param(rxbridge_llcfix_count, ulong, 0444);
module_param(rxbridge_dup_count, ulong, 0444);
MODULE_PARM_DESC(rxbridge_dup_count, "802.11 retry duplicates dropped");
MODULE_PARM_DESC(rxbridge_llcfix_count, "Frames/subframes whose doubled LLC/SNAP was fixed");
MODULE_PARM_DESC(rxbridge_amsdu_count, "A-MSDU subframes de-aggregated");
MODULE_PARM_DESC(rxbridge_count, "Frames bridged into wonder RX");

static int rxbridge_notify(struct notifier_block *nb, unsigned long ev, void *ptr)
{
	if (ev == NETDEV_UNREGISTER && netdev_notifier_info_to_dev(ptr) == READ_ONCE(rxbridge_dev)) {
		mutex_lock(&rxbridge_lock);
		rxbridge_detach();	/* name kept; re-set the param to re-attach */
		mutex_unlock(&rxbridge_lock);
	}
	return NOTIFY_DONE;
}

static struct notifier_block rxbridge_nb = { .notifier_call = rxbridge_notify };

static void rxbridge_init(void)
{
	register_netdevice_notifier(&rxbridge_nb);
	mutex_lock(&rxbridge_lock);
	rxbridge_ready = true;
	if (rxbridge_attach(rxbridge_name))
		pr_warn("wonder: rxbridge: %s not found\n", rxbridge_name);
	mutex_unlock(&rxbridge_lock);
}

static void rxbridge_exit(void)
{
	mutex_lock(&rxbridge_lock);
	rxbridge_ready = false;
	rxbridge_detach();
	mutex_unlock(&rxbridge_lock);
	unregister_netdevice_notifier(&rxbridge_nb);
}

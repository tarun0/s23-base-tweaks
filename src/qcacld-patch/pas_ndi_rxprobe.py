#!/usr/bin/env python3
"""RX probe (diagnostic, no behaviour change): where do frames go when the RX MAC filter is armed?

Adds counters + a ratelimited hex dump at the WBM error-release path of the LI datapath
(dp_rx_wbm_err_process, qca-wifi-host-cmn/dp/wifi3.0/dp_rx_err.c), at the existing "peer is null" site, i.e. for
frames the fw delivers to a vdev that has no (matching) host peer. Read-only params:
  passthru_native_rx        bool, default 1 : enable the probe (the real native-RX path is NOT implemented yet)
  passthru_rxprobe_stats    counters: nullpeer total, by wbm_err_src, reo_err_code[0..31], rxdma_err_code[0..31],
                            peer_id seen, last 24 bytes after the rx TLVs
Dump line: S23RXPROBE: peer_id=.. src=.. reo(psh,err)=.. rxdma(psh,err)=.. len=.. hdr=<48 bytes after the RX TLVs>
Idempotent. Usage: pas_ndi_rxprobe.py <qcacld-3.0 dir>
"""
import sys

Q = sys.argv[1] if len(sys.argv) > 1 else "/work/b24n/qcacld-3.0"
F = Q + "/../qca-wifi-host-cmn/dp/wifi3.0/dp_rx_err.c"
MARK = "S23_RXPROBE"

C = r'''/* S23_RXPROBE: see src/qcacld-patch/pas_ndi_rxprobe.py */
#include <linux/moduleparam.h>
static bool passthru_native_rx = true;
module_param(passthru_native_rx, bool, 0644);
MODULE_PARM_DESC(passthru_native_rx, "enable the native-RX probe for PAS/NDI frames that reach the host without a peer");
static atomic64_t s23_rxp_null, s23_rxp_src[4], s23_rxp_reo[32], s23_rxp_rxdma[32];
static atomic_t s23_rxp_dumps = ATOMIC_INIT(0);
static int s23_rxp_last_peer = -1;
static u8 s23_rxp_last_hdr[24];

static int s23_rxp_stats_get(char *buf, const struct kernel_param *kp)
{
	int i, n = scnprintf(buf, PAGE_SIZE, "nullpeer=%lld src[0..3]=%lld,%lld,%lld,%lld last_peer_id=%d hdr=%*phN\nreo_err:",
			     (long long)atomic64_read(&s23_rxp_null),
			     (long long)atomic64_read(&s23_rxp_src[0]), (long long)atomic64_read(&s23_rxp_src[1]),
			     (long long)atomic64_read(&s23_rxp_src[2]), (long long)atomic64_read(&s23_rxp_src[3]),
			     s23_rxp_last_peer, (int)sizeof(s23_rxp_last_hdr), s23_rxp_last_hdr);
	for (i = 0; i < 32; i++)
		if (atomic64_read(&s23_rxp_reo[i]))
			n += scnprintf(buf + n, PAGE_SIZE - n, " %d=%lld", i, (long long)atomic64_read(&s23_rxp_reo[i]));
	n += scnprintf(buf + n, PAGE_SIZE - n, "\nrxdma_err:");
	for (i = 0; i < 32; i++)
		if (atomic64_read(&s23_rxp_rxdma[i]))
			n += scnprintf(buf + n, PAGE_SIZE - n, " %d=%lld", i, (long long)atomic64_read(&s23_rxp_rxdma[i]));
	return n + scnprintf(buf + n, PAGE_SIZE - n, "\n");
}
static const struct kernel_param_ops s23_rxp_stats_ops = { .get = s23_rxp_stats_get };
module_param_cb(passthru_rxprobe_stats, &s23_rxp_stats_ops, NULL, 0444);

static void s23_rx_probe(struct dp_soc *soc, qdf_nbuf_t nbuf, uint8_t *tlv, uint16_t peer_id,
			 union hal_wbm_err_info_u *e)
{
	uint8_t *hdr;

	if (!READ_ONCE(passthru_native_rx))
		return;
	atomic64_inc(&s23_rxp_null);
	atomic64_inc(&s23_rxp_src[e->info_bit.wbm_err_src & 3]);
	atomic64_inc(&s23_rxp_reo[e->info_bit.reo_err_code & 31]);
	atomic64_inc(&s23_rxp_rxdma[e->info_bit.rxdma_err_code & 31]);
	hdr = tlv + soc->rx_pkt_tlv_size;
	s23_rxp_last_peer = peer_id;
	if (qdf_nbuf_len(nbuf) >= soc->rx_pkt_tlv_size + sizeof(s23_rxp_last_hdr))
		memcpy(s23_rxp_last_hdr, hdr, sizeof(s23_rxp_last_hdr));
	if (atomic_read(&s23_rxp_dumps) < 200 && qdf_nbuf_len(nbuf) >= soc->rx_pkt_tlv_size + 48) {
		atomic_inc(&s23_rxp_dumps);
		pr_info("S23RXPROBE: peer_id=%u src=%u reo(psh=%u,err=%u) rxdma(psh=%u,err=%u) len=%u hdr=%*phN\n",
			peer_id, e->info_bit.wbm_err_src, e->info_bit.reo_psh_rsn, e->info_bit.reo_err_code,
			e->info_bit.rxdma_psh_rsn, e->info_bit.rxdma_err_code, qdf_nbuf_len(nbuf), 48, hdr);
	}
}

'''

s = open(F).read()
if MARK in s:
    print("pas_ndi_rxprobe: already applied")
    sys.exit(0)
call_old = "\t\tif (!txrx_peer)\n\t\t\tdp_info_rl(\"peer is null peer_id %u err_src %u, \"\n"
call_new = "\t\tif (!txrx_peer)\n\t\t\ts23_rx_probe(soc, nbuf, rx_tlv_hdr, peer_id, &wbm_err);\n" + call_old
fn_anchor = "\ndp_rx_wbm_err_process("
if s.count(call_old) != 1 or s.count(fn_anchor) != 1:
    sys.exit("pas_ndi_rxprobe: anchors not unique (%d, %d)" % (s.count(call_old), s.count(fn_anchor)))
s = s.replace(call_old, call_new)
# insert the helper before the function's return-type line (the line above "\ndp_rx_wbm_err_process(")
i = s.index(fn_anchor)
j = s.rfind("\n\n", 0, i)
j = s.rfind("\n/**", 0, i) if s.rfind("\n/**", 0, i) > j else j
s = s[:j + 1] + C + s[j + 1:]
open(F, "w").write(s)
print("pas_ndi_rxprobe: applied")

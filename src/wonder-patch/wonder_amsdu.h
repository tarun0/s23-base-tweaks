/* SPDX-License-Identifier: GPL-2.0 */
/*
 * A-MSDU splitter for the rxbridge. Pure C on byte buffers (needs only u8 and size_t) so it
 * builds in the kernel and in wonder_amsdu_test.c. Frame = radiotap(rtlen) + 802.11 [+ FCS].
 */
typedef void (*amsdu_emit_t)(void *ctx, const u8 *hdr, size_t hlen, const u8 *pl, size_t pllen,
			     int llcfix);

/* the S23 monitor copy of frames to us carries the AWDL LLC/SNAP header twice */
static int amsdu_llc_dup(const u8 *p, size_t n)
{
	static const u8 llc[8] = { 0xaa, 0xaa, 0x03, 0x00, 0x17, 0xf2, 0x08, 0x00 };

	return n >= 16 && !__builtin_memcmp(p, llc, 8) && !__builtin_memcmp(p + 8, llc, 8);
}

static int amsdu_rt_has_fcs(const u8 *rt, size_t rtlen)
{
	size_t off = 4, n = 0;	/* it_present words start at 4 */
	unsigned int present, flags_idx_ok;

	if (rtlen < 8)
		return 0;
	present = rt[4] | rt[5] << 8 | rt[6] << 16 | (unsigned int)rt[7] << 24;
	flags_idx_ok = present & 2;
	while (1) {	/* skip extended present words */
		unsigned int w = rt[off] | rt[off + 1] << 8 | rt[off + 2] << 16 | (unsigned int)rt[off + 3] << 24;

		off += 4;
		if (!(w & 0x80000000u))
			break;
		if (++n > 8 || off + 4 > rtlen)
			return 0;
	}
	if (!flags_idx_ok)
		return 0;
	if (present & 1)	/* TSFT: u64, 8-aligned */
		off = ((off + 7) & ~(size_t)7) + 8;
	return off < rtlen && (rt[off] & 0x10);	/* FLAGS: F_FCS */
}

/*
 * Returns 0: not an A-MSDU (feed unchanged), 1: valid, split (emit called per subframe if
 * emit != NULL; call once with NULL to validate first), -1: malformed (drop the frame).
 * emit gets a header copy buffer valid only during the call: 802.11 hdr with A-MSDU bit cleared.
 */
static int amsdu_split(const u8 *f, size_t len, size_t rtlen, amsdu_emit_t emit, void *ctx)
{
	const u8 *w;
	size_t wlen, hlen, pos, end, n = 0;
	u8 hdr[40];

	if (rtlen >= len)
		return 0;
	w = f + rtlen;
	wlen = len - rtlen;
	if (amsdu_rt_has_fcs(f, rtlen)) {
		if (wlen < 4)
			return 0;
		wlen -= 4;
	}
	if (wlen < 26 || (w[0] & 0x8c) != 0x88 || (w[1] & 0x40))	/* QoS data, not protected */
		return 0;
	hlen = 24 + 2;
	if ((w[1] & 3) == 3)
		hlen += 6;
	if (w[1] & 0x80)
		hlen += 4;
	if (wlen < hlen)
		return 0;
	if (!(w[hlen - ((w[1] & 0x80) ? 4 : 0) - 2] & 0x80))	/* QoS ctrl byte 0, bit 7 */
		return 0;
	if (hlen > sizeof(hdr))
		return -1;
	pos = hlen;
	end = wlen;
	while (pos < end) {
		size_t l, next;

		if (end - pos < 14)
			return -1;
		l = w[pos + 12] << 8 | w[pos + 13];
		if (l > end - pos - 14)
			return -1;
		if (emit) {
			size_t q = hlen - ((w[1] & 0x80) ? 4 : 0) - 2;

			__builtin_memcpy(hdr, w, hlen);
			hdr[q] &= ~0x80;
			int fx = amsdu_llc_dup(w + pos + 14, l);

			emit(ctx, hdr, hlen, w + pos + 14 + (fx ? 8 : 0), l - (fx ? 8 : 0), fx);
		}
		n++;
		next = pos + ((14 + l + 3) & ~(size_t)3);
		if (pos + 14 + l == end)
			break;			/* last subframe: no padding */
		if (next > end)
			return -1;
		pos = next;
	}
	return n ? 1 : -1;
}

/*
 * Non-A-MSDU unprotected data frame whose body starts with the doubled LLC: returns the body
 * offset in f (radiotap + 802.11 header); caller drops the 8 bytes there. 0 = nothing to fix.
 */
static size_t amsdu_dup_body(const u8 *f, size_t len, size_t rtlen)
{
	const u8 *w;
	size_t wlen, hlen;

	if (rtlen >= len)
		return 0;
	w = f + rtlen;
	wlen = len - rtlen - (amsdu_rt_has_fcs(f, rtlen) ? 4 : 0);
	if (wlen < 24 || (w[0] & 0x0c) != 0x08 || (w[1] & 0x40))
		return 0;
	hlen = 24 + (((w[1] & 3) == 3) ? 6 : 0);
	if (w[0] & 0x80)
		hlen += 2 + ((w[1] & 0x80) ? 4 : 0);
	if (wlen < hlen || !amsdu_llc_dup(w + hlen, wlen - hlen))
		return 0;
	return rtlen + hlen;
}

/*
 * 802.11 duplicate detection like a real receiver: unicast data frames only, keyed by
 * (addr2, TID or 0 for non-QoS) -> last seq-ctrl. Drop = retry bit set and same seq-ctrl.
 * 16 transmitters x 16 TIDs direct-mapped (a collision just evicts). Caller serialises.
 */
struct amsdu_dupent { u8 ta[6]; u8 valid; u16 sc; };
struct amsdu_dupcache { struct amsdu_dupent e[256]; };

static int amsdu_is_dup(struct amsdu_dupcache *c, const u8 *f, size_t len, size_t rtlen)
{
	const u8 *w;
	struct amsdu_dupent *e;
	unsigned int tid = 0;
	u16 sc;

	if (rtlen >= len || len - rtlen < 24)
		return 0;
	w = f + rtlen;
	if ((w[0] & 0x0c) != 0x08 || (w[4] & 1))	/* data, unicast only */
		return 0;
	if (w[0] & 0x80) {				/* QoS */
		size_t q = ((w[1] & 3) == 3) ? 30 : 24;

		if (len - rtlen < q + 2)
			return 0;
		tid = w[q] & 0xf;
	}
	sc = w[22] | w[23] << 8;
	e = &c->e[(((w[10] ^ w[11] ^ w[15]) & 0xf) << 4) | tid];
	if (e->valid && !__builtin_memcmp(e->ta, w + 10, 6) && e->sc == sc && (w[1] & 0x08))
		return 1;
	__builtin_memcpy(e->ta, w + 10, 6);
	e->sc = sc;
	e->valid = 1;
	return 0;
}

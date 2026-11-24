/* Host self-test for wonder_amsdu.h.  cc -Wall -o /tmp/amsdu_test wonder_amsdu_test.c && /tmp/amsdu_test */
#include <assert.h>
#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>
typedef uint8_t u8;
typedef uint16_t u16;
#include "wonder_amsdu.h"

static int cnt; static size_t lens[8]; static const u8 *pls[8]; static u8 qos0[8];
static int fixes;
static void emit(void *c, const u8 *h, size_t hl, const u8 *p, size_t pl, int fx)
{ (void)c; fixes += fx; assert(hl == 26); qos0[cnt] = h[24]; lens[cnt] = pl; pls[cnt++] = p; }

int main(void)
{
	static u8 f[512]; size_t o = 0, rt = 0x3c;
	const u8 hd[] = {0x88,0x08,0x3c,0x00, 0xf6,0x10,0xd6,0xec,0x71,0x35, 0x9e,0x0d,0x68,0x85,0xba,0x50,
		0x00,0x25,0x00,0xff,0x94,0x73, 0xa0,0x0a, 0x80,0x00};
	const u8 sf[] = {0xaa,0xaa,0x03,0x00,0x17,0xf2,0x08,0x00,0x03,0x04,0xbf,0x00,0x00,0x00,0x86,0xdd,0x60,0x03};
	f[2] = rt; f[3] = 0;			/* radiotap v0, len 0x3c, present=0 */
	o = rt; memcpy(f + o, hd, sizeof hd); o += sizeof hd;
	for (int i = 0; i < 2; i++) {	/* subframe 1: 100 bytes (+2 pad); subframe 2: 40 bytes, last */
		size_t l = i ? 40 : 100;
		memcpy(f + o, hd + 4, 6); memcpy(f + o + 6, hd + 10, 6);
		f[o + 12] = l >> 8; f[o + 13] = l; memcpy(f + o + 14, sf, sizeof sf);
		o += 14 + l; if (!i) o += 2;
	}
	assert(amsdu_split(f, o, rt, NULL, NULL) == 1);
	assert(amsdu_split(f, o, rt, emit, NULL) == 1);
	assert(cnt == 2 && lens[0] == 100 && lens[1] == 40);
	assert(!memcmp(pls[0], sf, sizeof sf) && !memcmp(pls[1], sf, sizeof sf));
	assert(qos0[0] == 0 && qos0[1] == 0);
	assert(amsdu_split(f, o - 1, rt, NULL, NULL) == -1);	/* truncated -> drop */
	f[rt + 24] = 0;						/* A-MSDU bit off -> unchanged */
	assert(amsdu_split(f, o, rt, NULL, NULL) == 0);
	/* doubled LLC inside A-MSDU subframe */
	{
		static u8 g[256]; size_t k = rt;
		const u8 dup[] = {0xaa,0xaa,0x03,0x00,0x17,0xf2,0x08,0x00,0xaa,0xaa,0x03,0x00,0x17,0xf2,0x08,0x00,0x03,0x04,0,0};
		const u8 ok[] = {0xaa,0xaa,0x03,0x00,0x17,0xf2,0x08,0x00,0x03,0x04};
		g[2] = rt; memcpy(g + k, hd, sizeof hd); k += sizeof hd;
		memcpy(g + k, hd + 4, 12); g[k + 12] = 0; g[k + 13] = sizeof dup; memcpy(g + k + 14, dup, sizeof dup);
		k += 14 + sizeof dup;
		cnt = 0; fixes = 0;
		assert(amsdu_split(g, k, rt, emit, NULL) == 1);
		assert(cnt == 1 && fixes == 1 && lens[0] == sizeof dup - 8 && !memcmp(pls[0], ok, sizeof ok));
		/* single (non-A-MSDU) frame, QoS ctrl 0 */
		static u8 h[256]; size_t m = rt;
		h[2] = rt; memcpy(h + m, hd, sizeof hd); h[m + 24] = 0; m += sizeof hd;
		memcpy(h + m, dup, sizeof dup); m += sizeof dup;
		assert(amsdu_split(h, m, rt, NULL, NULL) == 0);
		size_t b = amsdu_dup_body(h, m, rt);
		assert(b == rt + 26);
		memmove(h + 8, h, b);	/* what the kernel does, then pull 8 */
		assert(!memcmp(h + 8 + b, ok, sizeof ok));
	}
	/* duplicate detection */
	{
		static struct amsdu_dupcache dc; static u8 d[128]; size_t n = rt + sizeof hd;
		d[2] = rt; memcpy(d + rt, hd, sizeof hd); d[rt + 24] = 0x05; /* TID 5 */
		d[rt + 1] &= ~0x08;			/* capture has retry set; clear it */
		memset(&dc, 0, sizeof dc);
		assert(!amsdu_is_dup(&dc, d, n, rt));		/* first (retry bit off) */
		assert(!amsdu_is_dup(&dc, d, n, rt));		/* same seq, no retry -> pass */
		d[rt + 1] |= 0x08;				/* retry, same seq -> drop */
		assert(amsdu_is_dup(&dc, d, n, rt));
		assert(amsdu_is_dup(&dc, d, n, rt));
		d[rt + 22] += 0x10;				/* retry, new seq -> pass, then dup */
		assert(!amsdu_is_dup(&dc, d, n, rt));
		assert(amsdu_is_dup(&dc, d, n, rt));
		d[rt + 24] = 0x06;				/* other TID has its own state */
		assert(!amsdu_is_dup(&dc, d, n, rt));
		d[rt + 4] |= 1;					/* group addr1 untouched */
		assert(!amsdu_is_dup(&dc, d, n, rt) && !amsdu_is_dup(&dc, d, n, rt));
	}
	puts("amsdu self-test OK");
	return 0;
}

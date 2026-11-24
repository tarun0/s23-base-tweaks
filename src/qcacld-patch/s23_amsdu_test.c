/* host self-test: cc -I. -o /tmp/s23_amsdu_test s23_amsdu_test.c && /tmp/s23_amsdu_test */
#include <stdio.h>
#include <stdlib.h>
#include "s23_amsdu.h"

static uint8_t f[3][80];
static unsigned int fl[3];

static void mk(int i, unsigned int body)
{
	static const uint8_t llc[8] = {0xaa, 0xaa, 0x03, 0x00, 0x17, 0xf2, 0x08, 0x00};
	unsigned int k;

	memset(f[i], 0, sizeof(f[i]));
	f[i][0] = 0x88; f[i][1] = 0x00;			/* QoS data, no DS */
	memcpy(f[i] + 4, "\x02\x11\x22\x33\x44\x55", 6);	/* addr1 */
	memcpy(f[i] + 10, "\x02\xaa\xbb\xcc\xdd\xee", 6);	/* addr2 */
	memcpy(f[i] + 16, "\x02\xaa\xbb\xcc\xdd\xee", 6);	/* addr3 */
	f[i][24] = 0x03;					/* TID 3 */
	memcpy(f[i] + 26, llc, 8);
	for (k = 8; k < body; k++)
		f[i][26 + k] = (uint8_t)(i * 16 + k);
	fl[i] = 26 + body;
}

#define CHECK(c) do { if (!(c)) { printf("FAIL line %d: %s\n", __LINE__, #c); exit(1); } } while (0)

int main(void)
{
	const uint8_t *fr[3] = {f[0], f[1], f[2]};
	uint8_t out[512];
	unsigned int n, off;

	mk(0, 21); mk(1, 30); mk(2, 12);
	/* sizes: sub0 = 14+21=35 -> 36, sub1 = 14+30=44, sub2 = 14+12=26 (last, no pad) => 26 + 36 + 44 + 26 */
	n = s23_amsdu_build(out, sizeof(out), fr, fl, 3);
	CHECK(n == 26 + 36 + 44 + 26);
	CHECK(out[0] == 0x88 && (out[1] & 0x80) == 0 && (out[24] & 0x80) && (out[24] & 0xf) == 3);
	off = 26;
	CHECK(!memcmp(out + off, f[0] + 4, 6) && !memcmp(out + off + 6, f[0] + 10, 6));
	CHECK(out[off + 12] == 0 && out[off + 13] == 21);
	CHECK(!memcmp(out + off + 14, f[0] + 26, 21));
	CHECK(out[off + 35] == 0);			/* pad byte */
	off += 36;
	CHECK(out[off + 13] == 30 && !memcmp(out + off + 14, f[1] + 26, 30));
	off += 44;
	CHECK(out[off + 13] == 12 && !memcmp(out + off + 14, f[2] + 26, 12));
	CHECK(off + 26 == n);
	/* single frame: still well-formed, one subframe, no pad */
	n = s23_amsdu_build(out, sizeof(out), fr, fl, 1);
	CHECK(n == 26 + 35);
	/* too large */
	CHECK(s23_amsdu_build(out, 40, fr, fl, 3) == 0);
	CHECK(s23_amsdu_sub_len(21, 0) == 36 && s23_amsdu_sub_len(21, 1) == 35);
	printf("s23_amsdu self-test OK\n");
	return 0;
}

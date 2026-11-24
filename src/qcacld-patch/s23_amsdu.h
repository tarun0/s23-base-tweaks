/* SPDX-License-Identifier: GPL-2.0-only */
/* A-MSDU layout helpers for the PAS/NDI raw TX bridge (pas_ndi_amsdu_tx.py). No kernel deps; host-testable
 * with s23_amsdu_test.c.
 *
 * Input frames are complete 802.11 QoS data frames, no DS (FC 0x0088), 26-byte header, body = LLC/SNAP + payload.
 * Output = header of the FIRST frame (QoS control byte 0 bit 7 "A-MSDU present" set, FC Order bit clear) followed by
 *   per frame:  DA(6)=addr1  SA(6)=addr2  Length(2, big endian) = body length  body  [pad to 4 bytes, not after the last]
 */
#ifndef S23_AMSDU_H
#define S23_AMSDU_H
#ifdef __KERNEL__
#include <linux/types.h>
#include <linux/string.h>
#else
#include <stdint.h>
#include <string.h>
#endif

#define S23_AMSDU_HDR 26			/* 802.11 QoS header, no DS */
#define S23_AMSDU_SUBHDR 14
#define S23_AMSDU_MAX_BYTES 7935		/* max A-MSDU payload (HT/VHT 7935) */
#define S23_AMSDU_HARD_MAX 16

/* bytes one subframe takes in the A-MSDU, given the body length; padded unless last */
static inline unsigned int s23_amsdu_sub_len(unsigned int body_len, int last)
{
	unsigned int n = S23_AMSDU_SUBHDR + body_len;

	return last ? n : (n + 3) & ~3u;
}

/* write header copy + flag bits */
static inline void s23_amsdu_put_hdr(uint8_t *out, const uint8_t *first_hdr)
{
	memcpy(out, first_hdr, S23_AMSDU_HDR);
	out[1] &= (uint8_t)~0x80;	/* Order bit clear */
	out[24] |= 0x80;		/* QoS control: A-MSDU present */
}

/* write one subframe header at out (14 bytes); returns the offset of the body */
static inline unsigned int s23_amsdu_put_sub(uint8_t *out, const uint8_t *da, const uint8_t *sa, unsigned int body_len)
{
	memcpy(out, da, 6);
	memcpy(out + 6, sa, 6);
	out[12] = (uint8_t)(body_len >> 8);
	out[13] = (uint8_t)(body_len & 0xff);
	return S23_AMSDU_SUBHDR;
}

/* flat builder (tests): frames[i] points at a full 802.11 frame of lens[i] bytes. Returns total length or 0 on error. */
static inline unsigned int s23_amsdu_build(uint8_t *out, unsigned int out_cap, const uint8_t *const *frames,
					   const unsigned int *lens, unsigned int n)
{
	unsigned int i, off = S23_AMSDU_HDR, sub, body;

	if (!n || n > S23_AMSDU_HARD_MAX)
		return 0;
	for (i = 0, sub = 0; i < n; i++) {
		if (lens[i] <= S23_AMSDU_HDR)
			return 0;
		sub += s23_amsdu_sub_len(lens[i] - S23_AMSDU_HDR, i == n - 1);
	}
	if (sub > S23_AMSDU_MAX_BYTES || S23_AMSDU_HDR + sub > out_cap)
		return 0;
	s23_amsdu_put_hdr(out, frames[0]);
	for (i = 0; i < n; i++) {
		body = lens[i] - S23_AMSDU_HDR;
		off += s23_amsdu_put_sub(out + off, frames[i] + 4, frames[i] + 10, body);
		memcpy(out + off, frames[i] + S23_AMSDU_HDR, body);
		off += body;
		if (i != n - 1)
			while ((off - S23_AMSDU_HDR) & 3)
				out[off++] = 0;
	}
	return off;
}
#endif

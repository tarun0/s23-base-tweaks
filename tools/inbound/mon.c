/* mon.c - monitor-mode probe for the S23 (qca6490) stock driver.
 *
 * Build: aarch64-linux-android34-clang -static -O2 -o mon mon.c
 *
 *   mon sniff <if> <secs>     receive frames, print radiotap channel, type histogram,
 *                             and the SSID/BSSID of the first beacons seen
 *   mon send <if>             send one broadcast probe request, print errno and the
 *                             interface tx counters before/after
 *   mon stats <if>            print rx/tx/dropped counters and operstate
 *
 * The radiotap channel is printed because that is the only direct proof of which
 * channel the (driver-side) monitor vdev is really tuned to.
 */
#include <arpa/inet.h>
#include <errno.h>
#include <net/if.h>
#include <netinet/in.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>
#include <fcntl.h>
#include <linux/if_ether.h>
#include <linux/if_packet.h>

struct rtap { unsigned char ver, pad; unsigned short len; unsigned int present; } __attribute__((packed));

static int getmac(const char *ifn, unsigned char *mac)
{
	struct ifreq ifr; int s = socket(AF_INET, SOCK_DGRAM, 0);
	if (s < 0) return -1;
	memset(&ifr, 0, sizeof(ifr)); strncpy(ifr.ifr_name, ifn, IFNAMSIZ - 1);
	if (ioctl(s, SIOCGIFHWADDR, &ifr) < 0) { close(s); return -1; }
	memcpy(mac, ifr.ifr_hwaddr.sa_data, 6); close(s); return 0;
}

static int open_if(const char *ifn)
{
	int s = socket(AF_PACKET, SOCK_RAW, htons(ETH_P_ALL));
	struct sockaddr_ll sll;
	if (s < 0) return -1;
	memset(&sll, 0, sizeof(sll));
	sll.sll_family = AF_PACKET; sll.sll_protocol = htons(ETH_P_ALL);
	sll.sll_ifindex = if_nametoindex(ifn);
	if (sll.sll_ifindex == 0) { close(s); return -1; }
	if (bind(s, (struct sockaddr *)&sll, sizeof(sll)) < 0) { close(s); return -1; }
	return s;
}

static unsigned long stat_of(const char *ifn, const char *name)
{
	char p[256], b[64]; int fd; ssize_t n;
	snprintf(p, sizeof(p), "/sys/class/net/%s/statistics/%s", ifn, name);
	fd = open(p, 0);
	if (fd < 0) return 0;
	n = read(fd, b, sizeof(b) - 1); close(fd);
	if (n <= 0) return 0;
	b[n] = 0; return strtoul(b, NULL, 10);
}

static void stats(const char *ifn)
{
	printf("stats: rx_packets=%lu tx_packets=%lu rx_dropped=%lu tx_dropped=%lu rx_bytes=%lu tx_bytes=%lu\n",
	       stat_of(ifn, "rx_packets"), stat_of(ifn, "tx_packets"),
	       stat_of(ifn, "rx_dropped"), stat_of(ifn, "tx_dropped"),
	       stat_of(ifn, "rx_bytes"), stat_of(ifn, "tx_bytes"));
}

/* returns offset of the 802.11 header inside a radiotap frame, or -1 */
static int rtap_hdrlen(const unsigned char *b, int r, unsigned short *freq)
{
	int len, i, off = 0;
	unsigned int present;
	if (r < 8) return -1;
	len = b[2] | (b[3] << 8);
	if (len <= 4 || len > r) return -1;
	present = b[4] | (b[5] << 8) | (b[6] << 16) | ((unsigned) b[7] << 24);
	off = 8;
	/* word 0 field order, only when present bit set */
	if (present & (1u << 0)) off += 8;      /* TSFT    */
	if (present & (1u << 1)) off += 1;      /* FLAGS   */
	if (present & (1u << 2)) off += 1;      /* RATE    */
	if (present & (1u << 3)) {              /* CHANNEL */
		if (off + 4 <= len && freq) *freq = b[off] | (b[off + 1] << 8);
	}
	(void) i;
	return len;
}

static void sniff(const char *ifn, int secs, const unsigned char *match)
{
	unsigned char buf[8192];
	struct timeval tv = { 0, 300000 };
	int s = open_if(ifn), total = 0, shown = 0, bc = 0, other = 0;
	time_t end = time(NULL) + secs;
	int hist[4][16]; memset(hist, 0, sizeof(hist));
	int to_us = 0, presp = 0, shown_act = 0;
	unsigned short fseen = 0; int fn = 0;
	if (s < 0) { perror("socket"); return; }
	setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
	while (time(NULL) < end) {
		int r = recv(s, buf, sizeof(buf), 0);
		unsigned short f = 0;
		int rl, t, st;
		unsigned char *fr;
		if (r <= 0) continue;
		total++;
		rl = rtap_hdrlen(buf, r, &f);
		if (f) { if (f != fseen) { fseen = f; fn++; } }
		if (rl < 0 || rl + 24 > r) { other++; continue; }
		fr = buf + rl;
		t = (fr[0] >> 2) & 3; st = (fr[0] >> 4) & 15;
		hist[t][st]++;
		if (t == 0 && st == 5) presp++;
		if (match && t == 0 && (st == 5 || st == 8 || st == 13)) {
			/* RA is bytes 4..9 of the 802.11 header: report frames addressed to us */
			if (!memcmp(fr + 4, match, 6)) {
				to_us++;
				printf("  frame to us: subtype %d len %d\n", st, r - rl);
			}
		}
		if (t == 0 && st == 13 && shown_act < 12 && r - rl >= 24 + 8) {
			/* action frame: print source and the first 8 body bytes (AWDL uses Apple OUI 00:17:f2) */
			printf("  act: src %02x:%02x:%02x:%02x:%02x:%02x len %d body %02x %02x %02x %02x %02x %02x %02x %02x\n",
			       fr[10], fr[11], fr[12], fr[13], fr[14], fr[15], r - rl,
			       fr[24], fr[25], fr[26], fr[27], fr[28], fr[29], fr[30], fr[31]);
			shown_act++;
		}
		if (t == 0 && st == 8) {   /* beacon */
			bc++;
			if (shown < 10) {
				int o = 24 + 12; /* hdr + fixed params */
				char ssid[33] = ""; int sl = 0;
				while (o + 2 <= r - rl) {
					int tid = fr[o], tlen = fr[o + 1];
					if (tid == 0) {            /* SSID element */
						if (tlen > 32) tlen = 32;
						memcpy(ssid, (char *) fr + o + 2, tlen);
						sl = tlen;
						break;
					}
					o += 2 + tlen;
				}
				ssid[sl] = 0;
				printf("  bcn: bssid %02x:%02x:%02x:%02x:%02x:%02x ssid '%s' len %d\n",
				       fr[10], fr[11], fr[12], fr[13], fr[14], fr[15], ssid, r - rl);
				shown++;
			}
		}
	}
	printf("radiotap channel freq seen: %u (distinct %d)\n", fseen, fn);
	printf("frames %d (beacons %d, malformed %d)\n", total, bc, other);
	printf("probe responses to anyone: %d, frames addressed to us: %d\n", presp, to_us);
	printf("type histogram: mgmt bcn=%d prb=%d auth=%d asoc=%d act=%d | ctrl %d,%d,%d | data %d\n",
	       hist[0][8], hist[0][4], hist[0][11], hist[0][0], hist[0][13],
	       hist[1][12], hist[1][13], hist[1][11], hist[2][0] + hist[2][8]);
	close(s);
}

static int do_send(const char *ifn)
{
	unsigned char mac[6], frame[128];
	struct rtap rt = { 0, 0, 8, 0 };
	struct sockaddr_ll sll; int s, n = 0;

	if (getmac(ifn, mac) < 0) { perror("mac"); return 1; }
	if ((s = open_if(ifn)) < 0) { perror("socket"); return 1; }
	memcpy(frame + n, &rt, sizeof(rt)); n += sizeof(rt);
	frame[n++] = 0x40; frame[n++] = 0x00;             /* probe request */
	frame[n++] = 0; frame[n++] = 0;                   /* duration */
	memset(frame + n, 0xff, 6); n += 6;               /* DA broadcast */
	memcpy(frame + n, mac, 6); n += 6;                /* SA */
	memset(frame + n, 0xff, 6); n += 6;               /* BSSID broadcast */
	frame[n++] = 0; frame[n++] = 0;                   /* seq */
	frame[n++] = 0; frame[n++] = 0;                   /* SSID IE (wildcard) */
	frame[n++] = 0x01; frame[n++] = 0x04;             /* supported rates */
	frame[n++] = 0x02; frame[n++] = 0x04; frame[n++] = 0x0b; frame[n++] = 0x16;

	stats(ifn);
	memset(&sll, 0, sizeof(sll));
	sll.sll_family = AF_PACKET; sll.sll_ifindex = if_nametoindex(ifn);
	sll.sll_halen = 6; memset(sll.sll_addr, 0xff, 6);
	if (sendto(s, frame, n, 0, (struct sockaddr *)&sll, sizeof(sll)) < 0) {
		printf("sendto failed: errno=%d (%s)\n", errno, strerror(errno));
		close(s); return 1;
	}
	printf("sendto ok: %d bytes (radiotap 8 + probe request %d)\n", n, n - 8);
	usleep(300000);
	stats(ifn);
	close(s); return 0;
}

int main(int argc, char **argv)
{
	if ((argc == 4 || argc == 5) && !strcmp(argv[1], "sniff")) {
		unsigned char m[6]; unsigned char *mp = NULL;
		if (argc == 5) {
			unsigned v[6]; int k;
			if (6 == sscanf(argv[4], "%x:%x:%x:%x:%x:%x",
					&v[0], &v[1], &v[2], &v[3], &v[4], &v[5])) {
				for (k = 0; k < 6; k++) m[k] = (unsigned char) v[k];
				mp = m;
			}
		}
		sniff(argv[2], atoi(argv[3]), mp); return 0;
	}
	if (argc == 3 && !strcmp(argv[1], "send")) return do_send(argv[2]);
	if (argc == 3 && !strcmp(argv[1], "stats")) { stats(argv[2]); return 0; }
	fprintf(stderr, "usage: %s sniff <if> <secs> | send <if> | stats <if>\n", argv[0]);
	return 2;
}

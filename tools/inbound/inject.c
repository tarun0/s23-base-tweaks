/* Minimal 802.11 monitor inject/capture for the S23 probe.
 * Build: aarch64-linux-android34-clang -static -O2 -o inject inject.c
 *   inject inject <ifname>         send a broadcast probe request through a monitor interface
 *   inject capture <ifname> <sec>   count 802.11 frames received for <sec> seconds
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
	if (s < 0) return -1;
	struct sockaddr_ll sll; memset(&sll, 0, sizeof(sll));
	sll.sll_family = AF_PACKET; sll.sll_protocol = htons(ETH_P_ALL);
	sll.sll_ifindex = if_nametoindex(ifn);
	if (sll.sll_ifindex == 0) { close(s); return -1; }
	if (bind(s, (struct sockaddr *)&sll, sizeof(sll)) < 0) { close(s); return -1; }
	return s;
}

static int do_inject(const char *ifn)
{
	unsigned char mac[6], frame[128];
	struct rtap rt = { 0, 0, 8, 0 };
	struct sockaddr_ll sll; int s, n = 0;

	if (getmac(ifn, mac) < 0) { perror("mac"); return 1; }
	if ((s = open_if(ifn)) < 0) { perror("socket"); return 1; }
	memcpy(frame + n, &rt, sizeof(rt)); n += sizeof(rt);
	/* probe request: fc 0x0040, dur 0, DA broadcast, SA own, BSSID broadcast, seq 0, SSID IE wildcard */
	frame[n++] = 0x40; frame[n++] = 0x00; frame[n++] = 0; frame[n++] = 0;
	memset(frame + n, 0xff, 6); n += 6;
	memcpy(frame + n, mac, 6); n += 6;
	memset(frame + n, 0xff, 6); n += 6;
	frame[n++] = 0; frame[n++] = 0;
	frame[n++] = 0; frame[n++] = 0;          /* SSID IE, length 0 */

	memset(&sll, 0, sizeof(sll));
	sll.sll_family = AF_PACKET; sll.sll_ifindex = if_nametoindex(ifn);
	sll.sll_halen = 6; memset(sll.sll_addr, 0xff, 6);
	if (sendto(s, frame, n, 0, (struct sockaddr *)&sll, sizeof(sll)) < 0) { perror("sendto"); close(s); return 1; }
	printf("injected probe request (%d bytes) on %s\n", n, ifn);
	close(s); return 0;
}

static int do_capture(const char *ifn, int secs)
{
	unsigned char buf[4096]; struct timeval tv = { 0, 400000 };
	int s = open_if(ifn), total = 0, shown = 0; time_t end = time(NULL) + secs;
	if (s < 0) { perror("socket"); return 1; }
	setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
	while (time(NULL) < end) {
		int r = recv(s, buf, sizeof(buf), 0);
		if (r < 0) continue;
		total++;
		if (shown < 8 && r > 4) {
			int rl = buf[2] | (buf[3] << 8);
			if (rl + 2 < r) {
				unsigned char *f = buf + rl;
				printf("  frame %d: len=%d fc=%02x%02x type=%d subtype=%d\n",
				       total, r, f[1], f[0], (f[0] >> 2) & 3, (f[0] >> 4) & 15);
				shown++;
			}
		}
	}
	printf("captured %d frames on %s in %ds\n", total, ifn, secs);
	close(s); return 0;
}

int main(int argc, char **argv)
{
	if (argc == 3 && !strcmp(argv[1], "inject")) return do_inject(argv[2]);
	if (argc == 4 && !strcmp(argv[1], "capture")) return do_capture(argv[2], atoi(argv[3]));
	fprintf(stderr, "usage: %s inject <ifname> | capture <ifname> <seconds>\n", argv[0]);
	return 2;
}

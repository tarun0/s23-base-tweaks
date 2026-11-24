/* Minimal nl80211 helper (no libnl): rename a phy, create/delete a monitor interface, set a channel.
 * Used to test whether the S23's stock qca6490 driver can host the "wonder" interface Mosey wants.
 * Build: aarch64-linux-android34-clang -static -O2 -o nl80211tool nl80211tool.c
 * Usage: nl80211tool rename <phyindex> <newname>
 *        nl80211tool addmon <phyindex> <ifname> [otherbss]   (otherbss: NL80211_MNTR_FLAG_OTHER_BSS, STA+MON path)
 *        nl80211tool del <ifname>
 *        nl80211tool setchan <ifname> <freq_mhz>
 *        nl80211tool getphy <phyindex>     (prints the phy name)
 */
#include <errno.h>
#include <net/if.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>
#include <linux/netlink.h>
#include <linux/genetlink.h>
#include <linux/nl80211.h>

#ifndef NLA_OK
#define NLA_OK(nla, len) ((len) >= (int)sizeof(struct nlattr) && \
                          (nla)->nla_len >= sizeof(struct nlattr) && (nla)->nla_len <= (len))
#define NLA_NEXT(nla, len) ((len) -= NLA_ALIGN((nla)->nla_len), \
                            (struct nlattr *)((char *)(nla) + NLA_ALIGN((nla)->nla_len)))
#endif

static int fd;
static unsigned short fam;
static unsigned int seq = 1;

static void put(struct nlmsghdr *n, int maxlen, int type, const void *data, int len)
{
	int off = NLMSG_ALIGN(n->nlmsg_len);
	int alen = NLA_ALIGN(NLA_HDRLEN + len);
	struct nlattr *a;

	if (off + alen > maxlen) { fprintf(stderr, "attr overflow\n"); exit(2); }
	a = (struct nlattr *)((char *)n + off);
	a->nla_type = type;
	a->nla_len = NLA_HDRLEN + len;
	if (len) memcpy((char *)a + NLA_HDRLEN, data, len);
	memset((char *)a + NLA_HDRLEN + len, 0, alen - NLA_HDRLEN - len);
	n->nlmsg_len = off + alen;
}

static void put_u32(struct nlmsghdr *n, int maxlen, int type, unsigned int v) { put(n, maxlen, type, &v, 4); }
static void put_str(struct nlmsghdr *n, int maxlen, int type, const char *s) { put(n, maxlen, type, s, strlen(s) + 1); }

/* returns the NLMSG_ERROR code (0 = ok) or the parsed family id for GETFAMILY */
static int talk(struct nlmsghdr *n, int want_family)
{
	char buf[8192];
	struct sockaddr_nl sa = { .nl_family = AF_NETLINK };
	struct iovec iov = { n, n->nlmsg_len };
	struct msghdr msg = { &sa, sizeof(sa), &iov, 1, NULL, 0, 0 };
	int got = -1;

	if (sendmsg(fd, &msg, 0) < 0) return -errno;
	for (;;) {
		int r = recv(fd, buf, sizeof(buf), 0);
		struct nlmsghdr *h;
		if (r < 0) return -errno;
		for (h = (struct nlmsghdr *)buf; NLMSG_OK(h, r); h = NLMSG_NEXT(h, r)) {
			if (h->nlmsg_type == NLMSG_ERROR) {
				struct nlmsgerr *e = NLMSG_DATA(h);
				return e->error;
			}
			if (want_family && h->nlmsg_type == GENL_ID_CTRL) {
				struct genlmsghdr *g = NLMSG_DATA(h);
				int len = h->nlmsg_len - NLMSG_LENGTH(GENL_HDRLEN);
				struct nlattr *a = (struct nlattr *)((char *)g + GENL_HDRLEN);
				for (; NLA_OK(a, len); a = NLA_NEXT(a, len))
					if (a->nla_type == CTRL_ATTR_FAMILY_ID) {
						got = *(unsigned short *)((char *)a + NLA_HDRLEN);
						return got;
					}
			}
		}
	}
}

static int resolve_family(void)
{
	struct { struct nlmsghdr n; struct genlmsghdr g; char b[256]; } req;
	int r;
	memset(&req, 0, sizeof(req));
	req.n.nlmsg_len = NLMSG_LENGTH(GENL_HDRLEN);
	req.n.nlmsg_type = GENL_ID_CTRL;
	req.n.nlmsg_flags = NLM_F_REQUEST;
	req.n.nlmsg_seq = seq++;
	req.g.cmd = CTRL_CMD_GETFAMILY;
	req.g.version = 1;
	put_str(&req.n, sizeof(req), CTRL_ATTR_FAMILY_NAME, "nl80211");
	r = talk(&req.n, 1);
	if (r < 0) { fprintf(stderr, "nl80211 family: %s\n", strerror(-r)); return -1; }
	fam = r;
	return 0;
}

static int mntr_otherbss;

static int cmd_attrs(int cmd, unsigned int phy, const char *name, int iftype,
                     int ifindex, int freq, const char *newname)
{
	struct { struct nlmsghdr n; struct genlmsghdr g; char b[512]; } req;
	int r;
	memset(&req, 0, sizeof(req));
	req.n.nlmsg_len = NLMSG_LENGTH(GENL_HDRLEN);
	req.n.nlmsg_type = fam;
	req.n.nlmsg_flags = NLM_F_REQUEST | NLM_F_ACK;
	req.n.nlmsg_seq = seq++;
	req.g.cmd = cmd;
	req.g.version = 1;
	if (phy != (unsigned)-1) put_u32(&req.n, sizeof(req), NL80211_ATTR_WIPHY, phy);
	if (name) put_str(&req.n, sizeof(req), NL80211_ATTR_IFNAME, name);
	if (iftype) put_u32(&req.n, sizeof(req), NL80211_ATTR_IFTYPE, iftype);
	if (ifindex) put_u32(&req.n, sizeof(req), NL80211_ATTR_IFINDEX, ifindex);
	if (freq) put_u32(&req.n, sizeof(req), NL80211_ATTR_WIPHY_FREQ, freq);
	if (newname) put_str(&req.n, sizeof(req), NL80211_ATTR_WIPHY_NAME, newname);
	if (mntr_otherbss) {	/* nested MNTR_FLAGS { OTHER_BSS (flag, no payload) } */
		struct nlattr *o = (struct nlattr *)((char *)&req.n + NLMSG_ALIGN(req.n.nlmsg_len));
		struct nlattr *i = o + 1;
		o->nla_type = NL80211_ATTR_MNTR_FLAGS | NLA_F_NESTED; o->nla_len = 2 * NLA_HDRLEN;
		i->nla_type = NL80211_MNTR_FLAG_OTHER_BSS; i->nla_len = NLA_HDRLEN;
		req.n.nlmsg_len = NLMSG_ALIGN(req.n.nlmsg_len) + o->nla_len;
	}
	r = talk(&req.n, 0);
	return r;
}

/* NL80211_CMD_GET_INTERFACE -> NL80211_ATTR_WIPHY_FREQ, or -errno */
static int get_freq(unsigned int ifindex)
{
	struct { struct nlmsghdr n; struct genlmsghdr g; char b[128]; } req;
	char buf[8192];
	struct sockaddr_nl sa = { .nl_family = AF_NETLINK };
	struct iovec iov;
	struct msghdr msg;
	int r;

	memset(&req, 0, sizeof(req));
	req.n.nlmsg_len = NLMSG_LENGTH(GENL_HDRLEN);
	req.n.nlmsg_type = fam;
	req.n.nlmsg_flags = NLM_F_REQUEST;
	req.n.nlmsg_seq = seq++;
	req.g.cmd = NL80211_CMD_GET_INTERFACE;
	req.g.version = 1;
	put_u32(&req.n, sizeof(req), NL80211_ATTR_IFINDEX, ifindex);
	memset(&msg, 0, sizeof(msg));
	iov.iov_base = &req; iov.iov_len = req.n.nlmsg_len;
	msg.msg_name = &sa; msg.msg_namelen = sizeof(sa); msg.msg_iov = &iov; msg.msg_iovlen = 1;
	if (sendmsg(fd, &msg, 0) < 0) return -errno;
	r = recv(fd, buf, sizeof(buf), 0);
	if (r < 0) return -errno;
	for (struct nlmsghdr *h = (struct nlmsghdr *)buf; NLMSG_OK(h, r); h = NLMSG_NEXT(h, r)) {
		struct genlmsghdr *g;
		struct nlattr *a;
		int len;
		if (h->nlmsg_type == NLMSG_ERROR) return ((struct nlmsgerr *)NLMSG_DATA(h))->error;
		if (h->nlmsg_type != fam) continue;
		g = NLMSG_DATA(h);
		len = h->nlmsg_len - NLMSG_LENGTH(GENL_HDRLEN);
		a = (struct nlattr *)((char *)g + GENL_HDRLEN);
		for (; NLA_OK(a, len); a = NLA_NEXT(a, len))
			if (a->nla_type == NL80211_ATTR_WIPHY_FREQ)
				return *(unsigned int *)((char *)a + NLA_HDRLEN);
	}
	return -ENOENT;
}

int main(int argc, char **argv)
{
	struct sockaddr_nl sa = { .nl_family = AF_NETLINK };
	int r;

	if (argc < 2) { fprintf(stderr, "usage: %s rename|addmon|del|setchan|getphy ...\n", argv[0]); return 2; }
	fd = socket(AF_NETLINK, SOCK_RAW, NETLINK_GENERIC);
	if (fd < 0) { perror("socket"); return 1; }
	if (bind(fd, (struct sockaddr *)&sa, sizeof(sa)) < 0) { perror("bind"); return 1; }
	if (resolve_family()) return 1;

	if (!strcmp(argv[1], "rename") && argc == 4) {
		r = cmd_attrs(NL80211_CMD_SET_WIPHY, atoi(argv[2]), NULL, 0, 0, 0, argv[3]);
	} else if (!strcmp(argv[1], "addif") && argc == 5) {
		r = cmd_attrs(NL80211_CMD_NEW_INTERFACE, atoi(argv[2]), argv[3], atoi(argv[4]), 0, 0, NULL);
	} else if (!strcmp(argv[1], "addmon") && (argc == 4 || (argc == 5 && !strcmp(argv[4], "otherbss")))) {
		mntr_otherbss = argc == 5;
		r = cmd_attrs(NL80211_CMD_NEW_INTERFACE, atoi(argv[2]), argv[3], NL80211_IFTYPE_MONITOR, 0, 0, NULL);
	} else if (!strcmp(argv[1], "del") && argc == 3) {
		unsigned int idx = if_nametoindex(argv[2]);
		if (!idx) { fprintf(stderr, "no interface %s\n", argv[2]); return 1; }
		r = cmd_attrs(NL80211_CMD_DEL_INTERFACE, (unsigned)-1, NULL, 0, idx, 0, NULL);
	} else if (!strcmp(argv[1], "setchan") && argc == 4) {
		unsigned int idx = if_nametoindex(argv[2]);
		if (!idx) { fprintf(stderr, "no interface %s\n", argv[2]); return 1; }
		r = cmd_attrs(NL80211_CMD_SET_WIPHY, (unsigned)-1, NULL, 0, idx, atoi(argv[3]), NULL);
	} else if (!strcmp(argv[1], "setphy") && argc == 4) {
		r = cmd_attrs(NL80211_CMD_SET_WIPHY, atoi(argv[2]), NULL, 0, 0, atoi(argv[3]), NULL);
	} else if (!strcmp(argv[1], "getchan") && argc == 3) {
		unsigned int idx = if_nametoindex(argv[2]);
		if (!idx) { fprintf(stderr, "no interface %s\n", argv[2]); return 1; }
		r = get_freq(idx);
		if (r <= 0) { fprintf(stderr, "getchan: %s (%d)\n", strerror(-r), -r); return 1; }
		printf("%d\n", r);
		return 0;
	} else if (!strcmp(argv[1], "getphy") && argc == 3) {
		char p[64], b[64];
		FILE *f;
		snprintf(p, sizeof(p), "/sys/class/ieee80211/phy%s/name", argv[2]);
		f = fopen(p, "r");
		if (!f) { perror(p); return 1; }
		if (fgets(b, sizeof(b), f)) printf("%s", b);
		fclose(f);
		return 0;
	} else {
		fprintf(stderr, "bad arguments\n"); return 2;
	}
	if (r < 0) { fprintf(stderr, "%s: %s (%d)\n", argv[1], strerror(-r), -r); return 1; }
	printf("%s: ok\n", argv[1]);
	return 0;
}

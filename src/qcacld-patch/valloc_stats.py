#!/usr/bin/env python3
"""Take the per-call station-stats buffer from vmalloc instead of kmalloc.

cds_dp_get_vdev_stats() allocates a struct cdp_vdev_stats (an order-4, 64 KB kmalloc) on every
station-info / link-stats query from hostapd and wificond, and on a long-running phone that block is
often not there: 124 "page allocation failure: order:4" warnings in one day, each one a failed
stats query. The buffer is only filled and read by the CPU inside this function (no DMA), and every
caller is process context (the failures were all GFP_KERNEL), so vmalloc is safe. This is the same
call-site-local change ENABLE_VALLOC_REPLACE_MALLOC makes for qdf_mem_common_alloc() users, applied to
a qdf_mem_malloc() user that switch doesn't cover. Idempotent. Usage: valloc_stats.py <qcacld-3.0 dir>
"""
import sys

Q = sys.argv[1] if len(sys.argv) > 1 else "/work/b24n/qcacld-3.0"
F = Q + "/core/cds/src/cds_api.c"
s = open(F).read()
if "S23_VALLOC_STATS" in s:
    print("valloc_stats: already applied")
    sys.exit(0)
start = s.find("cds_dp_get_vdev_stats(uint8_t vdev_id, struct cds_vdev_dp_stats *stats)\n{")
end = s.find("\n}\n", start)
if start < 0 or end < 0:
    sys.exit("valloc_stats: cds_dp_get_vdev_stats not found (source drifted?)")
body = s[start:end]
old_a = "\tvdev_stats = qdf_mem_malloc(sizeof(*vdev_stats));\n"
old_f = "\tqdf_mem_free(vdev_stats);\n"
if body.count(old_a) != 1 or body.count(old_f) != 1:
    sys.exit("valloc_stats: expected one alloc and one free in cds_dp_get_vdev_stats")
body = body.replace(old_a, "\t/* S23_VALLOC_STATS: 64 KB, CPU-only, process context */\n"
                           "\tvdev_stats = qdf_mem_valloc(sizeof(*vdev_stats));\n")
body = body.replace(old_f, "\tqdf_mem_vfree(vdev_stats);\n")
open(F, "w").write(s[:start] + body + s[end:])
print("valloc_stats: applied")

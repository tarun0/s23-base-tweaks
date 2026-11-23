#!/usr/bin/env python3
"""Rename the seven 5.15-unresolvable kernel-API call sites in the S24 qcacld copy to the
s23_compat_* replacements provided by s23_kapi_compat.h, and include that header from the six
files that need it (at the end of their include block, not with -include: see the header).

Renaming instead of #define-ing the kernel names keeps the replacements free of any collision
with the 5.15 prototypes of the same names (netdevice.h/mm.h/stacktrace.h/cfg80211.h all declare
them), so the compat header stays a plain set of static inlines.

Idempotent. Usage: python3 s23_kapi_callsites.py /work/b24
"""
import os
import re
import sys

B = sys.argv[1] if len(sys.argv) > 1 else "/work/b24"
Q = os.path.join(B, "qcacld-3.0")
C = os.path.join(B, "qca-wifi-host-cmn")

# (file, [(regex, replacement, human name)]); the lookbehind keeps longer identifiers such as
# hdd_regulatory_set_wiphy_regd_sync(), qdf_nbuf_page_frag_alloc() or __page_frag_cache_drain()
# from being rewritten by accident.
HITS = [
    ("core/hdd/src/wlan_hdd_wondertap.c", [
        (r"(?<![A-Za-z0-9_])dev_open\(", "s23_compat_dev_open(", "dev_open"),
    ]),
    # regulatory_set_wiphy_regd_sync() is NOT renamed: 5.15 exports the same function and the
    # phone's cfg80211.ko publishes its CRC (0xb7f3691c), so the call site stays untouched.
    ("core/hdd/src/wlan_hdd_cfg80211.c", [
        (r"(?<![A-Za-z0-9_])cfg80211_tid_to_link_map_change\(",
         "s23_compat_cfg80211_tid_to_link_map_change(", "cfg80211_tid_to_link_map_change"),
    ]),
    ("../qca-wifi-host-cmn/qdf/linux/src/qdf_threads.c", [
        (r"(?<![A-Za-z0-9_])stack_trace_save_tsk\(", "s23_compat_stack_trace_save_tsk(",
         "stack_trace_save_tsk"),
        (r"(?<![A-Za-z0-9_])stack_trace_print\(", "s23_compat_stack_trace_print(",
         "stack_trace_print"),
    ]),
    ("../qca-wifi-host-cmn/qdf/linux/src/qdf_nbuf.c", [
        (r"(?<![A-Za-z0-9_])page_frag_alloc\(", "s23_compat_page_frag_alloc(",
         "page_frag_alloc"),
        (r"(?<![A-Za-z0-9_])page_frag_free\(", "s23_compat_page_frag_free(", "page_frag_free"),
    ]),
    ("../qca-wifi-host-cmn/qdf/linux/src/i_qdf_nbuf_frag.h", [
        (r"(?<![A-Za-z0-9_])page_frag_alloc\(", "s23_compat_page_frag_alloc(",
         "page_frag_alloc"),
    ]),
    ("../qca-wifi-host-cmn/qdf/linux/src/qdf_nbuf_frag.c", [
        (r"(?<![A-Za-z0-9_])__page_frag_cache_drain\(", "s23_compat_page_frag_cache_drain(",
         "__page_frag_cache_drain"),
    ]),
]

total_changed = 0
for rel, subs in HITS:
    path = os.path.normpath(os.path.join(Q, rel))
    if not os.path.exists(path):
        raise SystemExit("s23_kapi_callsites: missing " + path)
    with open(path) as f:
        src = f.read()
    orig = src
    if "#include <s23_kapi_compat.h>" not in src:
        lines = src.split("\n")
        last = max(i for i, l in enumerate(lines[:250]) if l.startswith("#include"))
        lines.insert(last + 1, "#include <s23_kapi_compat.h>")
        src = "\n".join(lines)
        print("  %-34s %-30s include added after line %d" % (rel, "-", last + 1))
    for pat, rep, name in subs:
        src, n = re.subn(pat, rep, src)
        if n == 0:
            # already renamed?
            if rep in src:
                print("  %-34s %-30s already" % (rel, name))
                continue
            raise SystemExit("s23_kapi_callsites: no %s() call site in %s" % (name, path))
        print("  %-34s %-30s %d site(s)" % (rel, name, n))
        total_changed += n
    if src != orig:
        with open(path, "w") as f:
            f.write(src)

# verify: every one of the eight is now renamed
leftovers = []
for rel, subs in HITS:
    path = os.path.normpath(os.path.join(Q, rel))
    with open(path) as f:
        src = f.read()
    for pat, rep, name in subs:
        if re.search(r"(?<![A-Za-z0-9_])" + re.escape(name) + r"\(", src):
            leftovers.append((rel, name))
if leftovers:
    raise SystemExit("s23_kapi_callsites: unrenamed call sites: %r" % (leftovers,))
print("s23_kapi_callsites: %d call site(s) renamed, 0 bare kernel-API calls left" % total_changed)

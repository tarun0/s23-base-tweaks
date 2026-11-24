#!/usr/bin/env python3
"""Make qcacld failures non-fatal: QDF_BUG()/QDF_DEBUG_PANIC() log instead of being silent no-ops.

The real switch is PANIC_ON_BUG: Kbuild takes it from default_defconfig (`y` because the S23 kernel
has CONFIG_SLUB_DEBUG), and it turns QDF_BUG/QDF_ASSERT paths and vdev-response timeouts into BUG().
Build with `make ... PANIC_ON_BUG=n` (a command-line variable beats the defconfig's `:=`); this patch
only adds a pr_err to the two macros that become no-ops in that configuration, so the first failure
still shows up in dmesg. Idempotent. Usage: nopanic.py <qcacld-3.0 dir>
"""
import sys

Q = sys.argv[1] if len(sys.argv) > 1 else "/work/b24n/qcacld-3.0"
F = Q + "/../qca-wifi-host-cmn/qdf/linux/src/i_qdf_trace.h"
s = open(F).read()
if "S23_NOPANIC" in s:
    print("nopanic: already applied")
    sys.exit(0)
head, sep, tail = s.partition("#else /* PANIC_ON_BUG */")
old_dbg = "#define QDF_DEBUG_PANIC_FL(func, line, fmt, args...) \\\n\tdo { \\\n\t\t/* no-op */ \\\n\t} while (false)"
old_bug = "#define QDF_BUG(_condition) \\\n\tdo { \\\n\t\tif (!(_condition)) { \\\n\t\t\t/* no-op */ \\\n\t\t} \\\n\t} while (0)"
if not sep or old_dbg not in tail or old_bug not in tail:
    sys.exit("nopanic: non-PANIC_ON_BUG macros not found (source drifted?)")
tail = tail.replace(old_dbg, "/* S23_NOPANIC */\n#define QDF_DEBUG_PANIC_FL(func, line, fmt, args...) \\\n\tdo { \\\n\t\tpr_err(\"WLAN Panic (non-fatal) @ %s:%d: \" fmt \"\\n\", func, line, ##args); \\\n\t} while (false)", 1)
tail = tail.replace(old_bug, "#define QDF_BUG(_condition) \\\n\tdo { \\\n\t\tif (!(_condition)) { \\\n\t\t\tpr_err(\"QDF BUG (non-fatal) in %s Line %d: Failed assertion '\" \\\n\t\t\t       #_condition \"'\\n\", __func__, __LINE__); \\\n\t\t} \\\n\t} while (0)", 1)
open(F, "w").write(head + sep + tail)
print("nopanic: applied")

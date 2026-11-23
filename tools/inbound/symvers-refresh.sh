#!/bin/bash
# Refresh the phone-derived Module.symvers pair that the qca6490 / wonder builds feed to modpost.
#
#   extra.symvers          : CRCs the phone's 366 shipped modules were linked against (imports).
#                            This is what the original pipeline produced; a symbol that no shipped
#                            module imports has no line here even though the kernel exports it.
#   extra-exports.symvers  : the missing half - the __crc_<sym> export tables of the same modules,
#                            minus everything already in extra.symvers. Needed for the module APIs
#                            nobody else imports: cfg80211 (e.g. regulatory_set_wiphy_regd_sync)
#                            and mac80211 (ieee80211_alloc_hw_nm, ... for wonder.ko).
#                            Kept disjoint from extra.symvers: modpost treats a symbol that two
#                            EXTRA_SYMBOLS dumps attribute to different modules as "exported twice".
#
# Usage: tools/inbound/symvers-refresh.sh [modules-dir] [out-dir]
#        then copy both files into docker volume s23kvol at /work/symvers/s911/
#        (docker cp <out>/extra-exports.symvers s23kbuild-amd64:/work/symvers/s911/)
set -e
MODS=${1:-../../src/phone-mods}
OUT=${2:-out/symvers}
HERE=$(cd "$(dirname "$0")/../.." && pwd)
mkdir -p "$OUT"
find "$MODS/v" "$MODS/s" -name '*.ko' -print0 | sort -z > "$OUT/.kofiles"
KOS=()
while IFS= read -r -d '' f; do KOS+=("$f"); done < "$OUT/.kofiles"
echo "modules: ${#KOS[@]}"
[ -s "$OUT/extra.symvers" ] || python3 -I "$HERE/tools/symvers.py" "$OUT/extra.symvers" "${KOS[@]}"
python3 -I "$HERE/tools/symvers.py" --exports-only --exclude="$OUT/extra.symvers" \
	"$OUT/extra-exports.symvers" "${KOS[@]}"
wc -l "$OUT/extra.symvers" "$OUT/extra-exports.symvers"

#!/system/bin/sh
# kocrc.sh: print the symbol version CRCs a kernel module requires, read from its __versions
# section: one "crc symbol" line per entry, crc in lowercase hex.
#
#   sh kocrc.sh FILE
#
# tweaks.sh uses this to check that a downloaded out-of-tree module was built against the same
# ABI as this phone's kernel (vmlinux and vendor modules) before it loads it. The kernel does the
# same check at insmod time; doing it first means a mismatched module never takes Wi-Fi down and
# never runs its init code.
#
# Needs only toybox: od, awk, sed.
set -u
f=$1
[ -r "$f" ] || exit 2
[ "$(od -An -v -tx1 -j0 -N4 "$f" 2>/dev/null | tr -d ' \n')" = 7f454c46 ] || exit 3

u() { od -An -v -tu"$2" -j"$1" -N"$2" "$f" 2>/dev/null | tr -d ' \n'; }   # OFFSET SIZE: little-endian

shoff=$(u $((0x28)) 8); shentsize=$(u $((0x3a)) 2); shnum=$(u $((0x3c)) 2); shstrndx=$(u $((0x3e)) 2)
[ -n "$shoff" ] && [ -n "$shentsize" ] && [ -n "$shnum" ] || exit 4
[ "$shentsize" -ge 64 ] 2>/dev/null || exit 4
[ "$shnum" -gt 0 ] 2>/dev/null && [ "$shnum" -lt 8192 ] || exit 4

tab=$(od -An -v -tu1 -j"$shoff" -N $((shentsize * shnum)) "$f" 2>/dev/null | tr -s ' \n' ' ')
[ -n "$tab" ] || exit 4

# the string table's file range, then the bytes of __versions
sec() {   # sec NAME: "offset size" of a section, from the section headers in $tab
  echo "$tab" | awk -v n="$shnum" -v es="$shentsize" -v want="$1" -v str="$2" -v which="$3" '
    function le(o, n,   v, p) { v = 0; for (p = n - 1; p >= 0; p--) v = v * 256 + b[o + p]; return v }
    function nm(no,   j, c, o2) { o2 = ""; j = 0
      while ((c = s[no + j + 1] + 0) != 0 && j < 256) { o2 = o2 sprintf("%c", c); j++ }
      return o2 }
    { for (k = 1; k <= NF; k++) b[k - 1] = $k
      split(str, s, " ")
      if (substr(want, 1, 1) == "@") { i = substr(want, 2) + 0
        if (i < n) print le(i * es + 24, 8), le(i * es + 32, 8); exit }
      for (i = 0; i < n; i++) { o = i * es
        if (nm(le(o, 4)) == want) { print le(o + 24, 8), le(o + 32, 8); exit } } }'
}
read -r str_off str_len <<-EOF
$(sec "@$shstrndx" "" 0)
EOF
[ -n "${str_off:-}" ] && [ "${str_len:-0}" -gt 0 ] 2>/dev/null || exit 4
str=$(od -An -v -tu1 -j"$str_off" -N"$str_len" "$f" 2>/dev/null | tr -s ' \n' ' ')

read -r v_off v_size <<-EOF
$(sec __versions "$str" 1)
EOF
[ -n "${v_off:-}" ] && [ "${v_size:-0}" -gt 0 ] 2>/dev/null || exit 5

od -An -v -tu1 -j"$v_off" -N"$v_size" "$f" 2>/dev/null | awk '
  { for (k = 1; k <= NF; k++) bb[n++] = $k }
  END {
    for (o = 0; o + 64 <= n; o += 64) {
      crc = 0; for (p = 3; p >= 0; p--) crc = crc * 256 + bb[o + p]
      if (crc == 0) continue
      nm = ""; for (j = 8; j < 64 && bb[o + j] != 0; j++) nm = nm sprintf("%c", bb[o + j])
      if (nm != "") printf "%08x %s\n", crc, nm
    }
  }'

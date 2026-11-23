# Build a Module.symvers from the stock .ko files (aarch64 ELF64).
#   * imports  : the __versions section of every module (CRCs the phone's modules were linked against)
#   * exports  : the __crc_<sym> absolute symbols of every module (CRCs of what the module exports,
#                which is the only phone-derived source for module-to-module APIs such as cfg80211's
#                and mac80211's -- symvers.py alone never sees those, because no *other* shipped
#                module imports them)
# Usage: python3 -I symvers.py [--exports|--exports-only] [--exclude=OTHER.symvers] OUT module.ko...
#   --exclude keeps the output disjoint from another symvers file: modpost treats a symbol that two
#   EXTRA_SYMBOLS dumps attribute to different modules as "exported twice" (fatal).
#        Also prints import_ns tags seen and any CRC disagreement between the two sources.
import struct, sys

def sections(data):
    shoff, = struct.unpack_from('<Q', data, 0x28)
    shentsize, shnum, shstrndx = struct.unpack_from('<HHH', data, 0x3A)
    hdrs = [struct.unpack_from('<IIQQQQIIQQ', data, shoff + i * shentsize) for i in range(shnum)]
    stro = hdrs[shstrndx][4]
    out = {}
    for h in hdrs:
        name = data[stro + h[0]:data.index(b'\0', stro + h[0])].decode()
        out[name] = data[h[4]:h[4] + h[5]]
    return out, hdrs

def exports(data, hdrs):
    """__crc_<sym> absolute symbols -> {sym: crc}; they carry the CRC the exporting module
    publishes in its __kcrctab for that symbol."""
    out = {}
    for h in hdrs:
        if h[1] != 2:                                  # SHT_SYMTAB
            continue
        strh = hdrs[h[6]]
        st = data[strh[4]:strh[4] + strh[5]]
        sym = data[h[4]:h[4] + h[5]]
        for i in range(0, len(sym), 24):
            nm, info, oth, shndx, val, sz = struct.unpack_from('<IBBHQQ', sym, i)
            n = st[nm:st.index(b'\0', nm)].decode()
            if n.startswith('__crc_') and shndx == 0xfff1:   # SHN_ABS
                out[n[6:]] = val & 0xffffffff
    return out

args = sys.argv[1:]
want_exports = '--exports' in args or '--exports-only' in args
only_exports = '--exports-only' in args
excl = [a.split('=', 1)[1] for a in args if a.startswith('--exclude=')]
args = [a for a in args if a not in ('--exports', '--exports-only') and not a.startswith('--exclude=')]
out_path, paths = args[0], args[1:]
skip = set()
for f in excl:                       # keep the output disjoint from an existing symvers file
    for line in open(f):
        parts = line.split()
        if len(parts) > 1:
            skip.add(parts[1])

crcs, ns, kinds, conflicts = {}, set(), {}, []
for path in paths:
    d = open(path, 'rb').read()
    s, hdrs = sections(d)
    modinfo = dict(kv.split(b'=', 1) for kv in s.get('.modinfo', b'').split(b'\0') if b'=' in kv)
    mod = modinfo.get(b'name', path.rsplit('/', 1)[-1][:-3].encode()).decode()
    v = b'' if only_exports else s.get('__versions', b'')
    for i in range(0, len(v), 64):
        crc, = struct.unpack_from('<Q', v, i)
        name = v[i + 8:i + 64].split(b'\0')[0].decode()
        if name in crcs and crcs[name] != crc:
            conflicts.append(('import/import', name, crcs[name], crc, path))
        crcs.setdefault(name, crc)
        kinds.setdefault(name, (mod, 'EXPORT_SYMBOL'))
    if want_exports:
        for name, crc in exports(d, hdrs).items():
            if name in crcs and crcs[name] != crc:
                conflicts.append(('import/export', name, crcs[name], crc, path))
            crcs.setdefault(name, crc)
            kinds.setdefault(name, (mod, 'EXPORT_SYMBOL'))
    for kv in s.get('.modinfo', b'').split(b'\0'):
        if kv.startswith(b'import_ns='):
            ns.add(kv[10:].decode())

with open(out_path, 'w') as f:
    for n in sorted(crcs):
        if n in skip:
            continue
        mod, kind = kinds.get(n, ('vmlinux', 'EXPORT_SYMBOL'))
        f.write(f'0x{crcs[n] & 0xffffffff:08x}\t{n}\t{mod}\t{kind}\t\n')
uniq = {(c[1], c[2], c[3]) for c in conflicts}
for k, n, a, b, p in conflicts:
    print(f'CRC conflict ({k}) {n}: 0x{a:08x} vs 0x{b:08x} ({p})', file=sys.stderr)
print(len(crcs) - len(skip & set(crcs)), 'symbols (%d conflicts, %d excluded);' % (len(uniq), len(skip & set(crcs))),
      'exports only;' if only_exports else ('exports included' if want_exports else 'imports only;'),
      'import_ns seen:', sorted(ns))

# Build Google's "wonder" virtual mac80211 driver -- the S24 (6.1) source, with the S23 (5.15)
# port patches from src/wonder-patch -- against the S911B vendor kernel tree.
#
#   SRC = /work/s24/vendor/qcom/opensource/wlan/wonder   (S24 vendor tree)
#   W   = /work/wonderq                                  writable copy
#   K/O = /work/s23/kernel_platform/msm-kernel + /work/out23v
#   KBUILD_EXTRA_SYMBOLS = the phone's CRCs (extra.symvers) + the *qca6490-wondertap* Module.symvers,
#                          which is where qca_s23_wonder_priv + its CRC are exported from.
#
# Knobs: SRC, W, LOG, KO, QSYM (qcacld Module.symvers to link against).
set -u
export PATH=/clang/bin:$PATH
SRC=${SRC:-/work/s24/vendor/qcom/opensource/wlan/wonder}
K=/work/s23/kernel_platform/msm-kernel; O=/work/out23v
W=${W:-/work/wonderq}; LOG=${LOG:-bwonder-s24.log}; KO=${KO:-/out/wonder.ko}
SYMV=/work/symvers/s911
QSYM=${QSYM:-/out/qca6490-wondertap.Module.symvers}
mkdir -p /out

rm -rf $W
cp -a $SRC $W
cp /repo/src/wonder-patch/wonder_main.c $W/main.c
cp /repo/src/wonder-patch/wonder_mac80211.c $W/mac80211.c
cp /repo/src/wonder-patch/wonder_rxbridge.h $W/wonder_rxbridge.h
cp /repo/src/wonder-patch/wonder_amsdu.h $W/wonder_amsdu.h

EXTRA=""
for f in $SYMV/Module.symvers.base $SYMV/extra.symvers $QSYM; do
  [ -f "$f" ] && EXTRA="$EXTRA $f"
done
echo "nproc=$(nproc) W=$W"
echo "KBUILD_EXTRA_SYMBOLS=[$EXTRA]"
grep -c qca_s23_wonder_priv "$QSYM" 2>/dev/null && echo "(qca_s23_wonder_priv found in $QSYM)"

make -C $K O=$O ARCH=arm64 LLVM=1 LLVM_IAS=1 HOSTCC=gcc HOSTCXX=g++ M=$W -j$(nproc) modules \
  CONFIG_DEBUG_FS=y CONFIG_WONDER_RX_FILTER_SUPPORT=y \
  KCFLAGS="-D__ANDROID_COMMON_KERNEL__ -Wno-error=declaration-after-statement -I$W/include" \
  KBUILD_EXTRA_SYMBOLS="$EXTRA" > /out/$LOG 2>&1
rc=$?
echo "make exit=$rc"
echo "error lines: $(grep -cE 'error:' /out/$LOG)"
echo "undefined symbols: $(grep -c 'undefined!' /out/$LOG)"
grep -E "error:|undefined!" /out/$LOG | head -30
if [ -f $W/wonder.ko ]; then
  cp $W/wonder.ko $KO
  /clang/bin/llvm-strip --strip-debug $KO
  ls -l $KO
  /clang/bin/llvm-readelf -p .modinfo $KO 2>/dev/null | grep -E 'vermagic|name=|depends=' | head -4
  python3 - "$KO" <<'PY'
import struct, sys
d = open(sys.argv[1], 'rb').read()
shoff, = struct.unpack_from('<Q', d, 0x28)
shentsize, shnum, shstrndx = struct.unpack_from('<HHH', d, 0x3A)
h = [struct.unpack_from('<IIQQQQIIQQ', d, shoff + i*shentsize) for i in range(shnum)]
stro = h[shstrndx][4]
sec = {d[stro+x[0]:d.index(b'\0', stro+x[0])].decode(): d[x[4]:x[4]+x[5]] for x in h}
v = sec.get('__versions', b'')
imps = sorted((v[i+8:i+64].split(b'\0')[0].decode(), struct.unpack_from('<Q', v, i)[0] & 0xffffffff)
              for i in range(0, len(v), 64))
out = '/out/' + sys.argv[1].split('/')[-1] + '.imports'
open(out, 'w').write(''.join(f'{c:08x}\t{n}\n' for n, c in imps))
print(f'{len(imps)} imports written to {out}')
PY
fi
exit $rc

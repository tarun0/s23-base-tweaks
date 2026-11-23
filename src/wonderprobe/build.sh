#!/bin/sh
# Build wonderprobe.ko against the S23 kernel tree + the Wondertap driver's Module.symvers.
# Run inside the s23kbuild-amd64 container with /repo, /work and /out mounted.
set -u
export PATH=/clang/bin:$PATH
K=/work/s23/kernel_platform/msm-kernel; O=/work/out23v
W=/work/wprobe
rm -rf $W; mkdir -p $W
cp /repo/src/wonderprobe/wonderprobe.c /repo/src/wonderprobe/Makefile $W/
EXTRA=""
for f in /work/symvers/s911/Module.symvers.base /work/symvers/s911/extra.symvers /out/qca6490-wondertap.Module.symvers; do
  [ -f "$f" ] && EXTRA="$EXTRA $f"
done
make -C $K O=$O ARCH=arm64 LLVM=1 LLVM_IAS=1 HOSTCC=gcc HOSTCXX=g++ M=$W modules \
  KBUILD_EXTRA_SYMBOLS="$EXTRA" 2>&1 | tail -20
cp $W/wonderprobe.ko /out/wonderprobe.ko 2>/dev/null
ls -l /out/wonderprobe.ko 2>/dev/null

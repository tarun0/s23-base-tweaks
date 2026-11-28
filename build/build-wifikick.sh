# Build wifikick.ko (src/wifikick, shipped in s23-airdrop as ko/wifikick.ko) against the S911 vendor tree. Runs inside s23kbuild-amd64:
#   docker run --rm --platform linux/amd64 -v s23kvol:/work -v <work-s23>:/work/s23 -v <clang>:/clang:ro \
#     -v <repo>:/repo:ro -v <out>:/out s23kbuild-amd64 bash /repo/build/build-wifikick.sh
# Needs /work/out23v from prep-vendor-tree-s911.sh. CRCs come from the phone's own modules
# (src/phone-mods/Module.symvers.stock, copied to /out by the caller).
set -e
export PATH=/clang/bin:$PATH
K=/work/s23/kernel_platform/msm-kernel; O=/work/out23v; M=/work/wifikick
CNSS=/work/s23/vendor/qcom/opensource/wlan/platform
rm -rf $M; cp -a /repo/src/wifikick $M
make -C $K O=$O ARCH=arm64 LLVM=1 LLVM_IAS=1 HOSTCC=gcc HOSTCXX=g++ M=$M modules \
  KCFLAGS="-D__ANDROID_COMMON_KERNEL__ -I$K/net/wireless -I$CNSS/cnss2 -I$CNSS/inc -I$CNSS/cnss_utils -DCONFIG_CNSS2_QMI -DCONFIG_CNSS_OUT_OF_TREE" \
  KBUILD_EXTRA_SYMBOLS=/out/Module.symvers.stock > /out/wifikick.log 2>&1 || { tail -30 /out/wifikick.log; exit 1; }
cp $M/wifikick.ko /out/wifikick.ko
echo "built /out/wifikick.ko"

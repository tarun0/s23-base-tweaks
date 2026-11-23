# Build Samsung's **S24 (SM-S928B)** qcacld-3.0 - the tree that actually contains PAS/wondertap - as a
# qca6490 driver against the S23 (SM-S911B) vendor kernel tree. Same idea as build-kiwi.sh, re-aimed:
#   * source  = /work/s24/vendor/qcom/opensource/wlan  (has QDF_PASSTHRU_MODE, WLAN_VDEV_MLME_TYPE_PASSTHRU,
#               WMI_VDEV_TYPE_WIFI_PASSTHRU, wlan_hdd_wondertap.c, wonder/)
#   * profile = qcacld-3.0/configs/qca6490_defconfig (exists in the S24 tree as well)
#   * PAS on  = CONFIG_DRIVER_PASSTHRU_MODE=y
#   * fw type = passthru_fwtype module param (default 7 = NDI) added by src/pas-ndi-patch/s24_fwtype.py
# Runs inside s23kbuild-amd64.
set -u
export PATH=/clang/bin:$PATH
SRC=${SRC:-/work/s24/vendor/qcom/opensource/wlan}
K=/work/s23/kernel_platform/msm-kernel; O=/work/out23v; B=${B:-/work/b24}
LOG=${LOG:-b6490-s24.log}; KO=${KO:-/out/qca6490-s24pas.ko}
FWTYPE=${FWTYPE:-1}          # 1 = add the passthru_fwtype knob (default 7 = NDI)
SYMV=/work/symvers/s911
mkdir -p /out
if [ ! -d $B/qcacld-3.0 ]; then
  mkdir -p $B
  cp -a $SRC/qcacld-3.0 $SRC/qca-wifi-host-cmn $SRC/fw-api $B/
fi
[ "${S23COMPAT:-1}" = 1 ] && bash /repo/src/qcacld-patch/apply.sh >/dev/null 2>&1
[ "$FWTYPE" = 1 ] && python3 /repo/src/pas-ndi-patch/s24_fwtype.py $B || true
KBUILD_EXTRA_SYMBOLS=""
for f in $SYMV/Module.symvers.base $SYMV/extra.symvers; do [ -f $f ] && KBUILD_EXTRA_SYMBOLS="$KBUILD_EXTRA_SYMBOLS $f"; done
echo "nproc=$(nproc) B=$B FWTYPE=$FWTYPE LOG=$LOG"
make -C $K O=$O ARCH=arm64 LLVM=1 LLVM_IAS=1 HOSTCC=gcc HOSTCXX=g++ M=$B/qcacld-3.0 -j$(nproc) -k modules \
  WLAN_ROOT=$B/qcacld-3.0 MODNAME=qca6490 CHIP_NAME=qca6490 WLAN_CTRL_NAME=wlan \
  CONFIG_QCA_CLD_WLAN_PROFILE=qca6490 CONFIG_QCA_CLD_WLAN=m CONFIG_QCA_WIFI_ISOC=0 \
  CONFIG_QCA_WIFI_2_0=1 QCA_WIFI_FTM_NL80211=y \
  CONFIG_CNSS2=m CONFIG_CNSS2_MODULE=y CONFIG_CNSS_OUT_OF_TREE=y \
  CONFIG_DRIVER_PASSTHRU_MODE=y CONFIG_WONDER_SUPPORT=y \
  ${MLO_CFG:-} \
  WLAN_PLATFORM_INC=$SRC/platform/inc \
  DATA_IPA_INC=/work/s23/vendor/qcom/opensource/dataipa/drivers/platform/msm/include \
  KBUILD_EXTRA_SYMBOLS="$KBUILD_EXTRA_SYMBOLS" \
  KCFLAGS="-D__ANDROID_COMMON_KERNEL__ -DDRIVER_PASSTHRU_MODE -DCONFIG_WONDER_SUPPORT -Wno-error=declaration-after-statement -include $B/qcacld-3.0/core/pld/src/s23_cnss_compat.h -I$SRC/wonder/include" \
  > /out/$LOG 2>&1
rc=$?
echo "make exit=$rc  errors=$(grep -cE 'error:' /out/$LOG)  undefined=$(grep -c 'undefined!' /out/$LOG)"
if [ -f $B/qcacld-3.0/qca6490.ko ]; then
  cp $B/qcacld-3.0/qca6490.ko $KO
  /clang/bin/llvm-strip --strip-debug $KO
  ls -l $KO
  /clang/bin/llvm-readelf -p .modinfo $KO | grep -E 'vermagic|name=|^  \[.*parm' | head -5
  strings -a $KO | grep -E "^parm(type)?=passthru" | head -3
fi
exit $rc

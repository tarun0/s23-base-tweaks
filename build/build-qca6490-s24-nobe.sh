# kapi recipe (see build-qca6490-s24.sh.kapi) + the "no 11BE/MLO" and "no panic" variants.
#   /repo = pas-ndi worktree (apply.sh, s23_kapi_*, s24_fwtype.py)      /main = this repo (new patches)
# Knobs: B=<tree> (seeded by cp -a of $SEED when absent)  FWTYPE=7|9 (compiled-in default of passthru_fwtype)
#        NOBE=1   build without CONFIG_WLAN_FEATURE_11BE/_MLO, applying src/qcacld-patch/wt_no11be.py
#        NOPANIC=1 PANIC_ON_BUG=n on the make line (overrides default_defconfig) + src/qcacld-patch/nopanic.py
#        NDILC=1  (default) apply src/qcacld-patch/pas_ndi_lifecycle.py (PAS host vdev on NDI fw type: self peer, START dispatch, host-only UP)
#        RAWTX=1  (default) apply src/qcacld-patch/pas_ndi_rawtx.py (PAS/NDI TX through mgmt_txrx/WMI; passthru_rawtx param)
#        RAWTX2=1 (default) pas_ndi_rawtx2.py: TX backpressure + unicast rate param   RXF=1 (default) pas_ndi_rxfilter.py: RX MAC filter
#        RXPROBE=1 (default) pas_ndi_rxprobe.py: diagnostic counters/log for frames reaching the host with no peer
#        MONKEEPSTA=1 (default) mon_keep_sta.py: adding an OTHER_BSS monitor no longer disconnects the STA (param mon_keep_sta)
#        AMSDUTX=1 (default) pas_ndi_amsdu_tx.py: A-MSDU aggregation of unicast AWDL data in the raw TX worker (needs RAWTX=1 RAWTX2=1)
#        RAWTX3=1 (default, needs AMSDUTX=1) pas_ndi_rawtx3.py: retry on full mgmt desc pool, priority list for action frames, shallow data queue
#        VALLOC=1 (default) CONFIG_ENABLE_VALLOC_REPLACE_MALLOC=y (Qualcomm's switch: vdev/soc/hal/... contexts from vmalloc,
#                 no 64 KB contiguous block needed to start the hotspot) + valloc_stats.py (station-stats buffer).
#                 vmalloc memory must never reach minidump/SSR dump (virt_to_phys): both are compiled out here; keep
#                 CONFIG_CNSS2_SSR_DRIVER_DUMP and WLAN_QCOM_MINIDUMP off. valloc_stats.py has no revert: build VALLOC=0 in a fresh B.
#        LOG= KO= JOBS=
set -u
export PATH=/clang/bin:$PATH
SRC=/work/s24/vendor/qcom/opensource/wlan
K=/work/s23/kernel_platform/msm-kernel; O=/work/out23v
B=${B:-/work/b24n}; SEED=${SEED:-/work/b24k}
LOG=${LOG:-bq24-nobe.log}; KO=${KO:-/out/qca6490-wt-nobe.ko}
FWTYPE=${FWTYPE:-7}; NOBE=${NOBE:-1}; NOPANIC=${NOPANIC:-1}; NDILC=${NDILC:-1}; RAWTX=${RAWTX:-1}; RAWTX2=${RAWTX2:-1}; RXF=${RXF:-1}; RXPROBE=${RXPROBE:-1}; MONKEEPSTA=${MONKEEPSTA:-1}; AMSDUTX=${AMSDUTX:-1}; RAWTX3=${RAWTX3:-1}; VALLOC=${VALLOC:-1}; JOBS=${JOBS:-$(nproc)}
SYMV=/work/symvers/s911
mkdir -p /out
[ -d $B/qcacld-3.0 ] || { echo "seeding $B from $SEED"; cp -a $SEED $B; }
Q=$B/qcacld-3.0
bash /repo/src/qcacld-patch/apply.sh $B >/dev/null 2>&1  
python3 /repo/src/pas-ndi-patch/s24_fwtype.py $B
python3 /main/src/qcacld-patch/wondertap_nosta.py $Q
sed -i "s/^static int g_passthru_fwtype = [0-9]*;/static int g_passthru_fwtype = $FWTYPE;/" $Q/components/mlme/core/src/wlan_mlme_vdev_mgr_interface.c
grep -n "^static int g_passthru_fwtype" $Q/components/mlme/core/src/wlan_mlme_vdev_mgr_interface.c
MLO_CFG="CONFIG_WLAN_FEATURE_11BE=y CONFIG_WLAN_FEATURE_11BE_MLO=y CONFIG_WLAN_UMAC_MLO_MAX_DEV=3"
if [ "$NOBE" = 1 ]; then MLO_CFG=""; python3 /main/src/qcacld-patch/wt_no11be.py $Q || exit 3; fi
[ "$NDILC" = 1 ] && { python3 /main/src/qcacld-patch/pas_ndi_lifecycle.py $Q || exit 3; }
[ "$RAWTX" = 1 ] && { python3 /main/src/qcacld-patch/pas_ndi_rawtx.py $Q || exit 3; }
[ "$RAWTX" = 1 ] && [ "$RAWTX2" = 1 ] && { python3 /main/src/qcacld-patch/pas_ndi_rawtx2.py $Q || exit 3; }
[ "$RXF" = 1 ] && { python3 /main/src/qcacld-patch/pas_ndi_rxfilter.py $Q || exit 3; }
[ "$RXPROBE" = 1 ] && { python3 /main/src/qcacld-patch/pas_ndi_rxprobe.py $Q || exit 3; }
[ "$MONKEEPSTA" = 1 ] && { python3 /main/src/qcacld-patch/mon_keep_sta.py $Q || exit 3; }
[ "$AMSDUTX" = 1 ] && { python3 /main/src/qcacld-patch/pas_ndi_amsdu_tx.py $Q || exit 3; }
[ "$AMSDUTX" = 1 ] && [ "$RAWTX3" = 1 ] && { python3 /main/src/qcacld-patch/pas_ndi_rawtx3.py $Q || exit 3; }
PANIC_CFG=""
VALLOC_CFG=""
[ "$VALLOC" = 1 ] && { python3 /main/src/qcacld-patch/valloc_stats.py $Q || exit 3; VALLOC_CFG="CONFIG_ENABLE_VALLOC_REPLACE_MALLOC=y"; }
[ "$NOPANIC" = 1 ] && { python3 /main/src/qcacld-patch/nopanic.py $Q || exit 3; PANIC_CFG="PANIC_ON_BUG=n"; }
KBUILD_EXTRA_SYMBOLS=""
for f in $SYMV/Module.symvers.base $SYMV/extra.symvers $SYMV/extra-exports.symvers; do [ -f $f ] && KBUILD_EXTRA_SYMBOLS="$KBUILD_EXTRA_SYMBOLS $f"; done
echo "nproc=$(nproc) jobs=$JOBS B=$B FWTYPE=$FWTYPE NOBE=$NOBE NOPANIC=$NOPANIC VALLOC=$VALLOC MLO_CFG=[$MLO_CFG] LOG=$LOG"
rm -f $KO $Q/qca6490.ko
make -C $K O=$O ARCH=arm64 LLVM=1 LLVM_IAS=1 HOSTCC=gcc HOSTCXX=g++ M=$Q -j$JOBS -k modules \
  WLAN_ROOT=$Q MODNAME=qca6490 CHIP_NAME=qca6490 WLAN_CTRL_NAME=wlan \
  CONFIG_QCA_CLD_WLAN_PROFILE=qca6490 CONFIG_QCA_CLD_WLAN=m CONFIG_QCA_WIFI_ISOC=0 \
  CONFIG_QCA_WIFI_2_0=1 QCA_WIFI_FTM_NL80211=y \
  CONFIG_CNSS2=m CONFIG_CNSS2_MODULE=y CONFIG_CNSS_OUT_OF_TREE=y \
  CONFIG_DRIVER_PASSTHRU_MODE=y CONFIG_WONDER_SUPPORT=y \
  ${MLO_CFG} ${PANIC_CFG} ${VALLOC_CFG} \
  WLAN_PLATFORM_INC=$SRC/platform/inc \
  DATA_IPA_INC=/work/s23/vendor/qcom/opensource/dataipa/drivers/platform/msm/include \
  KBUILD_EXTRA_SYMBOLS="$KBUILD_EXTRA_SYMBOLS" \
  KCFLAGS="-D__ANDROID_COMMON_KERNEL__ -DDRIVER_PASSTHRU_MODE -DCONFIG_WONDER_SUPPORT -Wno-error=declaration-after-statement -include $Q/core/pld/src/s23_cnss_compat.h -I$SRC/wonder/include -I$Q/core/pld/src" \
  > /out/$LOG 2>&1
rc=$?
echo "make exit=$rc  errors=$(grep -cE 'error:' /out/$LOG)  undefined=$(grep -c 'undefined!' /out/$LOG)"
grep -E 'error:' /out/$LOG | head -30
# the switch is a make variable: prove it reached the compiler, so a silent miss can't ship as "fixed"
if [ $rc -eq 0 ] && [ "$VALLOC" = 1 ] && ! grep -q ENABLE_VALLOC_REPLACE_MALLOC $B/qca-wifi-host-cmn/dp/wifi3.0/.dp_main.o.cmd; then
  echo "VALLOC=1 but dp_main.o was built without -DENABLE_VALLOC_REPLACE_MALLOC"; rc=4
fi
if [ -f $Q/qca6490.ko ] && [ $rc -eq 0 ]; then
  cp $Q/qca6490.ko $KO
  /clang/bin/llvm-strip --strip-debug $KO
  cp $Q/Module.symvers /out/$(basename $KO .ko).Module.symvers
  ls -l $KO
  strings -a $KO | grep -E "^(vermagic|parm=passthru)" | head -3
fi
exit $rc

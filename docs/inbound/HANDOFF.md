# Inbound AirDrop on the S23 — handoff (2026-11-24 07:45)

Read this first; then `docs/inbound/STATUS.md` and the last ~60 lines of `docs/inbound/RESEARCH-LOG.md`.

## TL;DR

The inbound radio is **built** (patched qca6490 driver + `wonder.ko` load, register with the Wondertap
provider, create phy `wonder`) and **Mosey's `start` is now reproduced natively** (`src/moseyctl`),
so the session no longer needs the app or a Frida capture. Driving `start` reaches
`wlan_hdd_wondertap_init`, where the WCN6855 firmware resets during the PAS concurrency HW-mode change
(`set dual mac config` → RDDM), and the driver's error path then panics (`ucfg_dp_destroy_intf`,
`PANIC_ON_BUG`) → reboot. The vdev identity (NDI vs PAS) has not been reached yet. See
`RESEARCH-LOG.md` 2026-11-24 07:55.

## Phone state right now

* SM-S911U1, S911U1UEU8GZIF, One UI 9, kernel `5.15.197-android13-8-34343818-abS911U1UEU8GZIF`.
* **Stock `qca6490` loaded, Wi-Fi enabled**, Mosey `IMoseyService` up, serial `<serial>`.
* Root via DFRoot + KernelSU; `su -c id -u` currently returns 0. After a crash-reboot root can be
  missing; the user roots manually with DFRoot **LAUNCH ROOT**. The automated tap helper
  (`tools/inbound/root-if-needed.sh`) is unreliable.
* Nothing is written to partitions. A reboot always restores stock.

## Verified working

* S23 → Mac/iPhone outbound with the `mosey_airdrop` module (v1.0.3).
* Wonder radio: kapi driver + no-reg `wonder.ko` → `Wonder Virtual Soft-MAC Driver loaded successfully`,
  `wonder: connected to wlan ver 10 (wonder ver 10)`, `/sys/class/ieee80211/wonder` exists.
* Native binder client reaches `com.google.android.moseyservice.IMoseyService/default`; **version = 3**.

## Artefacts (they live in worktree `out/`, gitignored — they survive a session clear)

```
<workdir>/wt/pas-ndi/out/qca6490-s24pas-kapi.ko
    30,973,768 B; 504 imports; 0 CRC mismatches; 0 undefined; name=qca6490; provider registered
<workdir>/wt/s24-wondertap/out/wonder.ko
    115,544 B; no custom regdomain; 73 imports; 0 CRC mismatches; depends=qca6490
<workdir>/wt/s24-wondertap/out/wonderprobe.ko
    139,400 B; reads qca_s23_wonder_priv and prints ver/ops
<workdir>/wt/s24-wondertap/out/qca6490-wondertap-ndi.ko
    alternative driver (provider, 8 unversioned but loadable imports)
<repo>/out/stock-qca6490.ko
    pulled stock module (21,681,256 B)
```

Sources in the main repo: `src/wonder-patch/wonder_mac80211.c` (custom regdomain call commented out),
`src/moseyctl/moseyctl.c` (native AIBinder client), `src/wonderprobe/`, `src/qcacld-patch/` (kapi compat),
`tools/inbound/wonder-wait-test-host.sh`, `wonder-wait-test.sh`, `test-wondertap.sh`.

## The working load sequence (no Wi-Fi enable)

```
cd "<repo>"
sh tools/inbound/wonder-wait-test-host.sh \
  "<workdir>/wt/pas-ndi/out/qca6490-s24pas-kapi.ko" \
  "<workdir>/wt/s24-wondertap/out/wonder.ko" \
  "<workdir>/wt/s24-wondertap/out/wonderprobe.ko" 1
```

It disables Wi-Fi (stock), loads the driver, polls `qca_s23_wonder_priv` with the probe until the
driver's reinit publishes it, then loads `wonder.ko`. Expect `RESULT: wonder loaded`.
**Never run `cmd wifi set-wifi-enabled enabled` while the patched driver is loaded** — it crashes/reboots
the phone every time (with or without the HALs started).

## The two blockers

1. **Patched driver + Wi-Fi.** The S24 *control* driver (Wondertap off) connects Wi-Fi; every
   PAS/Wondertap build leaves `wlan0` DOWN, and enabling Wi-Fi crashes/reboots. The build uses
   `CONFIG_WLAN_FEATURE_11BE` + `_MLO` only as a shim for the S24 host code (the qca6490 profile is
   11AX). Suspect: the MLO/11BE shim or the PAS adapter's probe-time vdev.
2. **~~Mosey `start` payload~~ — solved.** `bul` = `int[] channels`, a bare `Binder` (death only),
   `int = Integer.MAX_VALUE`, `byte[] bix`. `bix` is a small config protobuf (field 9 = channel
   bandwidth), and the country code goes through `update(cc)`. `src/moseyctl` builds all of it; on the
   stock driver the daemon decodes it and stops at `Could not find wiphy <wonder>`. With wonder loaded
   it now gets as far as the driver's PAS bring-up (blocker 1b).
3. **Firmware gate (the real blocker).** After `update US`, `start` runs `wlan_hdd_wondertap_init`;
   the psoc idle restart succeeds, but the firmware resets (`MHI ... RDDM(4)`) on the **channel change
   for the PAS/NDI vdev**. Skipping the dual-mac HW-mode change with no STA
   (`src/qcacld-patch/wondertap_nosta.py`) does not help. The firmware advertises neither
   `WMI_SERVICE_PASSTHRU_VDEV_CHAN_HOP_SCHEDULE_SUPPORT` (bit 496) nor
   `WMI_SERVICE_PASSTHRU_VDEV_AMPDU_RA_SUPPORT` (506) — `FW 2.0.0.11.358.30` (WCN6850) predates Samsung's
   Wondertap/PAS. No host patch can add a firmware capability. The error path also panics
   (`ucfg_dp_destroy_intf`, `PANIC_ON_BUG`) → reboot.

## Mosey binder client

```
NDK=/opt/homebrew/share/android-commandlinetools/ndk/29.0.14206865/toolchains/llvm/prebuilt/darwin-x86_64/bin/aarch64-linux-android34-clang
adb pull /system/lib64/libbinder_ndk.so /tmp/libbinder_ndk.so
$NDK -O2 -o moseyctl src/moseyctl/moseyctl.c /tmp/libbinder_ndk.so
adb push moseyctl /data/local/tmp/; adb shell su -c 'chmod 755 /data/local/tmp/moseyctl; /data/local/tmp/moseyctl version'
```

`version` is safe and returns 3. The client must associate an `AIBinder_Class` with the **exact**
interface descriptor (`com.google.android.moseyservice.IMoseyService`) before `transact`; newer
libbinder_ndk refuses a remote transaction otherwise. `app_process` is killed on this build, so the
native client is the only route.

```
moseyctl version
moseyctl update US                 # cache the country code (driver needs it at if_up)
moseyctl start 6,44,149 4802 10    # channels, bix hex, hold seconds
moseyctl run   US 6,44,149 4802 10 # update + start in one process
python3 src/moseyctl/mkbix.py --bw 2 --hopping   # emit bix hex
```

The daemon logs (`logcat -s mosey_daemon`) show `Decoded StartMoseyConfig: ...` (the whole `bix`), then
`Starting radio with channels [...]`; the driver logs (`dmesg`) show `[wondertap] Init failed: ...` when
a cache is missing.

The app classes (for reference) are in the Mosey APK inside
`out/mosey-airdrop-v1.0.3.zip` → `mosey/MoseyApp.apk`. Decompile with jadx; the Android client is
`bmc`/`buk`, the parcelable `bul`, and the `start` writer is `dfm.aQ` (writes the leading `1`). The
Pixel variant (`bme`/`cmt`) is 3-field and does not match this service.

## Next steps, in order

The Wondertap/PAS driver route is blocked by this phone's firmware (no PASSTHRU vdev services 496/506),
so there is no short host-only fix left. Pick one:

1. **Firmware swap** to a qca6490 `amss20.bin`/`phy_ucode20.elf` whose firmware has 496/506 (S24-class).
   Nothing runtime-only; breaks the "no partition writes" rule; we do not have such a blob.
2. **Native port into the stock driver's NAN/NDI datapath** (supported by this firmware), per
   `porting-map.md` — weeks, and the phone's NAN/NDI path is already proven.
3. **Stop at outbound** (S23 → Mac/iPhone works); document inbound as unsupported on this firmware.

If a PAS-capable firmware is ever tried, first make failures non-fatal (build without `PANIC_ON_BUG`,
fix `ucfg_dp_destroy_intf`) so a bad start returns instead of rebooting. The Mosey side is done:
`src/moseyctl update/start` and `src/moseyctl/mkbix.py`.

## Builds

```
# kapi driver (0 undefined), worktree pas-ndi
cd "s23-work/wt/pas-ndi"
docker run --rm --platform linux/amd64 -v s23kvol:/work \
  -v ".../src":/clang:ro -v "$PWD":/repo:ro -v "$PWD/out":/out \
  s23kbuild-amd64 bash /repo/build/build-qca6490-s24.sh

# no-reg wonder, worktree s24-wondertap (uses src/wonder-patch from that worktree)
cd "s23-work/wt/s24-wondertap"
docker run --rm --platform linux/amd64 -v s23kvol:/work \
  -v ".../src":/clang:ro -v "$PWD":/repo:ro -v "$PWD/out":/out \
  s23kbuild-amd64 bash /repo/build/build-wonder-s24.sh
```

## Commits / docs

* Main: `7d45800` (binder client + findings), `b3fe49e` (bg-8 compat/tools/docs), `beb9d95`
  (provider-polling test), `5686052`/`236ac0a` (wonder up + crash), plus the earlier inbound docs.
* `s23-work/wt/pas-ndi` branch `inbound/pas-ndi`: `9e07854` / `9c4a532` (compat + docs).
* `s23-work/wt/s24-wondertap` branch `inbound/s24-wondertap`: `3ac4730` (four artefacts,
  verdict, build scripts).
* Docs: `STATUS.md`, `RESEARCH-LOG.md`, `s24-wondertap.md`, `kernel-compat.md`, `pas-ndi.md`,
  `monitor-wonder.md`, `mosey-app.md`.

## Do-nots

* No partition writes, no `--force`, no sales-code changes.
* Do not enable Wi-Fi with the patched driver.
* Use the phone lock (`s23-work/PHONE.LOCK`) for any phone-side harness.
* If the phone reboots/crashes, the stock driver is what boots; root may need the user.

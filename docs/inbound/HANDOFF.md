# Inbound AirDrop on the S23 — handoff (2026-11-24 07:45)

Read this first; then `docs/inbound/STATUS.md` and the last ~60 lines of `docs/inbound/RESEARCH-LOG.md`.

## TL;DR

The inbound radio is **built and proven**: the patched qca6490 driver plus `wonder.ko` load, register
with Samsung's Wondertap provider (`wlan ver 10 / wonder ver 10`) and create a phy named `wonder`.
The only thing not yet working is starting **Mosey's** share/receive session: the app's AIDL `start`
needs its real `bul` payload, and the app's own path (ShareLive Receive) requires Wi-Fi, which crashes
the patched driver.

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
2. **Mosey `start` payload.** `IMoseyService.start` (transaction 1) takes the Samsung parcelable `bul`:
   `dfm.aQ`’s leading `1`, then `int[] a`, `IBinder b`, `int c = Integer.MAX_VALUE`, `byte[] d`.
   Empty values → `EX_ILLEGAL_ARGUMENT`; a synthetic request **panics `mosey_server`** (SIGABRT, the
   module loop restarts it). The real `d`/fds come from the app's share request. The ShareLive
   **Receive** tab builds it, but is gated on Wi-Fi (blocker 1).

## Mosey binder client

```
NDK=/opt/homebrew/share/android-commandlinetools/ndk/29.0.14206865/toolchains/llvm/prebuilt/darwin-x86_64/bin/aarch64-linux-android34-clang
adb pull /system/lib64/libbinder_ndk.so /tmp/libbinder_ndk.so
$NDK -O2 -o moseyctl src/moseyctl/moseyctl.c /tmp/libbinder_ndk.so
adb push moseyctl /data/local/tmp/; adb shell su -c 'chmod 755 /data/local/tmp/moseyctl; /data/local/tmp/moseyctl version'
```

`version` is safe and returns 3. The client associates an `AIBinder_Class` with
`com.google.android.moseyservice.IMoseyService`; `app_process` is killed on this build, so the native
client is the only route.

The app classes (for reference) are in the Mosey APK inside
`out/mosey-airdrop-v1.0.3.zip` → `mosey/MoseyApp.apk`. Decompile with jadx; the Android client is
`bmc`/`buk`, the parcelable `bul`, and the `start` writer is `dfm.aQ` (writes the leading `1`). The
Pixel variant (`bme`/`cmt`) is 3-field and does not match this service.

## Next steps, in order

1. **Capture a real `bul` start payload.** Frida-hook the Mosey/ShareLive client's `start` during the
   known-good **outbound** share (Wi-Fi on, stock driver is fine; the app's own share path works) and
   dump `bul.a/b/c/d`. Then replay it with `moseyctl` (with the wonder radio loaded, no Wi-Fi) to see
   whether the same request brings the radio/session up. If outbound and receive differ, the `d`
   protobuf should reveal the mode flag.
2. **Or fix the patched driver's STA.** Rebuild the S24 host code **without** 11BE/MLO: stub the MLO-only
   `policy_mgr_*_ml_*`, `lim_passthru_*`, and T2LM types (bg-8's `s23_kapi_compat.h` is the pattern).
   If Wi-Fi then comes up with the Wondertap provider, the ShareLive **Receive** tab works and supplies
   the real start request itself.
3. Once either works: with `wonder` up and Mosey started, check `ls /sys/class/net` for
   `wonder0`/`radiotap0`, then test Mac → S23 (Finder AirDrop, channel 149). Keep the stock module as the
   rollback; a reboot is the whole undo.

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

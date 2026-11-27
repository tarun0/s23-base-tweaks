# Porting s23-us-tweaks (guide for coding agents)

This file is for an AI coding agent (or a person) working on this port. Read `README.md` first for what
each tweak does and what has been verified.

This port targets the **Galaxy S23 (base model, SM-S911\*)**, and was written for the **US unlocked
SM-S911U1**. The reference phones of the upstream project are S23 Ultras; keep that distinction in
mind whenever a path or a firmware name looks S918-flavoured.

| | Value for this port |
|---|---|
| Phone | SM-S911U1 (US unlocked, XAA/XAG; carrier U1 builds share the same firmware family) |
| Firmware | One UI 9 / Android 17, build `S911U1UEU8GZIF` (September 2026) |
| Kernel | GKI family `5.15.197-android13-8-34343818` (RTL: `…-abS911U1UEU8GZIF`) |
| Root | DFRoot + KernelSU LKM (`samsung-v2.2`) |
| AirDrop payload | upstream `payloads-S918WVLU8GZIF`, modules built for S918W GZIF |
| S24 source of the Wi-Fi/AirDrop files | SM-S928B firmware `S928BXXU6EZJB` (Android 17) |
| Play services | 26.11.25 (261125000) for `isMoseySupported`; 26.18.25 (261825000) for providers. This phone has 26.45.31 |
| Wi-Fi chip / driver | Qualcomm **qca6490** (WCN6855 family), PCI `17cb:1103`; stock module `qca_cld3_qca6490.ko`. **Not** kiwi/WCN7850 |
| AirDrop path on this phone | **Mosey-only**: install Google's Mosey app as a system app; no Wi-Fi driver or firmware swap |

> **AirDrop status on this port (latest: 2026-11-25, v1.1.8):** **S23 → Mac works** (49.9 MB verified,
> about 165 KB/s). **Mac → S23 works but is slow** (about 13–35 KB/s) through the monitor-receive bridge in
> `extras/s23-airdrop`. **S23 → iPhone** worked once and is not retested; **iPhone → S23 is not verified.**
> Current state and open work: [`docs/inbound/HANDOFF.md`](docs/inbound/HANDOFF.md). Outbound-only
> background: [`docs/mosey-only.md`](docs/mosey-only.md).
>
> **The kernel-module sections below do not apply to this phone.** They describe the driver-swap path
> for phones whose stock Wi-Fi driver is `kiwi_v2` (S23 Ultra-class). `tweaks.sh` sets
> `MOSEY_ONLY=1` on qca6490 and skips `airdrop_compat`, the driver swap and the firmware overlay
> entirely. On this phone `airdrop` uses `device/mosey.sh` (mount Mosey + run `mosey_server`).
>
> Standalone install: `extras/mosey-only/` (built zip in `out/mosey-airdrop-<version>.zip`). It mounts
> Mosey in `post-fs-data` (before PackageManager, no framework restart) and starts the daemon at boot.

## Rules (follow these on the user's phone)

1. **Show the user every script you run on the phone** (what it changes and how to undo it). The user
   has given standing approval (2026-11-24): no need to wait for a go-ahead, but keep showing it as you
   go. Rules 2–10 still apply.
2. **Never write to a partition.** Use module loads, tmpfs/overlayfs RAM overlays, bind mounts and
   runtime settings only. A reboot must always restore stock.
3. **Never touch the sales code**: `mps_code.dat`, `sales_code.dat`, `omc.info`,
   `persist.sys.matched_code`, `ro.boot.sales_code`. Changing it can factory-reset the phone.
4. **Never `setprop ctl.restart servicemanager`.** The phone reboots with `checkpoint_commit_failed`.
   Restarting zygote is fine. To make servicemanager reload VINTF manifests,
   `touch /apex/apex-info-list.xml`.
5. **Don't drive the phone's UI** (`input`, `monkey`) while the user is holding it. Ask them to tap.
6. **Run long phone jobs detached** in init's mount namespace, logging to a file, so a framework restart
   or Wi-Fi drop doesn't kill them:
   `su -c "nsenter -t 1 -m -- setsid sh script.sh </dev/null >/dev/null 2>&1 &"`
7. **Check before you claim.** Before saying something works, test it end to end on the phone. A loaded
   module or a set flag doesn't prove the feature works.
8. **Keep memory use bounded** on the computer. Decompile single classes (`jadx --single-class <cls>`,
   `JAVA_OPTS=-Xmx3g`), not whole multi-hundred-MB APKs.
9. **On a new port, keep “Auto apply on reboot” off** while you work, and remove
   `/data/adb/s23us/airdrop.ok` before testing a boot apply. `tweaks.sh safe` turns auto apply off and
   clears the markers. A boot loop is the one failure mode that makes a phone hard to recover
   (DFRoot → *Disable KSU Modules*, or Volume Down at boot for Safe Mode).
10. **Never bypass `airdrop_compat` on the driver-swap path.** The four modules in the payload were
    built for another build. The check (vermagic tail + every imported symbol CRC against the phone's
    own modules) is what makes loading them safe enough to try. If it refuses, find out which symbol
    differs; do not `--force`. On qca6490 (`MOSEY_ONLY=1`) there is no driver load at all, so this
    check is skipped.

## What depends on the firmware

| Piece | Firmware-specific? | What to redo for an S911 build |
|---|---|---|
| `battery`, `features` | No (One UI 9 floating features) | Check the tags still exist in `/system/etc/floating_feature.xml` |
| `hotspot6g` | Mostly no | Re-check `SemWifiApServiceImpl.isRegionFor6GCountry()` in `/system/framework/semwifi-service.jar`; `IN` must still pass |
| `callrec`, `india` | **Yes** | Make new files from **that** build's stock CSC files and add a `CALLREC_CSC` row + `XAC_*_MD5` (see “Carrier config”). None are bundled in this port. |
| `colortone` | **Yes**: the build's `SecSettings.apk` | `python3 -I tools/eadpatch.py SecSettings.apk <build>`, put the patch in `device/files/`, add the two MD5s to `SETTINGS_EAD` in `device/tweaks.sh`, add the build to `can_ct` in `install.sh` |
| `airdrop`, `wifi7` kernel modules (**kiwi phones only**) | **Yes**: kernel build | Either verify the S918-built modules against this build (below), or rebuild all four `.ko`s. Not used on qca6490. |
| `airdrop` payload (firmware, Mosey, supplicant) | Android version + S24 release | Re-extract from a matching S24 firmware. On qca6490 only `mosey/` + `moseyrun` are used. |
| Mosey-only AirDrop (`ShareLive` + SELinux policy) | **Yes**: the firmware | Check `ShareLive.apk` has the AirDrop strings, and `system_ext_{service,file,seapp}_contexts` have `IMoseyService`, `mosey_server_exec`, `mosey_app`. Verified on S911U1UEU8GZIF. |
| Play services flags `45704091`, `45723015` | Play services version | Needed for GMS to consider external providers; they do not by themselves make inbound work. |
| `AIRDROP_GKI`, `PAYLOAD*` | Yes | Update in `install.sh` and `device/tweaks.sh` |

Every firmware or hardware condition a tweak needs is checked in one place: `why_not` in
`device/tweaks.sh` prints the reason a tweak can't run (empty if it can), and `is_on` says whether it's
in effect. The module page shows `why_not` as “Not available: …”, apply logs `<tweak>: skipped: …` and
leaves it out, and the log ends with `on:` / `not on:`. When a tweak gains a requirement, add it to
`why_not` so it never gets offered and then silently skips.

Collect this from the phone first:

```sh
adb shell 'getprop ro.product.model; getprop ro.build.PDA; getprop ro.csc.sales_code; uname -r; getprop ro.build.version.release'
adb shell 'dumpsys package com.google.android.gms | grep -m1 versionCode'
adb shell su -c 'cat /proc/config.gz' | gunzip > phone.config
adb shell su -c 'ls /vendor_dlkm/lib/modules /system_dlkm/lib/modules'
```

## Kernel modules

`kiwi_v2.ko` (the S24 qcacld-3.0 driver with Wondertap), `wonder.ko`, `mhifix.ko` and `bwfix.ko` are
out-of-tree modules for the phone's **running** kernel. Two things must match exactly, or `insmod`
fails:

- **vermagic**: the `UTS_RELEASE` string. With `MODVERSIONS` the kernel compares only the part after
  the release name (`SMP preempt mod_unload modversions aarch64`), which is why one build serves every
  model and every build of one GKI month.
- **Symbol CRCs** (`MODVERSIONS`): every imported symbol's CRC must equal the phone's. A mismatch shows
  in `dmesg` as `disagrees about version of symbol`.

### Using the S918-built modules on an S911 build

`device/kocrc.sh` prints the `__versions` section of a `.ko` (symbol → CRC) with nothing but toybox.
`tweaks.sh airdrop-check` uses it like this:

1. The four payload modules' vermagic tail must equal the stock `qca_cld3_kiwi_v2.ko`'s.
2. Every symbol the payload imports must have the **same CRC** in the phone's own modules, and must be
   present in `/proc/kallsyms`. Symbols the stock modules don't mention are counted as unverifiable but
   allowed if the kernel exports them.
3. The verdict is cached in `/data/adb/s23us/airdrop-compat`, keyed on `uname -r` + the payload's hash.

Run `tweaks.sh airdrop-check` on the phone. On a computer, `tools/kocompat.py` and `tools/modcmp.py`
do the same with pulled modules:

```sh
mkdir -p mods && adb pull /vendor_dlkm/lib/modules mods/v && adb pull /system_dlkm/lib/modules mods/s
python3 -I tools/kocompat.py mods/v <payload>/kiwi_v2.ko <payload>/wonder.ko <payload>/mhifix.ko <payload>/bwfix.ko
python3 -I tools/modcmp.py <S918W modules dir> mods/v      # want "Wi-Fi stack: IDENTICAL"
```

If the checks pass but the apply still fails, read the apply log and `dmesg | grep -iE
"kiwi_v2|cnss|mhi|wonder"` before trying anything else. The `guard` loop saves the kernel log and
reboots cleanly if the Wi-Fi firmware crashes.

### Building S911-native modules

You need the S23 kernel source for the target build and the S24 source the payload came from. Samsung
publishes per-build zips at <https://opensource.samsung.com>:

- `SM-S911B_17_Opensource.zip` (base model; the U/U1/W/N models share it) → extract `Kernel.tar.gz`
  to `/work/s23` in the Docker volume.
- `SM-S928B_17_Opensource.zip` (S24, for `vendor/qcom/opensource/wlan`: the driver, Wondertap and
  `wonder`) → `/work/s24`.

```sh
docker build -t s23kbuild build -f build/Dockerfile
docker build -t s23kbuild16 build -f build/Dockerfile.cc16
run() { docker run --rm --platform linux/amd64 -v s23kvol:/work -v /path/to/clang-r450784e:/clang:ro \
          -v "$PWD":/repo:ro -v "$PWD/out":/out "$@"; }
run s23kbuild   bash /repo/build/prep-vendor-tree.sh   # set UTS_RELEASE to the phone's uname -r
run s23kbuild   bash /repo/build/build-kiwi.sh         # out/kiwi_v2.ko
run s23kbuild   bash /repo/build/build-wonder.sh       # out/wonder.ko
run s23kbuild16 bash /repo/build/build-mhifix.sh       # out/mhifix.ko
run s23kbuild16 bash /repo/build/build-bwfix.sh        # out/bwfix.ko
```

`build/Module.symvers.base` and `build/extra.symvers` hold **S918W GZIF** CRCs. Regenerate them from
the S911 build's own modules before building:

```sh
python3 -I tools/symvers.py Module.symvers.stock mods/v/*.ko mods/s/*/*.ko
# move module-exported symbols (cfg80211, mac80211, cnss2, ipa, …) into extra.symvers
awk -F'\t' 'NR==FNR{w[$2]=1; next} !($2 in w)' extra.symvers Module.symvers.stock > Module.symvers.base
```

Then check the result **on the phone** with `tweaks.sh airdrop-check` (or `kocrc.sh` comparisons) before
shipping: every imported symbol must have the same CRC as in the stock list. Prefer a real `insmod`
with `mode=0` for `mhifix` first (report only, changes nothing).

Hard-coded values that may need re-deriving: `mhifix.c`'s `struct mhi_controller`/`mhi_device` offsets
(from `/sys/kernel/btf/mhi`), `fw_alloc_size` and `NEW_FW_DDR_SIZE` (run `insmod mhifix.ko mode=0`
and read `dmesg`), `plat_env` and `cnss_mhi_bw_scale.cfi_jt` (must exist in `/proc/kallsyms`), and any
CFI function-type mismatch across the cnss2 boundary (run `build/cc16wrap.sh`, read
`cfi_strict.log` — a mismatch panics the phone with a CFI failure).

Ship the new modules in a payload named for the build (e.g. `airdrop-S911U1UEU8GZIF.tar.gz`), pin its
SHA-256 in `PAYLOADS`, and add the build to your documentation. `airdrop_compat` then passes on that
build without relying on the CRC coincidence.

## Payload (S24 files)

The release file `airdrop-S918WVLU8GZIF.tar.gz` is downloaded by the phone and unpacked to
`/data/adb/s23us/payload/airdrop/`. Everything that isn't built from source comes from the S24 Ultra
firmware, which you can download with [samloader](https://github.com/samloader/samloader) or a similar
tool (model `SM-S928B`, a CSC such as `EUX`). Unpack `super.img` with `lpunpack` and mount or extract
the `system`, `system_ext` and `vendor` images.

| File | From the S24 image |
|---|---|
| `fw/amss20.bin`, `fw/phy_ucode20.elf`, `fw/regdb.bin` | `vendor/firmware/kiwi/` (keep the S23's own board file `bdwlan*`) |
| `mosey/` | `system_ext`: `priv-app/MoseyApp`, `bin/mosey_server`, `lib64/libmosey_daemon_ffi.so`, `etc/permissions`, `etc/sysconfig`, `etc/vintf/manifest` entries for Mosey |
| `wifi7/wpa_supplicant` | `vendor/bin/hw/wpa_supplicant` |
| `wifi7/android.hardware.wifi.supplicant-V2-ndk.so` | `vendor/lib64/` |

Built from this repo: `moseyrun` (`src/moseyrun`), `pbflag` (`src/pbflag`), and a static `sqlite3`.
Use NDK `aarch64-linux-android34-clang -O2 -static`.

**Match Android versions.** Mosey and the supplicant link against the phone's system and vendor
libraries. Take them from an S24 release on the same Android version as the target S23. Before
shipping, compare each binary's `NEEDED` libraries (`llvm-readelf -d`) with what exists on the phone.

Then rebuild the tarball and update `PAYLOAD`, `PAYLOAD_SHA256`/the `PAYLOADS` table and `VERSION`.

## Play services

Quick Share only hands AirDrop to Mosey when two Nearby flags are on. `tweaks.sh` sets them as local
overrides in `phenotype.db`:

- config package `com.google.android.gms.nearby`;
- account 0;
- the flags are added to `flag_overrides` and linked from `experiment_states_to_overrides`;
- the `nearby.pb` snapshot is patched with `pbflag`.

If a newer Play services renames them, Google's server config is the place to look (search the
decompiled Nearby classes for `enableExternalProviders`). Don't guess flag numbers.

## Carrier config (`callrec`, `india`)

The upstream files are XAC/EUX/INS and are not bundled here. For a US sales code, decode that build's
own `cscfeature.xml`, add the recording keys, and gate on its MD5:

1. `tools/omcdecode.py salts.txt shifts.txt in out` decodes a stock file. The 256-entry `salts` and
   `shifts` arrays come from `SemCscFeature` in the phone's `/system/framework/framework.jar`;
   decompile that one class.
2. Put the decoded file (plus `callrec_voice_recording`, `callrec_voice_recording_second_sim` or the
   current equivalents) in `device/files/<csc>/`.
3. Add a `CALLREC_CSC` row (sales code, firmware, path, MD5 of the stock file, folder in `files/`) and
   the matching `XAC_*_MD5`-style gate in `csc_check`.
4. Never reuse files across firmware versions. The MD5 gates make the tweak refuse any other stock
   file, which is the point.

Neither tweak ever touches the sales code.

## Releasing

- Build the zip with `module/build.sh`. Bump the version in `CHANGELOG.md` and `module/module.prop`
  (version and versionCode).
- If you publish it, add a KernelSU `updateJson` to `module/module.prop` pointing at your own
  `update.json`; this checkout deliberately has none.

## Pushing to the fork (read before any `git push`)

- The fork is `tarun0/s23-ultra-tweaks` (remote name `fork`). Its `main` is **upstream's** branch. Never
  push to it from this repo.
- Always push with an explicit destination: `git push fork main:s23-base-tweaks`.
  A plain `git push fork main` would overwrite the fork's `main`.
- Tags follow the same rule: `git push fork <tag>`, never `--tags` (it can push tags you did not mean).
- Check first with `git ls-remote fork`. Do not force-push (`--force`) without the user's say-so.

## Known dead ends (don't retry)

- **Wi-Fi 7 hotspot:** the S23's `hostapd` has no 802.11be code. The S24's logs
  `CONFIG_IEEE80211BE not for hostapd` and fails `addAccessPoint`. A 6 GHz Wi-Fi 6E hotspot works with
  the stock hostapd.
- **`cmd overlay fabricate`** can't target policy-restricted resources such as
  `com.android.wifi.resources` (state `STATE_NO_IDMAP`). A static RRO in `/product/overlay` also needs
  an `allowed-system-preload-apps.xml` entry on Samsung (“Package is not in allowed list”).
- **Toggling Wi-Fi around a driver swap:** Samsung turns Wi-Fi back on by itself about 0.4 s after a
  hotspot stops. Stop the hotspot, wait, turn Wi-Fi off, and confirm `cmd wifi status` says
  `Wifi is disabled` before `rmmod`. Otherwise WifiSelfRecovery fights you. `wifi_down` in `tweaks.sh`
  does this.
- **The KernelSU manager app** makes some anti-tamper apps (e.g. CRED) crash in the background. The
  user chose to keep it installed.

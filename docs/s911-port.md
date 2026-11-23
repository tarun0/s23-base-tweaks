# The S911 port: what AirDrop does differently here

> **Applies to kiwi_v2 phones only.** This page describes the driver-swap path, which needs the stock
> Wi-Fi driver to be `kiwi_v2`. A retail **SM-S911U1 has `qca_cld3_qca6490.ko` (PCI `17cb:1103`)** and
> no kiwi firmware; on that phone none of these modules are loaded. AirDrop there is **Mosey-only** —
> read [`mosey-only.md`](mosey-only.md) instead. Verified 2026-11-24: S23 → Mac works; inbound does
> not.

This page explains the one part of the port that isn't a copy of the Ultra project: how AirDrop gets
its kernel modules and how the module decides they are safe to load on an SM-S911U1.

## Why it isn't a straight copy

The Ultra project ships four out-of-tree modules (`kiwi_v2.ko`, `wonder.ko`, `mhifix.ko`, `bwfix.ko`)
built for S918WVLU8GZIF. `insmod` accepts a module only when:

1. its **vermagic** matches the running kernel. With `CONFIG_MODVERSIONS` the kernel ignores the
   release token (`5.15.197-android13-8-34343818-abS918WVLU8GZIF`) and compares the rest
   (` SMP preempt mod_unload modversions aarch64`); and
2. every symbol the module **imports** has the same CRC as the exporting side (`vmlinux` or a vendor
   module). A difference is refused at load time, before the module's init runs.

So a module built for one build loads on another when both hold. That is how the Ultra project runs
S918W-built modules on S918B and S918U1 builds, and it is the assumption this port tests rather than
believes.

## What `airdrop_compat()` checks, in order

Run it on the phone:

```sh
adb shell su -c "sh /data/adb/modules/s23_us_tweaks/tweaks.sh airdrop-check"
```

It is also the first thing an AirDrop apply does, before `wifi_down` takes the Wi-Fi driver down.

1. **Model** is `SM-S911*`.
2. **Kernel family** is `5.15.197-android13-8-` (the GKI the payload was built on).
3. **Stock pieces exist**: `/vendor_dlkm/lib/modules/qca_cld3_kiwi_v2.ko` and `/vendor/firmware/kiwi/`.
4. **Vermagic tail**: the payload's `kiwi_v2.ko` and the phone's own stock driver must have the same
   text after the release token. Different kernel options (no `MODVERSIONS`, KASAN, a different
   preemption model) end the check here.
5. **Symbol CRCs**: `device/kocrc.sh` reads each module's `__versions` section (a pure-shell ELF reader;
   toybox `od` + `awk`). For every symbol the four payload modules import:
   * if a stock module imports the same symbol, the CRCs must be equal;
   * if no stock module mentions it, it is counted as unverifiable unless `/proc/kallsyms` lacks it,
     which counts as missing.
6. **Verdict** and counts are cached in `/data/adb/s23us/airdrop-compat`, keyed on `uname -r` plus the
   payload's own hash, so it runs once per kernel/payload pair.

A refusal happens before any mount or module load. The apply logs the reason, leaves AirDrop and
Wi-Fi 7 out, and applies the rest of the picked tweaks.

## What a pass does not prove

The CRC check proves the **ABI** fits: structure layouts and function signatures the payload shares
with `cnss2`, `mhi`, `ipa`, `cfg80211` and `mac80211` are the same as the ones your kernel was built
with. It cannot prove that the S24 firmware behaves on S911 hardware. The pieces that cover the known
failure modes are still there:

* `mhifix` frees the firmware-download buffers (sized for the S23's firmware, too small for the S24's);
* `bwfix` acknowledges the firmware's PCIe Gen3 request with the Gen2 the S23's root port supports;
* the `guard` loop watches for `Received firmware hang event`, saves `dmesg` and reboots cleanly;
* `back_to_stock` unmounts the firmware overlays and reloads the stock driver on any failure after
  `wifi_down`.

## If it refuses

Do not force it. The message names the symbols that differ. Two useful next steps:

* Pull both module sets and compare on a computer:
  ```sh
  mkdir -p mods && adb pull /vendor_dlkm/lib/modules mods/v && adb pull /system_dlkm/lib/modules mods/s
  python3 -I tools/kocompat.py mods/v <payload>/kiwi_v2.ko <payload>/wonder.ko <payload>/mhifix.ko <payload>/bwfix.ko
  python3 -I tools/modcmp.py <S918W modules dir> mods/v
  ```
* Build the four modules for your build (AGENTS.md → “Building S911-native modules”) and ship them as
  `airdrop-S911U1UEU8GZIF.tar.gz`, pinning its SHA-256 in `PAYLOADS`.

## First-run checklist on an S911U1

Do this once, in order, with auto apply off:

1. `tweaks.sh status` — model, firmware and kernel as expected.
2. `tweaks.sh airdrop-check` — read the verdict. Note the "N symbols match … M can't be compared"
   line. A large mismatch count is the answer.
3. Apply a non-Wi-Fi tweak first (`battery` or `display`) to confirm the module's basic plumbing works.
4. Apply `airdrop` alone. Watch `tweaks.log`; Wi-Fi should come back within ~45 s.
5. On an iPhone/Mac: AirDrop → Everyone for 10 minutes. On the S23: share → Quick Share →
   *Share with Apple devices*.
6. Only after that: switch on auto apply, and only if you want it.

If step 4 ends in a firmware crash, the phone reboots by itself after saving the log; reboot is stock.
If the driver refuses to unload or Wi-Fi won't come back, reboot and open an issue with the report from
`Status → Make a bug report`.

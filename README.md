# s23-us-tweaks

> **Credits and origin.** This project builds on
> [dtechterminal/s23-ultra-tweaks](https://github.com/dtechterminal/s23-ultra-tweaks) (GPL-2.0), the
> S23 Ultra tweak set, and keeps its licence. The S23 base port (Qualcomm qca6490 Wi-Fi, Mosey-only AirDrop,
> and the inbound driver work) has diverged too far from upstream to send a pull request, so it lives in
> its own directory. The preferred route is a fork of the upstream repository that carries this work as a
> branch, with no PR. That fork is [tarun0/s23-base-tweaks](https://github.com/tarun0/s23-base-tweaks),
> and this work is on its branch `s23-base-tweaks`. The fork's `main` is upstream's and is left unchanged.
>
> **Models used in development:** DeepSeek 4.1 Flash, Claude Opus, Claude Sonnet, Claude Haiku, and Qwen
> (the local model). Commit messages record the co-author model where one wrote the commit.

AirDrop for a rooted **Galaxy S23 (base model, SM-S911\*, written for the US unlocked SM-S911U1)**.
**AirDrop is the only feature this port has tested and shipped.** The other tweaks in this README come
from the upstream S23 Ultra project and are carried over untested; see [Upstream tweaks](#upstream-tweaks-not-tested-or-shipped-on-this-port).

## Features at a glance

* **AirDrop, S23 → Mac/iPhone:** Mosey-only path (Quick Share hands Apple devices to Google's Mosey app). Verified to a Mac, 49.9 MB.
* **AirDrop, Mac → S23 (inbound):** experimental monitor-receive bridge, about 13–35 KB/s. Details in [docs/inbound/HANDOFF.md](docs/inbound/HANDOFF.md).
* **Built-in troubleshooter:** `doctor.sh`, WebUI *Check & fix*, *Restart Play services*, and self-heal for a dead receive monitor.
* **Hotspot and Wi-Fi start mitigation** (v1.1.8): keeps memory blocks free so the hotspot starts after long uptime with the AirDrop driver.
* **Safety:** auto-apply is off by default, failed AirDrop applies pause themselves, and two bad boots turn auto-apply off.

Not tested on this phone and not in the release: every other tweak (camera, display, Galaxy AI, battery,
Wi-Fi 7, 6 GHz hotspot, carrier and colour tone). See below.

> **Educational project.** Published for education and research, provided as is, with no warranty.
> Samsung, Google, Qualcomm, Apple and other names and marks belong to their owners; this project claims
> no ownership of them. See [Legal](#legal).

Runtime only: no flashing, and nothing is written to any partition. Every change is a kernel module
load, a RAM overlay, a bind mount or a runtime setting, so **a reboot returns the phone to stock**.

**This port is new.** Read [What is verified](#what-is-verified-and-what-is-not) before you start.
AirDrop works in both directions on an SM-S911U1 (inbound is experimental and slow). Everything that
touches Wi-Fi checks your exact kernel first and refuses when the pieces don't fit. That is deliberate: a mismatched Wi-Fi driver is
the one way this kind of tweak can leave you with a phone that reboots instead of one that boots.

## Upstream tweaks (not tested or shipped on this port)

Everything below except AirDrop is inherited from [dtechterminal/s23-ultra-tweaks](https://github.com/dtechterminal/s23-ultra-tweaks)
and is still in `device/tweaks.sh`. It was **not run on the SM-S911U1**, is **not in the v1.1.8 release**,
and may not work on the S23 base. The upstream project verified these on an S23 Ultra, not on this phone.

### Connectivity

* **AirDrop** with iPhones, iPads and Macs: Quick Share → *Share with Apple devices* · `airdrop`
  * **On the S23 base (qca6490) it is Mosey-only**: One UI 9 already has the Quick Share UI and the
    Mosey SELinux policy, so the only piece needed is Google's Mosey app installed as a system app.
    No Wi-Fi driver or firmware is touched. Verified **S23 → Mac/iPhone**.
  * **Inbound (Mac/iPhone → S23)**, experimental: a patched `qca6490` driver plus a monitor-receive
    bridge in `wonder.ko`; ~15–35 KB/s. With inbound on, sends go over AWDL at ~165–450 KB/s (49.9 MB
    to a Mac verified twice; iPhone verified with ~3 MB, not retested since v1.1.6). Macs on the same
    Wi-Fi are faster over LAN. Share from My Files or a file manager: Gallery videos fail with the
    pinned Mosey. If sends stall at ~100 KB, check that Play Store hasn't updated Mosey (the module
    removes such updates). Status, numbers and open work: [docs/inbound/HANDOFF.md](docs/inbound/HANDOFF.md).
    Keep the S23 on **5 GHz Wi-Fi or none** while using AirDrop: on 2.4 GHz the receive monitor gets no
    frames and Apple devices aren't found. An iPhone can take ~30 s to appear.
    With inbound on, the Wi-Fi firmware can crash about once a day, and then Wi-Fi and the hotspot
    won't turn on. The module's **Fix Wi-Fi & hotspot** button (v1.1.9) is built to repair that without a reboot.
    Since v1.1.10 the hotspot also starts after days of uptime: the driver no longer needs a free 64 KB block of
    memory for it (see [extras/s23-airdrop/README.md](extras/s23-airdrop/README.md)).
    The repair was verified by hand; the button itself has not run on a real crash yet.
    Both directions ship as one module with two toggles,
    [`extras/s23-airdrop`](extras/s23-airdrop/README.md); how inbound works is in
    [docs/inbound/RESEARCH-LOG.md](docs/inbound/RESEARCH-LOG.md).
  * On kiwi_v2 phones (S23 Ultra-class) it adds the S24's Wi-Fi driver and firmware plus two Play
    services flags. The four kernel modules are checked against **your** kernel first (vermagic and
    every imported symbol CRC, read from your own stock modules).
* **Wi-Fi 7 multi-link (MLO)** with Wi-Fi 7 routers. Needs AirDrop · `wifi7`
* **6 GHz Mobile Hotspot** (Wi-Fi 6E, 160 MHz): Mobile Hotspot → Band → 6 GHz · `hotspot6g`

### Camera

* **Log video**: Camera → Pro video gets the LOG button (10-bit HEVC) · `logvideo`
* **Director's view** (front and back at once) and Super steady's **horizontal lock** · `camextras`
* **Camera HDR processing**: puts back the multi-frame and low-light HDR steps One UI 9 removed.
  The libraries come from the S23 Ultra's One UI 6 build; **untested on the S23** · `camerahdr`
* **2023 ArcSoft HDR**: the One UI 6 HDR engines instead of today's. Same caveat · `hdr2023`
* **4K auto framing** in video. Reported to make the camera fail on an S23 Ultra, so Camera leaves it
  out; pick it by hand · `autoframe`
* **10-bit HDR video from the front cameras in any app** (Camera2 HLG10). Patches a copy of your own
  camera driver and keeps it only if a front camera then really offers 10-bit · `tenbit`

### Display and graphics

* **Lock screen wallpaper on Always On Display** · `display`
* **Adaptive color tone**: needs a patched copy of the build's Settings app. No S911 build has been
  patched yet, so this reports *not available* · `colortone`
* **Vulkan rendering**: apps draw with Vulkan instead of OpenGL · `vulkan`

### Galaxy AI and Samsung apps

These bind S24 or One UI 6 files over the S23's. They are the same files the Ultra port uses, and are
**untested on an S911**: the apps may differ between the two models.

* `galaxyai` Now Brief, Creative Studio and Call Assist (219 MB download)
* `audioeraser` Audio Eraser in Gallery (34 MB download)
* `settingssearch` the S24's Settings search bar (10 MB download)
* `callscreen` Call screening, which installs Samsung Language Core as a normal app (3.1 GB). Screening
  and voice messages work; the AI summary and replies don't (Samsung's model is built for another NPU).
  **Survives a reboot**; undo with `pm uninstall com.samsung.android.offline.languagemodel`
* `bargein` Bixby barge-in (untested)

### Battery and settings

* `battery` Battery health and cycle count in Settings → Battery → Battery information
* `features` Auto power on/off schedule and louder VoIP calls

### Carrier

* `callrec`, `india` — the code is present, but **no carrier files are bundled**: the Ultra project's
  files were made from XAC/EUX/INS firmware and would be wrong for a US CSC. They report *not
  available* until files are made from your own build (see [AGENTS.md](AGENTS.md)).

## Before you start

You need:

1. **A Galaxy S23** (SM-S911\*; the US unlocked SM-S911U1 is what this was written for) on **One UI 9 /
   Android 17**. The AirDrop path needs the GKI kernel family `5.15.197-android13-8-…` (the US GZIF
   build has it). Other builds report why they can't take it.
2. **Root, from two apps:**
   * **DFRoot** (by diabl0w): [github.com/diabl0w/DFRoot](https://github.com/diabl0w/DFRoot). It roots
     the stock, locked-bootloader firmware at runtime by loading KernelSU, and does it again at every
     boot (its *Start at Boot* setting).
   * **KernelSU manager, Samsung build `samsung-v2.2`**:
     [its samsung-v2.2 release](https://github.com/diabl0w/KernelSU/releases).
   Install both APKs, open DFRoot and tap **LAUNCH ROOT** once.
3. **Optional, for the `adb` commands:** a computer with
   [Android platform-tools](https://developer.android.com/tools/releases/platform-tools), USB debugging
   on, and `KernelSU → Superuser → Shell` allowed.

> Root has side effects: some apps with anti-tamper checks refuse to run while the KernelSU manager is
> installed. You do this at your own risk.

## Install

1. Download `s23-us-tweaks-v….zip` from this project's releases (or build it: `module/build.sh`).
2. **KernelSU → Modules → Install** and pick the zip. It checks the model and prints whether your
   kernel is the family the AirDrop modules were built on.
3. **Reboot.** DFRoot roots the phone during boot and KernelSU activates the module.
4. **KernelSU → Modules → S23 US Tweaks → the page icon.** Pick tweaks and tap **Apply**.

The page greys out tweaks your phone can't take and says why. During an AirDrop apply, Wi-Fi drops for
~30 s and the screen goes black for ~30 s while Android restarts. The page closes during that; reopen
it to see the result. The module's action button (▶) re-applies your saved picks.

To remove it: **KernelSU → Modules → S23 US Tweaks → Remove**, then reboot.

## Safety: auto apply is off, and it protects itself

This is the part that matters on a new port.

* **“Auto apply on reboot” is off by default.** The module never re-applies anything at boot until you
  switch it on. Turn it on only after a manual apply has worked.
* **AirDrop is never auto-applied before it has worked once by hand.** The boot apply leaves AirDrop
  (and Wi-Fi 7) out until a manual apply has turned it on successfully. After that it is included.
* **AirDrop pauses itself after two failures.** It is left out of later automatic applies until you
  apply it by hand. The other tweaks keep working.
* **Two bad boots turn auto apply off by itself.** If an automatic apply doesn't finish (a reboot in
  the middle) or fails, the next boot skips it and says why; a second bad boot switches auto apply off
  for good and posts a notification.
* **The kernel modules are checked before Wi-Fi is touched.** `airdrop-check` (page → Status, or
  `tweaks.sh airdrop-check`) compares the vermagic and every imported symbol CRC of the four modules
  with your kernel's own modules:
  * different kernel family → refused;
  * a single differing or missing symbol → refused, and the log names it;
  * all match → the apply continues.
* **A watchdog covers a Wi-Fi firmware crash.** If the S24 firmware ever crashes, the log is saved and
  the phone reboots cleanly instead of hard-resetting.

If you are stuck anyway:

| Situation | What to do |
|---|---|
| Something looks wrong after applying | Reboot. Everything above is gone. |
| Automatic apply at boot goes wrong | It turns itself off after two bad boots. If you can't get in, open **DFRoot → Disable KSU Modules** and reboot, or hold **Volume Down** while booting for Safe Mode. |
| You can reach adb | `adb shell su -c "sh /data/adb/modules/s23_us_tweaks/tweaks.sh safe"` |
| Want it all gone | Remove the module in KernelSU and reboot. The module's uninstall script undoes the Play services flags, Language Core and the camera setting, then deletes its state. |

## Using AirDrop

1. On the iPhone/Mac: Control Center → AirDrop → **Everyone for 10 minutes**, unlocked, close by.
2. On the S23: share a photo → **Quick Share** → **Share with Apple devices**. Apple devices show up
   in the list.

If no Apple device shows up after the first apply, Play services may not have picked up its two flags
yet: `adb shell su -c 'am force-stop com.google.android.gms'`, then open Quick Share again.

**On the S23 base (qca6490)** AirDrop is app-level and needs no driver swap:

1. Install `out/s23-airdrop-<version>.zip` (source and build script in `extras/s23-airdrop/`; it
   replaces the older `mosey_airdrop` and `s23_airdrop_inbound` modules — remove those first), then
   reboot. KernelSU mounts Mosey before PackageManager and starts its daemon.
2. Keep **Share with Apple devices** on in Quick Share settings, and **Who can share with you** not
   "No one".
3. Share → Quick Share → *Share with Apple devices*. Wi-Fi does not drop on this phone.

**Inbound (Mac/iPhone → S23), experimental:** tick *Receive from Apple devices* in the module's
WebUI, reboot (+ DFRoot). Then keep **Location on** and open **Quick Share → Receive**; the Mac lists
the phone. Expect ~15–35 KB/s, and the router Wi-Fi drops while a receive session is open (a monitor
interface is used to hear the Mac). Details: [extras/s23-airdrop/README.md](extras/s23-airdrop/README.md).

### Why an S23 can do this at all

> **On an S23 base (qca6490, PCI `17cb:1103`) this whole driver-swap description does not apply.**
> AirDrop there is **Mosey-only**: One UI 9 already has the Quick Share UI and the Mosey SELinux
> policy, and only Google's Mosey app needs installing as a system app. That is verified working for
> S23 → Mac/iPhone. Inbound uses a different, experimental route (patched driver + monitor bridge);
> see [docs/mosey-only.md](docs/mosey-only.md), [docs/inbound/](docs/inbound/) and the module in
> `extras/s23-airdrop/`.

Samsung's S24-and-newer phones do AirDrop through Google's **Mosey** stack: the phone speaks Apple's
peer-to-peer Wi-Fi protocol (AWDL) itself, using a Qualcomm firmware feature called *Wondertap*. The
**S23 Ultra** shares the S24's WCN7850/kiwi Wi-Fi stack and can take those pieces. The **S23 base does
not**: it has Qualcomm's `qca6490` (WCN6855 family, PCI `17cb:1103`), and its AirDrop path is
Mosey-only — see [docs/mosey-only.md](docs/mosey-only.md). The list below is the kiwi path, which the
`airdrop` tweak uses only when the stock driver is `kiwi_v2`:

1. **S24 Wi-Fi driver** (`kiwi_v2.ko`), built against the S23 kernel.
2. **S24 Wi-Fi firmware** (`amss20.bin`, `phy_ucode20.elf`, `regdb.bin`) in an overlay; the S23's own
   board file stays.
3. **`mhifix.ko`** frees the cnss2/MHI firmware download buffers, which are sized for the smaller
   boot-time firmware.
4. **`bwfix.ko`** answers the firmware's PCIe Gen3 request with Gen2, which is what the S23's root port
   supports.
5. **`wonder.ko`**, Google's virtual Wi-Fi driver that Mosey drives.
6. **Mosey** (`MoseyApp.apk`, `mosey_server`, `libmosey_daemon_ffi.so`) in `/system_ext`, and
   `moseyrun` to start the daemon the way the S24's init script does.
7. **Play services**: two Nearby flags (`45704091`, `45723015`) as local overrides.

The files come from the upstream project's release. The kernel modules in it were built for
S918WVLU8GZIF; the S23 and S23 Ultra share the GKI kernel and the Wi-Fi stack, but that is exactly the
sort of assumption this port refuses to make silently — hence the on-phone check. `docs/s911-port.md`
explains what it verifies and how to build S911-native modules instead.

## What is verified, and what is not

**Verified on this port's own SM-S911U1** (S911U1UEU8GZIF, 2026-11-24):

* **AirDrop S23 → Mac/iPhone** with the Mosey-only path: Quick Share lists the Apple device and a
  49.9 MB file was received by a Mac. The standalone KernelSU module survives a reboot (Mosey mounted
  in `post-fs-data`, daemon started by `service.sh`).
* **Mac → S23 (inbound), experimental:** 19.6 KB, 1 MB and 10 MB files received byte-identical
  (SHA-256 checked), through the module end to end (boot apply, monitor up/down per Quick Share
  session, Wi-Fi back afterwards). ~15–35 KB/s: the phone receives through a monitor interface and
  cannot MAC-ACK the Mac's frames on this firmware. Faster needs a native receive-path port (see
  [docs/inbound/RESEARCH-LOG.md](docs/inbound/RESEARCH-LOG.md)).
* `airdrop-check`, `probe` and the module page report the Mosey-only path as READY.

Verified on the reference S23 Ultra (S918WVLU8GZIF) by the upstream project: AirDrop end to end,
Wi-Fi 7 supplicant (a multi-link connection only with a Wi-Fi 7 router), 6 GHz hotspot, Log video,
camextras, battery, features, tenbit, and the S24 app binds.

**Not verified on an SM-S911U1**:

* Wi-Fi 7 and the kiwi driver swap: not applicable to this phone's qca6490 stack.
* The S24/One-UI-6 payload binds (`galaxyai`, `audioeraser`, `settingssearch`, `camerahdr`, `hdr2023`):
  the apps and libraries are shared Qualcomm/Samsung code in principle, but the S23 base may differ.
* `tenbit`: the patcher looks for the camera driver's instructions rather than fixed offsets and
  reverts if the driver doesn't stay up, but it has only been run on S23 Ultra builds.
* `battery`, `features`, `display`, `logvideo`, `camextras`, `vulkan`, `hotspot6g`: plain feature flags
  and runtime settings; they check that the tag/file exists first.
* `colortone` and the carrier tweaks are **not available** on this port yet (no patched S911 Settings
  app, no US carrier files).

## Commands

```sh
adb shell su -c "sh /data/adb/modules/s23_us_tweaks/tweaks.sh status"
adb shell su -c "sh /data/adb/modules/s23_us_tweaks/tweaks.sh airdrop-check"
adb shell su -c "sh /data/adb/modules/s23_us_tweaks/tweaks.sh autostart off"
adb shell su -c "sh /data/adb/modules/s23_us_tweaks/tweaks.sh safe"
adb shell su -c "cat /data/adb/s23us/tweaks.log"
adb shell su -c "cat /data/adb/s23us/boot.log"
```

The module page shows all of this, plus a one-tap bug report (`Status → Make a bug report`) that
leaves out the serial number, email addresses, MAC addresses and IMEI.

## Building / porting

* `module/build.sh` builds the module zip (scripts and page only; each tweak's files are downloaded
  when it is first applied).
* **Kernel modules**: the shipped payload's modules were built for S918WVLU8GZIF. To build ones for
  your own S911 build, follow [AGENTS.md](AGENTS.md) (Samsung kernel source, S24 kernel source, clang,
  Docker). `build/` has the upstream Dockerfiles and scripts; the symbol versions in
  `build/Module.symvers.base` are the S918W GZIF ones and must be regenerated from **your** phone's
  modules with `tools/symvers.py`.
* `tools/kocompat.py` and `tools/modcmp.py` compare a payload's modules with a firmware's stock modules
  on a computer; `device/kocrc.sh` is the same check in a form the phone can run.

## Legal

The scripts and `src/` are GPL-2.0 (see `LICENSE`); the kernel modules have to be. The payload also
contains files from Galaxy S24 firmware and Google's Mosey app; those belong to their owners and are
used only so an S23 can use a feature its hardware supports. This project is not affiliated with
Samsung, Google, Qualcomm or Apple. AirDrop is a trademark of Apple Inc.

**Educational purpose.** This project is published for education and research: to document how the
S23's Wi-Fi, AirDrop and Quick Share stack works and how it was ported. It is provided as is, with no
warranty. Use it at your own risk, on hardware you own, and only where it is legal to do so.

**No ownership claimed.** We do not claim ownership of Samsung, Google, Qualcomm, Apple or any other
third party's software, firmware, firmware-derived files, names, logos or trademarks. All copyrights,
trademarks and other intellectual property belong to their respective owners. Names are used only to
describe compatibility.

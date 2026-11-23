# Changelog

## v1.1.0 — AirDrop works on the S23 base (Mosey-only)

- **AirDrop now works on an SM-S911U1 without the S24 Wi-Fi driver.** One UI 9's Quick Share already
  has the AirDrop UI and the firmware already has the Mosey SELinux policy; the only missing piece was
  Google's Mosey app installed as a system app. `airdrop` detects a qca6490 phone (`MOSEY_ONLY=1`) and
  skips the driver swap; `device/mosey.sh` mounts Mosey and runs `mosey_server`. Verified end to end:
  49.9 MB sent from Quick Share to a Mac. See [docs/mosey-only.md](docs/mosey-only.md).
- **Standalone module** in `extras/mosey-only/`: a 5 MB KernelSU zip that mounts Mosey in
  `post-fs-data` (before PackageManager, no framework restart) and starts the daemon at boot.
  Build with `MOSEY_SRC=<payload dir> extras/mosey-only/build.sh`.
- `install.sh` offers AirDrop on a qca6490 phone and marks Wi-Fi 7 unavailable (it still needs the
  S24 driver).
- **Not working yet:** Mac/iPhone → S23 (inbound advertising). It needs the real `wonder`/Wondertap
  radio; the stock driver's monitor interface drops STA and cannot be retuned to channel 149.
  Details and the two remaining routes are in `docs/mosey-only.md`.
- `README.md` "Why an S23 can do this at all" is superseded for the S23 base by the new doc; the
  original WCN7850/kiwi description does not match this phone (qca6490, PCI `17cb:1103`).

## v1.0.0 — first S911 port

- **Ported to the Galaxy S23 (base model, SM-S911\*, written for the US unlocked SM-S911U1)** from
  dtechterminal/s23-ultra-tweaks. Model gate, state folder (`/data/adb/s23us`), module id
  (`s23_us_tweaks`) and the module page are all this port's own.
- **AirDrop is checked against the phone's kernel before anything loads.** The payload's four modules
  were built for S918WVLU8GZIF on the same GKI family. `airdrop_compat()` compares the vermagic tail
  and every imported symbol CRC (read from the phone's own stock modules with `device/kocrc.sh`)
  before Wi-Fi is touched. A mismatch skips AirDrop and Wi-Fi 7; the other tweaks still apply. New
  command: `tweaks.sh airdrop-check` (also a button on the module page).
- **Auto apply on reboot is off by default**, and the page now warns before it is turned on. New
  `tweaks.sh safe` command and a *Turn off auto apply now* button.
- **Boot-apply fail-safes**: two bad boots switch auto apply off; AirDrop is left out of automatic
  applies until it has worked once by hand; after two AirDrop failures it pauses itself
  (`airdrop.hold`) until applied by hand. All of it is shown on the page and in `status`.
- **Carrier tweaks are not available yet**: the Ultra project's XAC/EUX/INS files are not shipped, and
  no US CSC has call recording. The code stays for a future CSC.
- **Adaptive color tone is not available yet**: it needs a patched copy of the build's Settings app;
  none exists for an S911 build.
- The module zip now includes `device/kocrc.sh`, and `module/build.sh` ships it.

Everything else is the upstream tweak set (Wi-Fi 7, 6 GHz hotspot, camera, display, Galaxy AI,
battery), with descriptions marking what has not been tested on an S911.

# mosey_airdrop — standalone AirDrop module for the S23 base

A 5 MB KernelSU module that enables **AirDrop in Quick Share** on a rooted Galaxy S23 base
(SM-S911\*, stock `qca6490` Wi-Fi). It installs Google's Mosey app as a system app with a read-only
RAM overlay and starts its daemon. No Wi-Fi driver, firmware or partition is touched.

Verified on **SM-S911U1, S911U1UEU8GZIF, Android 17**: S23 → Mac/iPhone works (49.9 MB sent).
**Inbound (Mac/iPhone → S23) does not work yet** — see [../../docs/mosey-only.md](../../docs/mosey-only.md).

## Build

The module needs eight files from the upstream AirDrop payload (`airdrop-S918WVLU8GZIF.tar.gz`,
SHA-256 `84787b2527d71cbb6cb23ba04a51e3539e1f466e6ab6fe1e489fc67b04879202`), under `mosey/` and its root:

```
MoseyApp.apk  mosey_server  libmosey_daemon_ffi.so  moseyrun
privapp-permissions-com.google.android.mosey.xml  preinstalled-packages-com.google.android.mosey.xml
hiddenapi-allowlist-mosey.xml  manifest_mosey.xml
```

Then:

```sh
MOSEY_SRC=/path/to/that/folder extras/mosey-only/build.sh
# -> out/mosey-airdrop-v1.0.0.zip
```

## Install / remove

1. KernelSU → Modules → Install → pick the zip.
2. Reboot. `post-fs-data.sh` mounts Mosey before PackageManager; `service.sh` grants permissions and
   runs `moseyrun` in a loop.
3. Quick Share settings: **Share with Apple devices** on, **Who can share with you** not "No one".
4. Remove the module and reboot to undo (`/system_ext` is stock again). `uninstall.sh` also deletes
   `/data/data/com.google.android.mosey`.

## Files

| File | Purpose |
|---|---|
| `module.prop` | module id `mosey_airdrop` |
| `customize.sh` | model/SELinux/Play services checks |
| `post-fs-data.sh` | overlay + bind mounts of the three Mosey files |
| `service.sh` | permissions + keep `mosey_server` running |
| `uninstall.sh` | stop daemon, remove app data |
| `nl80211tool.c` | test-only helper (phy rename / monitor interface); not shipped in the zip |

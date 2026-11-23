# AirDrop on an S23 base: the Mosey-only path

Verified on **SM-S911U1, S911U1UEU8GZIF, Android 17, One UI 9** on 2026-11-23/24. This is what actually
works on this phone; the driver-swap path in the rest of this repo does not apply to it.

## Result

| Direction | Status |
|---|---|
| S23 → Mac / iPhone | **Works.** Quick Share lists the Apple device; a 49.9 MB APK was received by the Mac. The Mac's `sharingd` log shows AirDrop scan/advertise activity. |
| Mac / iPhone → S23 | **Not yet.** The phone is not advertised as an AirDrop receiver. See [Inbound](#inbound-why-it-does-not-work-yet). |

## Why no driver swap is needed

One UI 9 on this phone already contains everything except the app:

* `ShareLive.apk` (Quick Share) has the AirDrop UI ("Share with Apple devices") and the
  `CapabilitySource` gate.
* The firmware already defines `mosey_app`, `mosey_server_exec`, `mosey_service` and the
  `com.google.android.moseyservice.IMoseyService/default` service context.
* The only missing piece is `com.google.android.mosey` installed as a Google-signed **system app**.

Mosey then uses BLE discovery and the phone's normal Wi-Fi link. The S24's `kiwi_v2` driver, its
firmware and `wonder.ko` are not involved. This phone's Wi-Fi chip is `qca6490` (PCI `17cb:1103`,
WCN6855), not the WCN7850/kiwi the upstream port assumes.

## The ShareLive gate (decompiled `CapabilitySource`)

`isMoseySupported` is true when all of these hold:

1. Mosey is installed as a system app (`FLAG_SYSTEM` or `FLAG_UPDATED_SYSTEM_APP`).
2. Its signing certificate SHA-256 is one of
   `82f90326951d14e08010b2a26cce329be2b09e74752158b7640e04a544676878` or
   `b3dc8d36fd86b60bf1b4bec3ea6f4e756e11e40c0ca007fa71d9ba21b0f89115`.
3. Play services is **26.11.25 (261125000) or newer**; providers are enabled from **26.18.25
   (261825000)**. This phone has 26.45.31.
4. The app declares `com.google.android.mosey/.ExternalSharingService` with action
   `com.google.android.nearby.SHARING_PROVIDER`.

No hardware check is made. Mosey's own version is irrelevant to the gate.

## Install (easy path)

`out/mosey-airdrop-v1.0.0.zip` (source in `extras/mosey-only/`):

1. KernelSU → Modules → Install.
2. Reboot.
3. On the Apple device: AirDrop → **Everyone for 10 minutes**.
4. S23: share → **Quick Share** → **Share with Apple devices**.
5. Quick Share settings must have **Share with Apple devices** on (it is, by default) and
   **Who can share with you** not "No one".

The module mounts Mosey into `/system_ext` in `post-fs-data.sh` (before PackageManager scans, so no
framework restart), and `service.sh` grants its permissions and keeps `mosey_server` running. Remove the
module and reboot to undo; `/system_ext` is stock again.

The repo's own `airdrop` tweak also detects this phone (`MOSEY_ONLY=1`) and uses `device/mosey.sh`
instead of the driver swap.

## The two Play services flags

The upstream tweak sets two Nearby flags in `phenotype.db` (config package
`com.google.android.gms.nearby`, account 0): `45704091` and `45723015`. They survive a reboot in this
phone's database. Delete those rows to undo.

## Inbound: why it does not work yet

Mac → S23 requires the phone to **advertise** an AirDrop receiver. Mosey's native daemon does that
through a real `wonder` radio interface (AWDL/Wondertap on the S24). This phone has no such interface:

* The driver creates monitor interfaces (`nl80211tool addmon` succeeds), but that **takes STA down**
  and `setchan 5745` returns `EBUSY`; the radio cannot be pinned to AWDL's channel 149 while in use.
* Renaming `phy0` to `wonder` makes Mosey's `find_wiphy` succeed but it still does not create its
  interface; the stock `qca6490` driver does not implement the `0x1A11` vendor commands the daemon
  needs.
* GMS's external-provider flags do not change this: GMS advertises its own Nearby provider, not Mosey's
  radio. On Samsung builds GMS never starts its external-provider registry at all, so the Java Mosey
  app's provider is never bound; MCF talks to the native `mosey_server` instead (see
  [inbound/mosey-app.md](inbound/mosey-app.md)).

Getting inbound requires one of:

1. Build `qca6490` from Samsung's Android 17 `qcacld-3.0` with `wlan_hdd_wondertap.c` enabled and
   export `qca_s23_wonder_priv`, then build `wonder.ko` against it (AGENTS.md's kernel flow, re-aimed at
   `qca6490`). Unproven: the WCN6855 firmware must accept the passthru vdev.
2. A virtual `wonder` driver that forwards raw frames to the stock monitor interface and fakes the
   vendor commands. The monitor interface works, but it is exclusive with STA and cannot yet be tuned
   to channel 149, so this remains research.

## Verified details worth keeping

* Payload used: upstream `airdrop-S918WVLU8GZIF.tar.gz`, SHA-256 `84787b25…79202`; only its `mosey/`
  folder, `moseyrun` and two tools are used here.
* `MoseyApp.apk` versionCode 27391, Google-signed, SYSTEM.
* `mosey_server` registers `com.google.android.moseyservice.IMoseyService/default` as uid system in
  `u:r:mosey_server:s0`.
* SELinux already allows `tun_socket`, `netlink_generic_socket`, `packet_socket`,
  `capability net_admin net_raw` for `mosey_server`.

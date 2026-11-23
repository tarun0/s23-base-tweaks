# Track D (BLE) — every change made, for cleanup

Session 2026-11-24 00:31–01:02. Worktree `s23-work/wt/ble` (branch `inbound/ble`).

## Phone (SM-S911U1)

| Change | Undo | State |
|---|---|---|
| Installed `net.s23tweaks.bledrop` from `tools/inbound/ble/bledrop.apk` (`adb install -r -g`), then `pm grant` for BLUETOOTH_ADVERTISE / BLUETOOTH_SCAN / BLUETOOTH_CONNECT / ACCESS_FINE_LOCATION / POST_NOTIFICATIONS | `adb uninstall net.s23tweaks.bledrop` | **uninstalled** (`pm list packages -u` empty, `pm path` empty, no process) |
| App started via `am start -n net.s23tweaks.bledrop/.MainActivity` (advertise / mDNS / HTTP modes), then `am force-stop` | nothing left behind | **stopped** |

No partition writes, no system properties, no mounts/overlays, no reboots, no changes to
`/data/adb/s23us` or the `mosey_airdrop` module (it was neither started nor modified by this track).
All phone commands went through `tools/inbound/phone-run.sh` (exclusive lock).

One leftover from the pre-existing session, not from this track: `pm`/`am` print
`SecurityException: Shell does not have permission to access user 11 / 150` for multi-user listing
(Samsung profiles) — harmless, present before these tests.

## Mac (macOS 27.2.1, "Macbook")

| Change | Undo | State |
|---|---|---|
| Opened Finder's AirDrop window (Cmd+Shift+R) and left it open for the tests | close the window | open |
| `log stream` debug captures + screenshots → `docs/inbound/ble-captures/` | `rm -rf docs/inbound/ble-captures` (tracked in git) | kept as evidence |
| Published a test mDNS service `8f3a91c25d6e._airdrop._tcp` with `dns-sd -R` and a throwaway HTTP listener on 8770 | the `dns-sd`/`python3` processes were killed | stopped |
| `brew install blueutil` (Bluetooth power cycling) — hung on the “Allow applet to use Bluetooth?” TCC prompt | `brew uninstall blueutil` | **uninstalled** |
| Brew also auto-removed the then-unused `icu4c@78` during that uninstall | `brew install icu4c@78` if any package complains | removed |
| Dismissed the Bluetooth TCC prompt with *Don't Allow* (no permission was granted) | nothing to undo | dismissed |
| Scratch files in `/tmp` (`sd20h.log`, `br*.txt`, `*.png`, `mdns_adv.log`, `httpd.log`, `sharingd_stream.log`, `mdnsresp.log`) | macOS clears /tmp | deleted (the 52 MB log was trimmed into `docs/inbound/ble-captures/excerpts/`) |

Nothing was written to `/Library`, no kernel extensions, no network configuration changes, and no
system setting was modified (AirDrop was already `DiscoverableMode = Everyone` from the earlier
session).

## Artifacts added to the repo (branch `inbound/ble`)

```
src/bledrop/                              app source (manifest + 2 Java files), no Gradle
tools/inbound/ble/{build.sh,run-test.sh,mac-capture.sh}
tools/inbound/ble/bledrop.apk             built APK, sha256 in the session report
docs/inbound/ble.md                       findings
docs/inbound/ble-captures/                screenshots + trimmed log evidence + excerpts/
docs/inbound/RESEARCH-LOG.md              test entry + track status
```

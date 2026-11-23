# Inbound AirDrop track D — the BLE advertisement (branch `inbound/ble`)

**Question:** can a BLE-only Apple AirDrop advertisement make a Mac list the S23?

**Answer: no.** A BLE advertisement is neither necessary nor sufficient on the Mac side. macOS
never scans for AirDrop (type 5) advertisements while its AirDrop browser is running; it *lists*
peers from Bonjour `_airdrop._tcp` endpoints and **refuses every endpoint that is not reachable over
AWDL**. Verified on this Mac (macOS 27.2.1 / 26B131) against the S23 (SM-S911U1, `S911U1UEU8GZIF`) on
2026-11-24.

Consequences:

* Nothing in the BLE path gets us inbound. The advertisement is a *beacon for the peer's own* scan
  loop, and this Mac's loop is off while browsing.
* The mDNS/HTTP half of Mosey's receive path is real and already implemented (`brl`), but publishing
  `_airdrop._tcp` on the shared Wi-Fi network is dropped by `sharingd` with
  **`AWDL not yet available for serviceName`**. The S23 needs an AWDL interface (the `wonder` radio)
  for inbound; that is the next required piece, and it is the same blocker the other tracks hit.

---

## 1. The advertisement, byte for byte

### 1.1 What Mosey sends

`com.google.android.mosey` 27391, `defpackage/btn.java` → `v()` (the `SendProvider.startDiscovery()`
path):

```java
AdvertiseSettings.Builder() .setAdvertiseMode(2)      // ADVERTISE_MODE_LOW_LATENCY
                           .setTxPowerLevel(3)        // ADVERTISE_TX_POWER_HIGH
                           .setConnectable(false)
                           .setDiscoverable(false)
                           .setOwnAddressType(2)      // ADDRESS_TYPE_RANDOM  (privileged!)
byte[] b = new byte[20];
b[0] = 5; b[1] = 18; b[10] = 1;                       // 0x12 = 18 = body length
dgc.a.g(b);                                           // fills b[11..18] with two random int32 LE
new AdvertiseData.Builder()
        .addManufacturerData(76, b)                   // 76 = 0x004C = Apple
        .addServiceUuid(ParcelUuid.fromString("0000fcf1-0000-1000-8000-00805f9b34fb"))
        .build();
```

`dgc.g()` (byte layout confirmed in the decompiled code) writes `b[11..14] = rand32 LE`,
`b[15..18] = rand32 LE`; `b[2..9]`, `b[19]` stay 0.

On the air — this is a *legacy* advertisement and it is exactly 31 bytes, i.e. the whole payload:

```
02 01 06                                          Flags (added by Android): LE General Discoverable
18 FF 4C 00                                       AD: manufacturer, Apple
        05 12 00 00 00 00 00 00 00 00 01          type 5, len 18, 8 zero bytes, 0x01
        RR RR RR RR RR RR RR RR                   two random int32, little-endian
        00
03 03 F1 FC                                       AD: 16-bit service UUID 0xFCF1
```

Captured from the phone while advertising (`logcat -s bledrop`, Test A/B):

```
BLE adv: manufacturer id=0x004C body(20)=0512000000000000000001a394f3c2efc8d40800
BLE adv: full ad record (flags 020106 + 0xFF + 0x03):
         02010618ff4c000512000000000000000001a394f3c2efc8d408000303f1fc
BLE adv: onStartSuccess mode=2 tx=3 timeout=0
```

Only bytes `[11..18]` vary (random per `startAdvertising`); everything else is constant. There is no
0x0000 "flags" AD structure beyond Android's own, and no room for another field: 3 + 24 + 4 = 31.

**Privilege note.** `setOwnAddressType(2)` makes `BluetoothLeAdvertiser.startAdvertising()` throw
`SecurityException: Neither user N nor current process has android.permission.BLUETOOTH_PRIVILEGED`.
Mosey may do it because it ships an allowlist entry (`privapp-permissions-com.google.android.mosey.xml`:
`BLUETOOTH_PRIVILEGED`, `LOCAL_MAC_ADDRESS`, …). A normal app must leave the address type alone
(the MAC then uses its own random/static address). Our app makes it opt-in (`--es ownaddr 2`).

### 1.2 Apple's real Type-5 body (ground truth from this Mac)

The Mac's own AirDrop advertisement was captured from `bluetoothd`'s debug log
(`docs/inbound/ble-captures/excerpts/mac-own-adv-packets.txt`):

```
Current advertisement packet: {length = 20, bytes = 0x051240deecb80000000003fc944d8e1a76f50900}
```

and the same packet decoded by CoreBluetooth (`AirDropNW.BLE` / `CBAdvertiser` log lines,
`excerpts/mac-advertiser-fields.txt`):

```
AirDropNW.BLE: Starting Type 5 advertisement for AirDrop with rate: … , contactHash: <private>
AirDropNW.BLE: Setting auth tag on <private> to <private>
AirDropNW.BLE: Type 5 advertiser activated, starting aggressive advertise timer (22s)
CBAdvertiser: Activated …, adVs 3, adH1 0xFC94, adH2 0x4D8E, adH3 0x1A76, adH4 0xF509, suDMs 8
CBAdvertiser: Update …, adFl 0x40 < TempAuthTag >, adTa <46 c6 1f>, adVs 3, adH1 0xFC94 …
```

Mapping the fields onto the 20 bytes gives Apple's layout (and shows exactly where Mosey differs):

| bytes | Apple | Mosey |
|---|---|---|
| `[0]` | `0x05` AirDrop | `0x05` |
| `[1]` | `0x12` body length (18) | `0x12` |
| `[2]` | **flags** `adFl` — `0x40` = “temporary auth tag present” | `0x00` |
| `[3..5]` | **temp auth tag** `adTa`, 3 bytes, rotates with the Bluetooth address (“Bluetooth address changed, updating temp auth tag if necessary”) | `0x00 0x00 0x00` |
| `[6..9]` | **contact hash** (4 bytes); all-zero in “Everyone” mode | `0x00 0x00 0x00 0x00` |
| `[10]` | **version** `adVs` = `0x03` | `0x01` |
| `[11..18]` | **four 16-bit AirDrop-ID hashes**, big-endian, from `AirDropRandomHashUUIDKey1..4` (`adH1..adH4`) | 8 random bytes |
| `[19]` | `0x00` | `0x00` |

So “random vs derived” for Mosey's payload: only `[11..18]`. Apple derives `[11..18]` from its rotating
AirDrop ID (the `HashManager` DB) and `[3..5]` from the Bluetooth address.

### 1.3 The receive side of Mosey has no BLE advertisement at all

`defpackage/brl.java` (`ReceiveProvider`) is the side that would answer a Mac:

* `startNsdAdvertising()` registers `_airdrop._tcp` with `NsdManager` and TXT `flags=489`
  (`cys.s()` → aconfig flag `45732860`, default `"489"`), service instance name = 12 hex chars
  (`dgc.bd()`, randomly rotated), and starts an **HTTP server on a random port** whose routes are
  the AirDrop ones: `/Discover`, `/Ask`, `/Upload` (`bni.java` case 5, `cwg.b(...)`).
* It **scans** BLE (`brb extends ScanCallback`): any advertisement *not* carrying the FCF1 UUID makes
  it call `shouldAdvertiseNsdFlow(true)` → “Found valid scan result, attempting to start mosey” →
  NSD advertising starts.
* It never calls `startAdvertising` (only `btn`, the send side, does).

So on a Pixel 10 the Mac→phone direction works like this: the phone publishes `_airdrop._tcp` over the
`wonder` (AWDL) interface it creates, and the Mac reaches it there. There is no BLE data path, no GATT,
and no mDNS-over-Wi-Fi fallback.

## 2. What the Mac does with it

From `sharingd` debug logs (`log stream --predicate 'subsystem == "com.apple.sharing" OR subsystem ==
"com.apple.bluetooth"' --level debug`), subsystems and messages:

| Subsystem | What it does |
|---|---|
| `AirDropNW.BLE` | Advertises (“Starting Type 5 advertisement for AirDrop … contactHash”, “Setting auth tag”, 22 s aggressive timer, then default rate). **Scans only on demand**: “Starting to scan for AirDrop” appeared twice in 22 h of logs, each time for ~3 s, and only immediately after the Bluetooth controller powered on. Never while the AirDrop window was open. |
| `AirDropNW.Discovery` / `.Bonjour` / `.AppService` | Produces the peer list: “Service names to discover”, “Current service name timeouts”, “Endpoints discovered”, “All unfiltered endpoints”, “All mapped endpoints”, “Returning validated endpoints”, “Sorted endpoints”. Peers exist here or not at all. |
| `AirDropNW.Discovery.Bonjour` | `AWDL not yet available for serviceName <private>` — the endpoint is dropped because it is not reachable over AWDL. |
| `AirDropNW` | “AirDrop Bonjour server ready” (publishes its own `_airdrop._tcp` while the UI is open), “Advertised endpoint txtRecord: <private>”, “No PIN info found in TXT record”, `SDAirDropNearFieldService` (the “bring devices close” path). |
| `AirDropHashStore`, `AirDropNW.IDMS` | Contact-hash DB and Apple-ID handle lookup for “Contacts Only”. |
| `SFBLEScanner [NearbyInfo]` / `[NearbyAction]` | The other BLE scans: Continuity type `0x10` (NearbyInfo) and `0x0F` (NearbyAction) — Handoff/AutoUnlock/nearby-action, **not** AirDrop. |

Answer to “AWDL action frames? BLE GATT? mDNS/IP?”: **mDNS + IP over AWDL**. Neither implementation
has a GATT data path, and no GATT activity appears in the Mac's logs. The list is a Bonjour
`_airdrop._tcp` browse; the transfer is the SRV-target port (Apple uses 8770) with the AirDrop endpoints
`/Discover`, `/Ask`, `/Upload` — exactly the routes Mosey's `brl` serves (`bni.java` case 5:
`cwg.b("/Discover" …)`, `"/Ask"`, `"/Upload"`). Note Mosey's listener is a **plain**
`ServerSocketChannel` (`n.java`, no TLS upgrade in that layer), while Apple's side is HTTPS, so the
first thing to re-check when an AWDL interface exists is whether the Mac's `/Discover` arrives as TLS
and what it expects on the wire.

## 3. The minimum that was built

`src/bledrop/` — a 17 KB app, no Gradle, no root, no system changes:

| File | Purpose |
|---|---|
| `src/bledrop/java/.../MainActivity.java` | Launcher; keeps the process alive with a wake lock (a foreground service is refused: Android 12+ rejects FGS starts from adb's background context — `Background started FGS: Disallowed`) |
| `src/bledrop/java/.../Bridge.java` | The whole experiment: `ble` (Apple-format advertise), `mdns` (`_airdrop._tcp` + TXT `flags=489`), `http` (listener that logs everything the Mac sends), `scan` (logs every advertisement seen, for capturing Apple ground truth), `off` |
| `tools/inbound/ble/build.sh` | javac → d8 → aapt2 → zipalign → apksigner, using only `$ANDROID_HOME` build-tools |
| `tools/inbound/ble/run-test.sh` | install / adv / scan / logs / stop / uninstall, all through `tools/inbound/phone-run.sh` (exclusive lock) |
| `tools/inbound/ble/mac-capture.sh` | `log stream` + screenshot into `docs/inbound/ble-captures/` |
| `tools/inbound/ble/bledrop.apk` | the built APK (also `out/bledrop.apk`) — the tested binary is `tools/inbound/ble/bledrop.apk`, sha256 `505123724e4c27bc3771ef0f8826a30c7801b968343a4eadca29d3872bfe1039`; `build.sh` rebuilds the same code but not the same bytes (zip timestamps) |

Modes:

```sh
adb install -r -g tools/inbound/ble/bledrop.apk
adb shell pm grant net.s23tweaks.bledrop android.permission.BLUETOOTH_ADVERTISE
adb shell pm grant net.s23tweaks.bledrop android.permission.BLUETOOTH_SCAN
adb shell am start -n net.s23tweaks.bledrop/.MainActivity --es mode ble
adb shell am start -n net.s23tweaks.bledrop/.MainActivity --es mode ble+mdns+http
adb shell am start -n net.s23tweaks.bledrop/.MainActivity --es mode ble \
        --es payload 051240aabbcc0000000003112233445566778800   # Apple's exact layout
adb shell am force-stop net.s23tweaks.bledrop; adb uninstall net.s23tweaks.bledrop   # revert
```

## 4. Tests and results (2026-11-24, phone and Mac on the same LAN)

Mac AirDrop: `DiscoverableMode = Everyone`; Finder's AirDrop window open for every test; debug-level
capture running (`docs/inbound/ble-captures/*.sharingd.log`, summaries in `excerpts/negative-evidence.txt`).

| # | Mode | Phone side | Mac side | Finder |
|---|---|---|---|---|
| A | `ble` — Mosey's exact 20-byte body (random `[11..18]`) | `onStartSuccess mode=2 tx=3`; 31-byte record on the air | `AirDropNW.BLE` lines: **0**; the body never appears in any log | **No People Found** (`testA-bleonly.png`) |
| B | `ble+mdns+http` — same advertisement + `_airdrop._tcp` (`flags=489`, name `bledrop`) + HTTP listener | advertisement OK; `mDNS: registered as 'bledrop'`; `HTTP: listening on 0.0.0.0:8653` | Mac's mDNSResponder **did** see it on en0 (`dns-sd -B`: `Add 2 14 local. _airdrop._tcp. bledrop`) and `sharingd` immediately logged `AWDL not yet available for serviceName <private>` at `00:48:23.798`, 75 ms after the phone's registration at `00:48:23.723`. No resolve, no endpoint, **no HTTP request from the Mac** | **No People Found** (`testB-blemdns.png`) |
| C | `ble` with Apple's exact layout `05 12 40 aabbcc 00000000 03 1122334455667788 00` | `onStartSuccess` | `AirDropNW.BLE` lines: **0**; body never appears | **No People Found** (`testC-applepayload.png`) |

Extra control (Mac only): publishing an identical `_airdrop._tcp` service from the Mac itself was also
ignored (self-filtered), so Test B's `AWDL not yet available` message is the meaningful datum — mDNS
seeing the record and AirDrop rejecting it for lack of AWDL.

Notes / limits of the evidence:

* `log show` redacts private strings without `sudo` (`log config --mode private_data:on`), so endpoint
  *lists* cannot be read; the conclusions use the presence/absence of the pipeline messages plus the
  Finder screenshots.
* Triggering the Mac's AirDrop BLE scan on demand needs a Bluetooth power cycle. `blueutil` was tried
  and hung on the “Allow applet to use Bluetooth?” TCC prompt; it was dismissed and uninstalled.
  Since the scan only lives ~3 s at controller power-on and the list is Bonjour-driven, this was not
  pursued — Test C already shows the payload format is not the problem.
* Phone state changes: `net.s23tweaks.bledrop` was installed and then uninstalled (`pm list packages
  -u` empty, `pm path` empty, no process). Nothing else on the phone was touched: no partition writes,
  no properties, no mounts, no reboot, the `mosey_airdrop` module was not started or modified.

## 5. Next required piece

1. **AWDL is mandatory, not optional.** A `_airdrop._tcp` record on the infrastructure Wi-Fi link is
   visible to mDNSResponder and still rejected (`AWDL not yet available`), and no BLE-only
   advertisement is ever examined by the browser. So the phone must present an AWDL-like interface on
   which it publishes `_airdrop._tcp` and accepts TCP.
2. **`mosey0`/TUN is not a substitute.** The Mac connects to the SRV target of the endpoint it
   validated *over AWDL* (IPv6 link-local on the AWDL interface). An IP tunnel that terminates
   somewhere else is invisible to that browse, so no amount of tunnel/IP work substitutes for the
   AWDL interface appearing in the browse.
3. **Concretely:** produce the `wonder` interface (tracks A/B: monitor-bridge virtual phy, or qcacld
   PAS/NDI on qca6490). Once an interface exists that mDNS will publish on and TCP can bind on,
   Mosey's existing receive code is already sufficient: it registers `_airdrop._tcp` (`flags=489`),
   rotates the 12-hex instance name, binds an HTTP server on a random port and serves `/Discover`,
   `/Ask`, `/Upload`. There is no further BLE work to do.
4. If an AWDL interface is impossible, an Apple device can never see the phone; the remaining option is
   to make Quick Share's own nearby path (GMS provider, non-Apple transport) the inbound path, which
   is outside this track.

## 6. Cleanup / how to undo

* Phone: `adb uninstall net.s23tweaks.bledrop` (already done; `run-test.sh uninstall`).
* Mac: nothing persistent. Temporary: `brew install blueutil` → `brew uninstall blueutil` (Brew also
  auto-removed the then-unused `icu4c@78`; `brew install icu4c@78` restores it), one TCC prompt
  dismissed, `/tmp/sd20h.log`, `/tmp/*.png`, `/tmp/*.txt` scratch files, and the Finder AirDrop window
  that was opened for the screenshots.
* Logs and screenshots: `docs/inbound/ble-captures/` (the 30 MB raw capture for Test A was trimmed to
  `excerpts/`).

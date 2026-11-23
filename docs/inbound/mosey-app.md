# Track C — newer Mosey app / Phenotype flags (inbound AirDrop on SM-S911U1)

Branch `inbound/mosey-app`. Worktree `s23-work/wt/mosey-app`.
Phone: SM-S911U1, `S911U1UEU8GZIF`, One UI 9 / Android 17, kernel `5.15.197-android13-8-34343818-abS911U1UEU8GZIF`,
root DFRoot + KernelSU LKM. Play services `264531035` (26.45.31). Mosey app
`com.google.android.mosey` **27391** (`1.0.927074190`), Google-signed, mounted into `/system_ext` by the
`mosey_airdrop` module (outbound works).

## TL;DR — verdict

**No. A newer Mosey app or a Phenotype patch does not fix inbound.**

1. **There is no newer Mosey app to try.** The build in `thelok1s/mosey-extended` is `versionCode
   16753 / 1.0.884643880`, i.e. **older** than the 27391 (`1.0.927074190`) already installed. Android
   refuses to install it over the preloaded system app at all
   (`INSTALL_FAILED_VERSION_DOWNGRADE … Update version code 16753 is older than current 27391`), even
   with `-d`. Nothing in it differs in a way that could matter (identical advertising code, identical
   provider manifest, one flag gated method less).
2. **The `45713369` aconfig flag is not a gate.** It defaults to **true** in *both* builds
   (`cys.G()`/`cxs.I()` → `a.c(idx, "45713369", true)`), no Phenotype override exists for it, and the
   config package it belongs to is already registered (`mosey_app_android#com.google.android.mosey`).
   Setting it would be a no-op.
3. **The real blocker is on the GMS side, and it is not a flag.** GMS never *binds*
   `com.google.android.mosey/.ExternalSharingService` because GMS's **external-sharing-provider
   registry is never started** on this device. It resolves the service fine
   (`cmd package query-services -a com.google.android.nearby.SHARING_PROVIDER` returns exactly one,
   enabled, `exported=true`, `PROVIDER_VERSION=1`), it holds the bind permission, and Mosey passes every
   static gate. The registry is started only from `NearbySharingChimeraService.ae()` — i.e. when GMS's
   **own** Nearby Sharing has a *foreground* sharing state — and that function never runs here (its log
   line `Starting external provider registry if not running` never appears). On a Samsung build GMS's
   Nearby Sharing tile is disabled ("Disabled Nearby Share tile on Samsung SDK device") and
   `com.samsung.android.app.sharelive` only binds GMS as an *ExternalClientBridge* client.
4. **The phenotype patch (`sharing_package_whitelist_check_bypass=1`, correctly linked to the committed
   experiment state) changed nothing** — no bind, no log, no advertiser.
5. **The app does not need a "launch once":** its Phenotype config package was already registered
   before this track started. Launching it changed nothing.

The remaining inbound options are therefore the radio-side ones (wonder/NDI/PAS, tracks A/B), or a much
more invasive GMS intervention (see [§7](#7-what-would-actually-be-needed)).

## 1. Artifacts pulled from `thelok1s/mosey-extended`

Repo commit `7656696` (`Fix Airdrop Testing Guide link in README`), shallow clone, 53 MB.
Fetched with `git clone --depth 1 https://github.com/thelok1s/mosey-extended.git`
(the GitHub API tree was enumerated first with
`GET /repos/thelok1s/mosey-extended/git/trees/HEAD?recursive=1`).

| File | Bytes | SHA-256 |
|---|---|---|
| `system/product/priv-app/MoseyApp/base.apk` | 33 240 814 | `ac3b59b776570aa673aed462bd7dbb08cc1486adea5f5f884f848230ddf6a4be` |
| `…/MoseyApp/split_config.arm64_v8a.apk` | 782 572 | `cd2213488b5fa107966755c3dfcb435c85a06d94549c7965a83d5bca5932b49c` |
| `…/MoseyApp/split_config.en.apk` | 28 882 | `1170711ad580850869de8e52934b2331abb3ab6fd08dceb84ac986c0daf93b5f` |
| `…/MoseyApp/split_config.xxhdpi.apk` | 43 176 | `a1a1f058353547ec199888124e58bbc1821a0634076effe82937a6c06a59babd` |
| `system/product/etc/phenotype_patch.db` | 106 496 | `4bdaa6352ec5eaafd17b930cdcf15d817083415bac8a3347c0ece6382ed890fa` |
| `system/vendor/bin/mosey_server` | 1 508 320 | `8c156aaaba37f7659ae1bdf763bd1004e7290a429a518e1716b6490f2b28150f` |
| `system/vendor/lib64/libmosey_daemon_ffi.so` | 2 537 696 | `89c83ba82930696930968b5aa0d515983be96732697d2bf825e5bfb4ba549ea6` |
| `system/vendor/bin/sqlite3_mosey` | 1 407 144 | `46a48d462b821c085b1135d6a76d259a32de5a841c5cd491121e747dedb852ee` |
| `service.sh` | 11 526 | `2dcf2ab0226c57a2d7535da90fdb12547de64344a0397af7670174d749826cb6` |
| `sepolicy.rule` | 4 406 | `bb4e8f8997dd31d9be2aa6df4c78f379b110041ceb762934f91d052aa27e1cfa` |
| `module.prop` | 225 | `d904e0382547d631b7f9d32019c66f66ec05cb0f57021ed377851ee6d1b4d54d` |
| `customize.sh` | 1 677 | `2904f2114b566bdf31274daad95d445448ea9d6b58794f4e5117720342c00d45` |
| `system/vendor/etc/init/mosey.rc` | 176 | `14807fe800526c0c5271efea0e784677ee54ec90305a583c000d62d0d918ac44` |
| `system/product/etc/permissions/privapp-permissions-mosey.xml` | 653 | `5318fdf2c226575adb30b2c94b80cc350fe93aef15740ff94c3661c2101362fb` |

For comparison, the **currently installed** 27391 payload (`/data/adb/modules/mosey_airdrop/mosey/`,
pulled from `/system_ext`):

| File | Bytes | SHA-256 |
|---|---|---|
| `MoseyApp.apk` (27391, renamed from `base.apk`) | 5 143 339 | `e2d559965d1dbf2dbc892adc4f5181c859334a9063321e6c18e9141cdddc3aae` |
| `mosey_server` | 1 492 024 | `bd61914b…` (md5 on device) |
| `libmosey_daemon_ffi.so` | 2 651 632 | — |

So the repo's app is **6× larger** (33 MB + splits vs 5 MB, no splits) and its `mosey_server` /
`libmosey_daemon_ffi.so` are **older/differently built** than the S24-GZIF pair already in use.

## 2. Static comparison: 16753 (repo) vs 27391 (installed)

| | 16753 (`base.apk`) | 27391 (`MoseyApp.apk`) |
|---|---|---|
| versionCode | 16753 | **27391** |
| versionName | 1.0.884643880 | **1.0.927074190** |
| minSdk / targetSdk | 36 / **36** | 36 / **37** |
| platformBuildVersion | `Baklava` (37) | `DEV` (37) |
| Signer SHA-256 | `82f90326951d14e08010b2a26cce329be2b09e74752158b7640e04a544676878` | same |
| Signature scheme | v3 only (+ SourceStamp) | v3 only (+ SourceStamp) |
| dex | classes/2/3 = 64 760 / 3 036 536 / 401 484 | 68 556 / 3 080 012 / 435 476 |
| native (base) | none (in `split_config.arm64_v8a`) | `lib/arm64-v8a/liblivephoto_puller_jni.so` |
| aconfig flags in the `mosey_app_android` registry | 36 | 24 |

Both signers are the accepted cert (`82f90326…`, the first of the two ShareLive accepts), so
`isMoseySupported` point 2 is satisfied either way.

### Manifest: identical component set

Dumped with `aapt2 dump xmltree --file AndroidManifest.xml`, parsed and compared component-by-component.
Both declare exactly:

```
provider  com.google.android.mosey.ExpiringFileProvider            exported=false
service   com.google.android.mosey.ExternalSharingService           exported=true
          action   com.google.android.nearby.SHARING_PROVIDER
          permission com.google.android.gms.permission.ACCESS_NEARBY_SHARE_API
          meta-data com.google.android.gms.nearby.sharing.PROVIDER_VERSION = 1
          meta-data com.google.android.gms.nearby.sharing.PROVIDER_NAME    = "Mosey"
service   com.google.android.libraries.phenotype.registration.PhenotypeMetadataHolderService
activity  com.google.android.gms.common.api.GoogleApiActivity
service   com.google.android.gms.nearby.exposurenotification.WakeUpService
receiver  …performance.primes.transmitter.LifeboatReceiver
receiver  …phenotype.client.stable.AccountRemovedBroadcastReceiver
receiver  …phenotype.client.stable.PhenotypeUpdateBackgroundBroadcastReceiver
activity  …libraries.social.licenses.LicenseMenuActivity / LicenseActivity
service   com.google.android.build.data.PropertiesServiceHolder
```

No manifest difference of any kind — same services, same action, same metadata, same permissions.

### The `45713369` gate: default true in both builds, no override anywhere

```java
// 27391  old/sources/defpackage/cys.java:40
public final boolean G() { return ((Boolean) a.c(24, "45713369", true).aW()).booleanValue(); }

// 16753  new/sources/defpackage/cxs.java:50
public final boolean I() { return ((Boolean) a.c(20, "45713369", true).aW()).booleanValue(); }
```

It gates the whole `ahy` provider surface in `bin` (the `ExternalProvider` binder). Every gated method
logs `Mosey … skipped as aconfig feature is disabled` and returns `13` when false:

| `bin.java` method | log line | gate |
|---|---|---|
| `a(aie)` | `Mosey invoking Accept` | `cxp.m()` = **45713369** |
| `b(aie)` | `Mosey invoking Cancel` | `cxp.m()` |
| `c(aie)` | `Mosey invoking Deny` | `cxp.m()` |
| `d(str,aie,ain)` | `Mosey invoking Send` | `cxp.m()` |
| `f(ahw,ain)` | `Mosey invoking StartAdvertising` | `cxp.m()` |
| `h(ahw)` | `Mosey invoking UpdateAdvertising` | `cxp.m()` |
| `i(ahx)` | `Mosey invoking UpdateDiscoveryOptions` | `cxp.m()` |
| `m(bkm,ahx)` | `Mosey invoking StartDiscovery` | `cxp.m()` |

`cxp.m()` → `cxp.java:50` → `aW().I()` → `a.c(20,"45713369",true)`. Default **true**; the phone's
`phenotype.db` carries **no** override for it, and the config package exists
(`mosey_app_android#com.google.android.mosey`, id 1638) — so the flag evaluates to its default, i.e.
enabled. Patching it to `1` would change nothing. (The repo's `phenotype_patch.db` writes
`flags_content`-less string names like `NearbySharing__enable_mosey`, none of which are real
flag names — see §5.)

### Apple-format BLE advertising: present, unconditional, unchanged

```java
// 27391 btn.java:196 == 16753 bna.java:184  (identical code, different obfuscated names)
AdvertiseSettings s = new AdvertiseSettings.Builder()
        .setAdvertiseMode(2).setTxPowerLevel(3).setConnectable(false).setDiscoverable(false)
        .setOwnAddressType(2).build();
byte[] d = new byte[20];
d[0] = 5; d[1] = 18; d[10] = 1; der.a.g(d);            // 0x05 AirDrop, 18 bytes, flags
AdvertiseData a = new AdvertiseData.Builder()
        .addManufacturerData(76 /* 0x4C Apple */, d)
        .addServiceUuid(ParcelUuid.fromString("0000fcf1-0000-1000-8000-00805f9b34fb"))
        .build();
bnkVar.c.startAdvertising(s, a, bmcVar);               // errors -> "startAdvertising failed …"
```

This is `startDiscovery()`; it is *not* gated by `45713369` (its nearby gates are `cxp.g()` and the
`AuthorizationState`/`bkm` parameter). So both builds would advertise the Apple payload **if they were
ever driven**, which requires GMS to bind and call `StartDiscovery`.

### No Wi-Fi Aware / NAN in the app

`grep -liE 'WifiAware'` over all 4 320/4 424 decompiled classes returns **2 files** in each build, and
neither is on the discovery path. The app's discovery is **BLE advertisement + `NsdManager` (mDNS)**, and
the transfer runs over ordinary IP:
`bna` (send provider: `startDiscovery()` above, `NsdManager.discoverServices`),
`bla` (receive provider: "Receive provider BLE scanning", "Receive provider mDNS advertising",
"Receive provider transferring"), dump visible in `ExternalSharingService.dump()`.

**This matters for the project as a whole:** the *app* path needs no `wonder`/NDI/PAS radio. The
`wonder` requirement belongs to `mosey_server` (the Samsung/MCF path), not to the GMS external-provider
path. If GMS could be made to bind the app, inbound would not need a kernel change.

## 3. Phone tests (all through `tools/inbound/phone-run.sh`; every change reverted)

### Baseline (unchanged module, 27391 system app)

```
codePath=/system_ext/priv-app/MoseyApp      versionCode=27391   pkgFlags=[SYSTEM …]
cmd package query-services -a com.google.android.nearby.SHARING_PROVIDER
  → 1 services found: com.google.android.mosey/.ExternalSharingService
      enabled=true exported=true
      permission=com.google.android.gms.permission.ACCESS_NEARBY_SHARE_API
      ApplicationInfo flags=0x30c9be45 seinfo=default:privapp:targetSdkVersion=37:partition=system_ext
GMS holds com.google.android.gms.permission.ACCESS_NEARBY_SHARE_API: granted=true
dumpsys activity services | grep -c mosey  → 0        (never bound)
ps -A | grep mosey                          → 2 mosey_server (daemon only; app process never started)
```

### Experiment 1 — a real package event (does GMS only discover providers on install?)

`pm install -r -d /data/local/tmp/MoseyApp-27391.apk` (same APK over itself) →
`Success`, `pkgFlags` gained `UPDATED_SYSTEM_APP`, `codePath` moved to `/data/app/…`,
`PACKAGE_ADDED`/`PACKAGE_REPLACED` were broadcast (`AppWidgetServiceImpl … PACKAGE_ADDED … com.google.android.mosey`),
`artd` re-optimised it, and later a framework restart re-initialised GMS with the update in place.

**Result:** `dumpsys activity services | grep -c mosey` → **0**. No `Bound to provider`, no
`Skipping provider ComponentInfo{…}`, no `external provider registry` line, no Mosey process started.
This is exactly the trick `mosey-extended/service.sh` performs on every boot (it re-installs v16753 by
session install and then sends a `PACKAGE_ADDED` broadcast) — it does not produce a bind here.

### Experiment 2 — the "newer" app as an updated system app

Session install (`pm install-create/install-write/install-commit`) of the 16753 `base.apk` + all three
splits:

```
write base … Success (33 240 814 bytes)
write split_config.arm64_v8a / .en / .xxhdpi … Success
pm install-commit → Failure [INSTALL_FAILED_VERSION_DOWNGRADE: System app: com.google.android.mosey
   cannot be downgraded to older than its preloaded version on the system image.
   Update version code 16753 is older than current 27391]
```

**The test is impossible as specified**: the repo build is not newer. Android blocks downgrades of
preloaded apps regardless of `-d`. The only way to run it would be to replace the module payload APK
(`/data/adb/modules/mosey_airdrop/mosey/MoseyApp.apk`) and reboot — i.e. deliberately break the working
outbound module for a build that is 11 flags behind and manifest-identical. Not done; the static
comparison in §2 makes it pointless.

Side effect measured (useful): right after the (failed) install of the 4-APK set, GMS's phenotype.db
gained the app's config packages:
`mosey_app_android#com.google.android.mosey` (1638), `…clearcut_client#com.google.android.mosey` (1639),
`…libraries.performance.primes#com.google.android.mosey` (1640),
`…libraries.consentverifier#com.google.android.mosey` (1641), and `android_packages` id 272
`com.google.android.mosey`. **Phenotype registration had already happened** before this track ran.

### Experiment 3 — does the app need a "launch once"?

Started the app process once via its exported activity
(`am start -W -n com.google.android.mosey/com.google.android.libraries.social.licenses.LicenseMenuActivity`).
Process came up (`u0_a31 … com.google.android.mosey`), stayed ~10 s, then `am force-stop`.

**Result:** `config_packages` before and after were identical (1638/1639/1640/1641 already present);
no GMS bind, no advertiser, no `Mosey invoking …` log. So "launch once so Phenotype registers it" is
**not** a missing step on this phone.

### Baseline `dumpsys bluetooth_manager` (for the record)

Six advertisers exist (Advertising ID 0…5) but none carries `manufacturer 0x4C` + `FCF1` and none
belongs to Mosey — the app never called `startAdvertising`. `Advertising ID : 5/4/2/1/0` are
Samsung/Google system advertisers.

## 4. Why GMS never binds Mosey — the exact chain (GMS 26.45.31 `264531035`)

Decompiled from the phone's own `base.apk` (193 MB, 19 dex; jadx on `classes2/3/4/6/10.dex`).

1. **Resolution works.** `com.google.android.mosey` is in GMS's `android_packages` (id 272); the
   `SHARING_PROVIDER` query returns exactly the one service.
2. **The provider is bound by GMS's external-provider registry**, not by the Nearby API client:
   `evsg.a()` does the `bindService` (`btnc.e(context, "NearbyExternalProviderRegistry", …)`) and logs
   `Bound to provider ComponentInfo{…}` / `Failed to bind to provider ComponentInfo{…}`.
   `evsg.a()` first calls **`evvu.b(serviceInfo, ctx)`**:
   * `ewlx.a(ctx, pkg) == 1` → **`Skipping provider ComponentInfo{…} due to not whitelisted`**;
   * `PROVIDER_VERSION ∉ evsb.a` → **`Skipping provider ComponentInfo{…} due to bad version`**.
3. **`evvu.b` passes for Mosey** — `evsb.a = {1, 2}` and the app declares `1`; and `ewlx.a` returns `2`
   whenever `dqtt.a(ctx, Binder.getCallingUid())` is true (GMS's own uid), which is the case for an
   internal sweep. The two remaining sources in `ewlx.a` are
   `eezh.a` ("first_party_whitelist") / `eezh.b` ("second_party_whitelist"), which are
   `pkg:SHA1` lists parsed from `khrn.n()` / `khrn.o()`
   = **`common_first_party_whitelist`** (default: seven Google testing apps, *not* Mosey) and
   **`common_second_party_whitelist`** (default `""`), plus `khsm.dD()` =
   **`sharing_package_whitelist_check_bypass`** (default **false**).
4. **The registry is never started.** `NearbySharingChimeraService.ae(z)` is the only caller of
   `jgqv.c()` (which emits the `evvh` "Start" event that makes `evvp.a` perform
   `queryIntentServices(SHARING_PROVIDER)` and hand the list to `evvm`). It logs
   `Starting external provider registry if not running` / `Shutting down external provider registry if running`
   and only starts when
   `z2 = (aW() || aU()) && (e(etra.FOREGROUND) == 3 || (bN && e(etra.FOREGROUND) == 1))`
   — i.e. **GMS's own Nearby Sharing must be in a foreground sharing state**.
   On this phone those two log lines **never appear** in any logcat captured (count = 0), including
   immediately after a GMS restart and while Quick Share held GMS bound.
5. **Why that state never happens here.** On Samsung, GMS's Nearby Sharing is bound by
   `com.samsung.android.app.sharelive` as a *client*:
   `NearbySharing: A new client has bound to the NearbySharingService ExternalClientBridge for calling
   package com.samsung.android.app.sharelive`, plus
   `Built nearby_sharing_component from VendorMetadata com.samsung.android.app.sharelive/…MainActivity`
   and `Disabled Nearby Share tile on Samsung SDK device.` That is the send path
   (`ExternalClientBridge`), not a foreground receive/advertise surface, so `ae()` is never reached and
   the provider registry stays the disabled singleton `evvp.a`.
6. Everything downstream (Mosey `StartDiscovery`, the Apple BLE advertisement, `NsdManager`) is
   therefore never invoked: no `Mosey invoking StartDiscovery`, no `startAdvertising`, no
   `manufacturer 0x4C`, and the Mac can never see the phone. **The Mac visibility test was not run
   because nothing on the phone ever advertises** — there is nothing for the Mac to see.

### The Phenotype patch — exactly what changed

* Live DB is **`/data/data/com.google.android.gms/databases/phenotype.db`** (23 617 536 B, hot).
  `/data/user_de/0/com.google.android.gms/databases/phenotype.db` is an **81 920-byte stale leftover**
  (`flag_overrides` empty) — both `device/mosey.sh` and `mosey-extended/service.sh` probe the
  `user_de` path *first*, so a tweak written that way lands in a dead database.
* Override rows are only read through a join (GMS 26.45.31, `gccb`):
  `flag_overrides` → `experiment_states_to_overrides` → `experiment_states.experiment_state_id ==
  config_packages.committed_experiment_state_id`. A bare `INSERT INTO flag_overrides` is inert.
* Backup taken first: `sqlite3 <db> ".backup /data/local/tmp/phenotype-data-backup.db"`, pulled to the
  host — 23 617 536 B, SHA-256 `8a4c17bf57c129b9d8fe0ad1b0fd46c0fcbc96fe5ef537670db2373bdcfea9a9`.
  (plus `phenotype-userde.baseline`, the 81 920 B stale DB,
  `1fb35011c6d92541a5d426c4f4409f97aab8e293814434457ae7177ed7424eb6`).
* Baseline content: 1 505 config packages, **2** `flag_overrides`, both the repo's own, correctly
  linked to the then-committed state 689101:

  | override_id | config_package_id | name | value | type | linked states |
  |---|---|---|---|---|---|
  | 1 | 204 `com.google.android.gms.nearby` | `45704091` | `1` | 2 | 688184, 688388, 688866, 689101, 689580…689590 |
  | 2 | 204 | `45723015` | `1` | 2 | same |

  So the repo's two flags **are** live and effective (`type=2` is BOOLEAN in
  `gccg.e()`; `type=1`=long, `3`=double, `4`=string, `5`=bytes).
* Patch applied (`apply` mode of `phenotype-provider-patch.sh`):
  `sharing_package_whitelist_check_bypass = 1` (bool) and `sharing_enable_debug_logs = 1`,
  `config_package_id=204`, `account_id=0`, `active=1`, each linked in
  `experiment_states_to_overrides` to the *live* `committed_experiment_state_id` (which had moved from
  689101 to **689580** while this track ran — the script reads it at apply time).
  The whitelist bypass is the flag that makes `ewlx.a()` return `3` for **any** package, i.e. it should
  have let Mosey through even if the `pkg:SHA1` allowlist rejected it. The SHA-1 of Mosey's signer is
  `6da520842763e31330ebff2570c18e943d4508b6` had we needed to append it to
  `common_first_party_whitelist` instead.
* **Result: nothing changed.** GMS force-stopped and restarted, `NearbySharing` re-initialised
  ("Runtime state initialization complete. Sharing is enabled.", Receive/Send surface started,
  ShareLive re-bound as `ExternalClientBridge`), and still: no `Bound to provider`, no
  `external provider registry` line, `dumpsys activity services | grep -c mosey` = 0, no advertisers
  from Mosey. Confirms §4.4/§4.5 — the gate that stops us is *registry not started*, not the whitelist.
* Reverted with `phenotype-provider-patch.sh remove`: both new rows and their links deleted,
  `flag_overrides` back to exactly rows 1 and 2.

## 5. What `phenotype_patch.db` from mosey-extended actually is

10 `flag_overrides` rows for config package `com.google.android.gms.nearby`, all with value `1`,
type `0` (invalid — the enum starts at 1) and names that are **guesses**:
`enableExternalProviders`, `enable_external_providers`, `NearbySharing__enable_external_providers`,
`NearbySharing__enableExternalProviders`, `NearbySharing__enable_external_sharing_provider`,
`NearbySharing__external_sharing_provider_enabled`, `NearbySharing__enable_mosey`,
`NearbySharing__enable_mosey_transport`, `MoseyTransport__enable_mosey`,
`ExternalSharingProvider__enabled`.

None of these symbols exists in GMS 26.45.31. The real knobs are the numeric aconfig ids (like the
repo's own 45704091 / 45723015) and a handful of named flags, of which the ones that matter for the
external-provider path are:

| flag (config package `com.google.android.gms.nearby`) | default | meaning |
|---|---|---|
| `45822736` (`khsm.dq()`) | `"com.google.android.mosey"` | external provider *package name* GMS will look for |
| `common_first_party_whitelist` | 7 Google testing apps | `pkg:SHA1` allowlist |
| `common_second_party_whitelist` | `""` | second allowlist |
| `sharing_package_whitelist_check_bypass` | `false` | bypass the allowlists entirely |
| `sharing_enabled` | `true` | master switch (already on) |
| `sharing_supports_unicorn` / `_dasher` / `_latchsky` / `_auto` | true / true / false / false | which sharing front-ends exist |

The prebuilt DB also replaces the *whole* database (a Pixel 8 Pro's) when the module has no `sqlite3`,
which would wipe the phone's 1 505 config packages and its `committed_experiment_state_id` chain.
Never do that on this phone.

## 6. Recommendation for the repo (`mosey-only`)

* Do **not** add the `mosey-extended` app or its `phenotype_patch.db`. The app is a downgrade that
  Android refuses; the DB is a full replacement built from invented flag names.
* Fix `device/mosey.sh`'s phenotype path if it still prefers `/data/user_de/0/…/phenotype.db`: the live
  DB on this firmware is `/data/data/com.google.android.gms/databases/phenotype.db`. Also link any new
  override through `experiment_states_to_overrides` → the current `committed_experiment_state_id`,
  otherwise it is inert (§4).
* Stop describing `45713369` as the blocker in `docs/mosey-only.md` — it defaults to **true** and is not
  what stops inbound. The accurate statement is: *GMS's external sharing provider registry is never
  started on this Samsung build, so `com.google.android.mosey/.ExternalSharingService` is never bound,
  so Mosey never advertises.*
* Note in the docs that the **app** path needs no `wonder`/NDI: the app is BLE-advertise + mDNS + IP.
  Only `mosey_server` (the MCF/Samsung path) wants the wonder radio.

## 7. What would actually be needed

In increasing cost / decreasing safety:

1. **Make GMS enter a foreground sharing state** (`NearbySharingChimeraService.ae()`), e.g. by opening
   GMS's own Nearby-Sharing receive/advertise surface (`com.google.android.gms/.nearby.sharing.main.*`,
   disabled on Samsung per `Disabled Nearby Share tile on Samsung SDK device`) or by re-enabling those
   components (`pm enable`, an alias flip — the `eetj.a(context, component, enable)` list in `enqj.b()`).
   Unproven, and Samsung-specific enable/disable logic (`ihsv.e("samsung", Build.MANUFACTURER)`,
   `khsy.a.b().z()`, `khsv.a.b().az()`) will fight it.
2. **Hook GMS** (`app_process`/LSPosed-class) to call `jgqv.c()` / return `true` from the `ae()` gate.
   That is a framework intervention, not a "cheap flag", and it breaks Play Integrity.
3. **Reimplement the advertisement** (`sha1`d Apple BLE payload, `manufacturer 0x4C` + service `FCF1`)
   from a normal app — track D (`inbound/ble`), `net.s23tweaks.bledrop` is already installed on the
   phone from that track. That bypasses GMS entirely but still leaves the *transport* question, which
   is what the app's IP/mDNS path would have provided.
4. **The radio path** (tracks A/B): give `mosey_server` a `wonder` interface. Unchanged by anything in
   this track.

## 8. Change log (all reverted / restored)

| What | Change | Undo | State |
|---|---|---|---|
| Phone: app update | `pm install -r -d MoseyApp-27391.apk` (→ `UPDATED_SYSTEM_APP`) | `pm uninstall com.google.android.mosey` | **done**, verified back to `SYSTEM` at `/system_ext` |
| Phone: 16753 attempt | session install of base + 3 splits | failed at commit, nothing installed | clean |
| Phone: phenotype | +2 `flag_overrides` rows (ids 3, 4) + links to state 689580 | `phenotype-provider-patch.sh remove` | **done**, `flag_overrides` back to rows 1 & 2 |
| Phone: app launch | `am start` LicenseMenuActivity once, then `am force-stop` | — | app stopped |
| Phone: reboot | `adb reboot` (to get a clean module state) | — | module re-mounted; `mosey_server` running |
| Phone: `/data/local/tmp` | probes, APKs, 16753 source dir, sqlite3, DB copies | `rm -rf` (done) | **done** |
| Phone: `mosey_airdrop` module | **not modified** | — | mounts verified intact (§9) |
| Host | `scratchpad/mosey-extended`, `scratchpad/{jadx,gms,old,phone}` | — | outside the repo |

> **Note for the next agent:** rebooting the phone drops root until DFRoot reloads the KernelSU LKM
> (in this session `su` was absent for ~10 minutes and came back on its own, after which the module's
> late-mount path logged `Mosey mounted after service start; restarting the framework once`). Also, the
> phone is shared: during this track another agent's `late-mount-test.sh` left the `mosey_airdrop` bind
> mounts missing in the running boot, and a reboot was required to restore them. Always re-verify
> `/system_ext/bin/mosey_server`, `/system_ext/lib64/libmosey_daemon_ffi.so` and
> `/system_ext/priv-app/MoseyApp/MoseyApp.apk` (sizes 1 492 024 / 2 651 632 / 5 143 339) before blaming a
> change.

## 9. Post-test verification (final state of the phone)

```
/system_ext/bin/mosey_server                       1 492 024  u:object_r:mosey_server_exec:s0
/system_ext/lib64/libmosey_daemon_ffi.so           2 651 632  u:object_r:system_lib_file:s0
/system_ext/priv-app/MoseyApp/MoseyApp.apk         5 143 339  u:object_r:system_file:s0
ps -A | grep -c mosey_server                      → running (1–2 processes)
pm path com.google.android.mosey                  → package:/system_ext/priv-app/MoseyApp/MoseyApp.apk
dumpsys package com.google.android.mosey          → versionCode=27391 pkgFlags=[SYSTEM …] (no UPDATED_SYSTEM_APP)
phenotype.db flag_overrides                       → override_id 1, 2 only (as found)
```

## 10. Reproduce

```sh
# artifacts
git clone --depth 1 https://github.com/thelok1s/mosey-extended.git
shasum -a 256 mosey-extended/system/product/priv-app/MoseyApp/*.apk

# static comparison (bounded memory, per AGENTS.md rule 8)
JAVA_OPTS=-Xmx3g jadx -d old --no-res --no-imports -j 4 MoseyApp-27391.apk
JAVA_OPTS=-Xmx3g jadx -d new --no-res --no-imports -j 4 mosey-extended/.../MoseyApp/base.apk
grep -rn 45713369 old/sources new/sources
aapt2 dump xmltree --file AndroidManifest.xml <apk>       # then diff the component lists

# phone
tools/inbound/phone-run.sh "su -c 'cmd package query-services -a com.google.android.nearby.SHARING_PROVIDER'"
tools/inbound/phone-run.sh "su -c 'dumpsys activity services | grep -c mosey'"
tools/inbound/phone-run.sh "su -c 'logcat -d | grep -ic \"external provider registry\"'"   # 0 == never started
tools/inbound/phone-run.sh "su -c 'sqlite3 /data/data/com.google.android.gms/databases/phenotype.db \
   \"SELECT * FROM flag_overrides;\"'"
```

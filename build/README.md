# Building the kernel modules

These are the upstream project's build scripts. They build `kiwi_v2.ko`, `wonder.ko`, `mhifix.ko` and
`bwfix.ko` against a **Samsung kernel tree** and a set of symbol CRCs. For the S23 Ultra port they
were run against `S918WVLU8GZIF`; `Module.symvers.base` and `extra.symvers` in this folder are that
build's CRCs.

**For an S911 build you must regenerate the CRCs from your own phone's modules** before the result can
load; otherwise modpost records the S918 CRCs and `insmod` refuses every imported symbol. See
`AGENTS.md` → “Building S911-native modules” for the exact steps. Short version:

```sh
# on a computer, with the phone connected and rooted
mkdir -p mods && adb pull /vendor_dlkm/lib/modules mods/v && adb pull /system_dlkm/lib/modules mods/s
python3 -I ../tools/symvers.py Module.symvers.stock mods/v/*.ko mods/s/*/*.ko
awk -F'\t' 'NR==FNR{w[$2]=1; next} !($2 in w)' extra.symvers Module.symvers.stock > Module.symvers.base
# then build, and verify the result on the phone with: tweaks.sh airdrop-check
```

Relevant files:

| File | What it does |
|---|---|
| `Dockerfile`, `Dockerfile.cc16` | build images (Debian tools; clang-16 for the CFI type check) |
| `prep-vendor-tree.sh` | merges Samsung's vendor-module config and runs `modules_prepare`; sets `UTS_RELEASE` |
| `build-kiwi.sh`, `build-wonder.sh` | the S24 driver and Google's virtual Wi-Fi driver |
| `build-mhifix.sh`, `build-bwfix.sh` | the two cnss2/MHI fix-ups |
| `cc16wrap.sh` | CFI function-type checker across the cnss2 boundary; **a mismatch panics the phone** |
| `s23.config` | the reference phone's kernel config, kept for diffing |

## Recreating the inbound (qca6490 + wonder) build environment

The Docker VM used for the AirDrop-inbound driver was deleted on 2026-11-25 to free disk space (46 GB).
Nothing that ships was lost: the built `qca6490-inbound.ko` and `wonder.ko` are inside every
`out/s23-airdrop-<version>.zip`. To rebuild, start from the downloads (keep these outside the VM):

| Input | Where it comes from |
|---|---|
| `SM-S911B_17_Opensource.zip` (S23 kernel + vendor tree) | opensource.samsung.com, ~641 MB |
| `SM-S928B_17_Opensource.zip` (S24 wlan tree with Wondertap/PAS) | opensource.samsung.com, ~640 MB |
| `clang-r450784e` (x86_64) | AOSP prebuilts (`clang_source_info.md` names the revision) |
| the phone's own modules | `adb pull /vendor_dlkm/lib/modules` and `/system_dlkm/lib/modules` |

1. VM (Apple silicon; Rosetta runs the x86_64 clang):
   `colima start --cpu 10 --memory 24 --disk 80 --vm-type=vz --vz-rosetta --mount-type=virtiofs`
2. Image `s23kbuild-amd64` (docker 29 without buildx ignores `--platform` on `docker build`, so make
   it by hand): `docker run -d --platform linux/amd64 --name k debian:bookworm-slim sleep infinity`,
   `docker exec k sh -c 'apt-get update && apt-get install -y make bc bison flex libssl-dev libelf-dev
   python3 cpio kmod rsync xz-utils git file ca-certificates perl gcc g++ libc6-dev dwarves'`,
   `docker commit k s23kbuild-amd64`.
3. Volume `s23kvol` mounted at `/work`:
   - `/work/s23`: unpack `Kernel.tar.gz` from the S911B zip (unpacking on the host is much faster
     than in the emulated container; bind-mount it there instead if you like).
   - `/work/s24`: unpack the S928B zip's kernel tarball (needs `vendor/qcom/opensource/wlan`).
   - `/work/out23v`: `build/prep-vendor-tree-s911.sh` (vendor config + `modules_prepare`).
   - `/work/symvers/s911`: `tools/inbound/symvers-refresh.sh <pulled modules>` then copy both files in.
     Use the phone's own `Module.symvers.stock` (every symbol attributed to `vmlinux`) as `extra.symvers`,
     the refresh script's exports minus those as `extra-exports.symvers`, and drop from
     `Module.symvers.base` every name in the other two. Otherwise modpost stops with
     `'<sym>' exported twice`. The result must match the shipped driver: same imports and CRCs
     (`tools/kocompat.py`), `depends=cfg80211`, same vermagic.
   - Colima shares only the home directory with the VM by default; keep every bind-mounted path under it.
   - `/work/b24k`: first build, `B=/work/b24k bash build/build-qca6490-s24.sh` (see
     `docs/inbound/kernel-compat.md`); later trees are seeded from it.
4. Driver: `build/build-qca6490-s24-nobe.sh` (defaults = what v1.1.6+ ships), mounting the pas-ndi
   track as `/repo`, this repo as `/main`, clang as `/clang` and an output dir as `/out`.
   `wonder.ko`: `build/build-wonder-s24.sh`. Check on the phone before shipping (insmod, `dmesg`).
